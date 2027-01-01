import Foundation

/// Turns Adblock Plus–style filter lists (EasyList, EasyPrivacy) into WebKit
/// content-blocker rules (`WKContentRuleList` JSON).
///
/// Supported: network rules (`||host^`, `|https://`, `*`, `^`, `$third-party`,
/// `$domain=`, resource types), exceptions (`@@`, including `$document` to allow a
/// whole site), and element hiding scoped to sites (`example.com##.ad`).
///
/// Skipped on purpose, each a WebKit limitation or a cost:
/// - Generic element hiding (`##.ad` for every site): tens of thousands of
///   selectors in one style sheet applied to every page cost more memory and style
///   time than the ads they hide. Network blocking stops most of those ads anyway.
/// - Regular-expression rules (`/…/`), and options WebKit has no equivalent for
///   (`$csp`, `$redirect`, `$removeparam`, `$rewrite`, `$popup` …).
/// - Extended CSS (`#?#`, `:has()`, `:-abp-…`) and element-hiding exceptions (`#@#`).
/// - Rules for subdocuments only: WebKit's "document" type would also match the
///   page itself.
/// - Anything past WebKit's 150,000-rule limit for one list.
enum FilterListConverter {
    /// Value-type rule representation: avoids bridging 150,000 nested NSDictionary
    /// objects through `JSONSerialization` (which previously took ~820 ms and +140 MB).
    struct Rule: Sendable {
        var urlFilter: String
        var loadType: String?
        var caseSensitive: Bool = false
        var resourceTypes: [String] = []
        var ifDomain: [String] = []
        var unlessDomain: [String] = []
        var actionType: String
        var selector: String?

        var dictionary: [String: Any] {
            var trigger: [String: Any] = ["url-filter": urlFilter]
            if let loadType { trigger["load-type"] = [loadType] }
            if caseSensitive { trigger["url-filter-is-case-sensitive"] = true }
            if !resourceTypes.isEmpty { trigger["resource-type"] = resourceTypes }
            if !ifDomain.isEmpty { trigger["if-domain"] = ifDomain }
            if !unlessDomain.isEmpty { trigger["unless-domain"] = unlessDomain }
            var action: [String: Any] = ["type": actionType]
            if let selector { action["selector"] = selector }
            return ["trigger": trigger, "action": action]
        }
    }

    struct Output: Sendable {
        var rules: [Rule] = []
        var skipped = 0

        var json: String {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(rules.count * 160 + 2)
            bytes.append(UInt8(ascii: "["))
            for (index, rule) in rules.enumerated() {
                if index > 0 { bytes.append(UInt8(ascii: ",")) }
                appendRule(rule, to: &bytes)
            }
            bytes.append(UInt8(ascii: "]"))
            return String(decoding: bytes, as: UTF8.self)
        }

        private func appendRule(_ rule: Rule, to out: inout [UInt8]) {
            out.append(contentsOf: #"{"trigger":{"url-filter":"#.utf8)
            appendJSONString(rule.urlFilter, to: &out)
            if let loadType = rule.loadType {
                out.append(contentsOf: #","load-type":["#.utf8)
                appendJSONString(loadType, to: &out)
                out.append(UInt8(ascii: "]"))
            }
            if rule.caseSensitive {
                out.append(contentsOf: #","url-filter-is-case-sensitive":true"#.utf8)
            }
            if !rule.resourceTypes.isEmpty {
                out.append(contentsOf: #","resource-type":"#.utf8)
                appendJSONArray(rule.resourceTypes, to: &out)
            }
            if !rule.ifDomain.isEmpty {
                out.append(contentsOf: #","if-domain":"#.utf8)
                appendJSONArray(rule.ifDomain, to: &out)
            }
            if !rule.unlessDomain.isEmpty {
                out.append(contentsOf: #","unless-domain":"#.utf8)
                appendJSONArray(rule.unlessDomain, to: &out)
            }
            out.append(contentsOf: #"},"action":{"type":"#.utf8)
            appendJSONString(rule.actionType, to: &out)
            if let selector = rule.selector {
                out.append(contentsOf: #","selector":"#.utf8)
                appendJSONString(selector, to: &out)
            }
            out.append(contentsOf: "}}".utf8)
        }

        private func appendJSONArray(_ items: [String], to out: inout [UInt8]) {
            out.append(UInt8(ascii: "["))
            for (i, item) in items.enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                appendJSONString(item, to: &out)
            }
            out.append(UInt8(ascii: "]"))
        }

        private func appendJSONString(_ text: String, to out: inout [UInt8]) {
            out.append(UInt8(ascii: "\""))
            for b in text.utf8 {
                switch b {
                case UInt8(ascii: "\""): out.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "\"")])
                case UInt8(ascii: "\\"): out.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "\\")])
                case 0x08: out.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "b")])
                case 0x0C: out.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "f")])
                case 0x0A: out.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "n")])
                case 0x0D: out.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "r")])
                case 0x09: out.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "t")])
                case 0x00..<0x20:
                    let hex = Array("0123456789abcdef".utf8)
                    out.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "u"), UInt8(ascii: "0"), UInt8(ascii: "0"), hex[Int(b >> 4)], hex[Int(b & 0x0F)]])
                default:
                    out.append(b)
                }
            }
            out.append(UInt8(ascii: "\""))
        }
    }

    static let maxRules = 150_000

    static func convert(_ lists: [String], allowedSites: [String] = []) -> Output {
        var blocks: [Rule] = []
        var exceptions: [Rule] = []
        var hiding: [String: [String]] = [:]  // joined domains → selectors
        var skipped = 0
        blocks.reserveCapacity(80_000)
        exceptions.reserveCapacity(12_000)

        for list in lists {
            let utf8 = list.utf8
            var lineStart = utf8.startIndex
            while lineStart < utf8.endIndex {
                var lineEnd = lineStart
                while lineEnd < utf8.endIndex && utf8[lineEnd] != 10 && utf8[lineEnd] != 13 {
                    lineEnd = utf8.index(after: lineEnd)
                }
                var s = lineStart
                var e = lineEnd
                while s < e && (utf8[s] == 32 || utf8[s] == 9) { s = utf8.index(after: s) }
                while e > s {
                    let prev = utf8.index(before: e)
                    if utf8[prev] == 32 || utf8[prev] == 9 { e = prev } else { break }
                }
                lineStart = lineEnd
                while lineStart < utf8.endIndex && (utf8[lineStart] == 10 || utf8[lineStart] == 13) {
                    lineStart = utf8.index(after: lineStart)
                }
                guard s < e else { continue }
                let first = utf8[s]
                if first == UInt8(ascii: "!") || first == UInt8(ascii: "[") { continue }
                let line = Substring(utf8[s..<e])
                if let hashIdx = utf8[s..<e].firstIndex(of: UInt8(ascii: "#")) {
                    let next = utf8.index(after: hashIdx)
                    if next < e {
                        let c = utf8[next]
                        if c == UInt8(ascii: "#") {
                            if let (domains, selector) = cosmetic(line) {
                                hiding[domains.joined(separator: ","), default: []].append(selector)
                            } else {
                                skipped += 1
                            }
                            continue
                        }
                        if (c == UInt8(ascii: "@") || c == UInt8(ascii: "?") || c == UInt8(ascii: "$") || c == UInt8(ascii: "%")) {
                            let third = utf8.index(after: next)
                            if third < e && utf8[third] == UInt8(ascii: "#") {
                                skipped += 1
                                continue
                            }
                        }
                    }
                    if line.contains("##") {
                        if let (domains, selector) = cosmetic(line) {
                            hiding[domains.joined(separator: ","), default: []].append(selector)
                        } else {
                            skipped += 1
                        }
                        continue
                    }
                    if line.contains("#@#") || line.contains("#?#") || line.contains("#$#") || line.contains("#%#") {
                        skipped += 1
                        continue
                    }
                }
                guard let rule = networkRule(line) else {
                    skipped += 1
                    continue
                }
                if rule.actionType == "ignore-previous-rules" { exceptions.append(rule) } else { blocks.append(rule) }
            }
        }

        var rules = blocks
        for (domains, selectors) in hiding.sorted(by: { $0.key < $1.key }) {
            let ifDomains = domains.split(separator: ",").map { "*" + $0 }
            // Many selectors per site in one rule keeps the count down.
            for chunk in stride(from: 0, to: selectors.count, by: 200) {
                let part = selectors[chunk..<min(chunk + 200, selectors.count)]
                rules.append(Rule(
                    urlFilter: ".*",
                    ifDomain: ifDomains,
                    actionType: "css-display-none",
                    selector: part.joined(separator: ", ")
                ))
            }
        }
        // Exceptions go last: ignore-previous-rules only undoes rules before it.
        rules += exceptions
        for site in allowedSites {
            rules.append(Rule(urlFilter: ".*", ifDomain: ["*" + site], actionType: "ignore-previous-rules"))
        }
        if rules.count > maxRules {
            skipped += rules.count - maxRules
            // Keep the exceptions (the end) and as many blocks as fit.
            let tail = exceptions.count + allowedSites.count
            rules = Array(rules.prefix(maxRules - tail)) + Array(rules.suffix(tail))
        }
        return Output(rules: rules, skipped: skipped)
    }

    private static func trimSpaces(_ text: Substring) -> Substring {
        let utf8 = text.utf8
        var s = utf8.startIndex
        var e = utf8.endIndex
        while s < e && (utf8[s] == 32 || utf8[s] == 9) { s = utf8.index(after: s) }
        while e > s {
            let prev = utf8.index(before: e)
            if utf8[prev] == 32 || utf8[prev] == 9 { e = prev } else { break }
        }
        return Substring(utf8[s..<e])
    }

    // MARK: Network rules

    private static let resourceTypes: [String: String] = [
        "script": "script", "image": "image", "stylesheet": "style-sheet", "font": "font",
        "media": "media", "xmlhttprequest": "raw", "websocket": "raw", "other": "raw", "ping": "raw",
    ]

    /// Options that change what a rule means in ways WebKit can't express.
    private static let unsupported: Set<String> = [
        "csp", "redirect", "redirect-rule", "removeparam", "rewrite", "popup", "replace", "header",
        "permissions", "generichide", "genericblock", "elemhide", "specifichide", "badfilter", "important",
        "urltransform", "method", "to", "denyallow", "subdocument", "sitekey", "webrtc", "object",
    ]

    static func network(_ line: String) -> [String: Any]? {
        networkRule(Substring(line))?.dictionary
    }

    private static func networkRule(_ line: Substring) -> Rule? {
        var text = line
        let isException = text.hasPrefix("@@")
        if isException { text = text.dropFirst(2) }

        var optionsPart: Substring?
        if let dollar = text.lastIndex(of: "$"), !text[text.index(after: dollar)...].contains("/") {
            optionsPart = text[text.index(after: dollar)...]
            text = text[..<dollar]
        }
        // Regular expressions, and patterns too short to be safe.
        if text.hasPrefix("/") && text.hasSuffix("/") && text.count > 1 { return nil }

        var loadType: String?
        var caseSensitive = false
        var types: [String] = []
        var ifDomains: [String] = []
        var unlessDomains: [String] = []
        var wholeDocument = false

        if let optionsPart {
            for rawOpt in optionsPart.split(separator: ",") {
                let option = rawOpt.lowercased()
                let negated = option.hasPrefix("~")
                let name = negated ? String(option.dropFirst()) : option
                switch name {
                case "third-party", "3p": loadType = negated ? "first-party" : "third-party"
                case "first-party", "1p": loadType = negated ? "third-party" : "first-party"
                case "match-case": caseSensitive = true
                case "document", "doc":
                    guard isException else { return nil }
                    wholeDocument = true
                case _ where name.hasPrefix("domain="):
                    for domain in name.dropFirst("domain=".count).split(separator: "|") {
                        if domain.hasPrefix("~") { unlessDomains.append("*" + domain.dropFirst()) } else { ifDomains.append("*" + domain) }
                    }
                default:
                    if let type = resourceTypes[name] {
                        if negated { return nil }  // "all but images" has no WebKit form
                        if !types.contains(type) { types.append(type) }
                    } else if unsupported.contains(name) || !name.isEmpty {
                        return nil
                    }
                }
            }
        }
        // WebKit allows one of if-domain / unless-domain per trigger.
        if !ifDomains.isEmpty, !unlessDomains.isEmpty { return nil }

        if wholeDocument {
            // @@||example.com^$document: everything on that site is allowed.
            guard text.hasPrefix("||"), let host = hostOnly(text.dropFirst(2)) else { return nil }
            return Rule(urlFilter: ".*", ifDomain: ["*" + host], actionType: "ignore-previous-rules")
        }

        guard let filter = regex(text), filter.utf8.count >= 4 || text.hasPrefix("||") else { return nil }
        return Rule(
            urlFilter: filter,
            loadType: loadType,
            caseSensitive: caseSensitive,
            resourceTypes: types,
            ifDomain: ifDomains,
            unlessDomain: unlessDomains,
            actionType: isException ? "ignore-previous-rules" : "block"
        )
    }

    /// The ABP pattern as the regular-expression subset WebKit accepts.
    static func regex(_ pattern: String) -> String? {
        regex(Substring(pattern))
    }

    private static func regex(_ rawPattern: Substring) -> String? {
        var pattern = rawPattern
        var bytes: [UInt8] = []
        bytes.reserveCapacity(pattern.utf8.count + 24)
        var hasDomainAnchor = false
        if pattern.hasPrefix("||") {
            bytes.append(contentsOf: "^[^:]+://+([^:/]+\\.)?".utf8)
            pattern = pattern.dropFirst(2)
            hasDomainAnchor = true
        } else if pattern.hasPrefix("|") {
            bytes.append(UInt8(ascii: "^"))
            pattern = pattern.dropFirst()
        }
        var anchoredEnd = false
        if pattern.hasSuffix("|") {
            anchoredEnd = true
            pattern = pattern.dropLast()
        }
        // A trailing separator matches the end of the address too, which WebKit's
        // subset (no "|" alternation) can't say; dropping it is the looser match.
        while pattern.hasSuffix("^") || pattern.hasSuffix("*") { pattern = pattern.dropLast() }
        guard !pattern.isEmpty || hasDomainAnchor else { return nil }
        for b in pattern.utf8 {
            guard b > 32, b < 127 else { return nil }
            switch b {
            case UInt8(ascii: "*"):
                bytes.append(UInt8(ascii: "."))
                bytes.append(UInt8(ascii: "*"))
            case UInt8(ascii: "^"):
                bytes.append(contentsOf: "[/:?=&]".utf8)
            case UInt8(ascii: "."), UInt8(ascii: "+"), UInt8(ascii: "?"), UInt8(ascii: "("), UInt8(ascii: ")"),
                 UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "\\"),
                 UInt8(ascii: "$"), UInt8(ascii: "|"):
                bytes.append(UInt8(ascii: "\\"))
                bytes.append(b)
            default:
                bytes.append(b)
            }
        }
        if anchoredEnd { bytes.append(UInt8(ascii: "$")) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func hostOnly(_ text: Substring) -> String? {
        var host = text
        while host.hasSuffix("^") || host.hasSuffix("/") { host = host.dropLast() }
        guard !host.isEmpty, host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        return host.lowercased()
    }

    // MARK: Element hiding

    private static let extendedCSS = [":has(", ":-abp-", ":xpath(", ":contains(", ":upward(", ":remove(", ":style(", ":matches-", ":min-text-length", ":watch-attr", "[-ext-"]

    /// "a.com,b.org##.ad" → (["a.com", "b.org"], ".ad"). Generic rules (no sites) and
    /// extended CSS come back nil.
    static func cosmetic(_ line: String) -> ([String], String)? {
        cosmetic(Substring(line))
    }

    private static func cosmetic(_ line: Substring) -> ([String], String)? {
        guard let range = line.range(of: "##") else { return nil }
        let domainsPart = line[..<range.lowerBound]
        guard !domainsPart.isEmpty else { return nil }
        var domains: [String] = []
        for raw in domainsPart.split(separator: ",") {
            if raw.hasPrefix("~") || raw.contains("*") || raw.contains("/") { return nil }
            domains.append(raw.lowercased())
        }
        let selector = trimSpaces(line[range.upperBound...])
        guard !domains.isEmpty, !selector.isEmpty,
              selector.utf8.allSatisfy({ $0 < 128 }),
              !extendedCSS.contains(where: { selector.contains($0) }) else { return nil }
        return (domains, String(selector))
    }
}
