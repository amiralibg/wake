import Foundation

/// Adds Wake's compatibility scripts to an unpacked extension, so Chrome extensions
/// that touch an API WebKit lacks at startup still run (`docs/EXTENSION_MATRIX.md`).
///
/// - `wake-compat.js` (`shared/scripts/extension-compat.js`) goes first in the
///   background (a small service-worker wrapper that imports it, then the original)
///   and in the popup, options and background pages.
/// - `wake-compat-content.js` goes first in every content script (in the page's
///   world too, for scripts that run there).
///
/// WebKit limitation behind this: no public API injects scripts into an extension's
/// own background or pages, so Wake edits the unpacked copy. The originals stay as
/// they are; only `manifest.json` and those HTML pages get a reference added.
/// Running it again on the same folder changes nothing.
enum ExtensionCompat {
    static let backgroundFile = "wake-compat.js"
    static let contentFile = "wake-compat-content.js"
    static let workerWrapper = "wake-compat-sw.js"

    /// Applies the scripts to the extension in `folder`. Returns false when the
    /// manifest couldn't be read (the extension is left as it was).
    @discardableResult
    static func apply(to folder: URL, background: String, content: String) -> Bool {
        let manifestURL = folder.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              var manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        let fm = FileManager.default
        let bgURL = folder.appendingPathComponent(backgroundFile)
        if (try? String(contentsOf: bgURL, encoding: .utf8)) != background {
            try? background.write(to: bgURL, atomically: true, encoding: .utf8)
        }
        let contentURL = folder.appendingPathComponent(contentFile)
        if (try? String(contentsOf: contentURL, encoding: .utf8)) != content {
            try? content.write(to: contentURL, atomically: true, encoding: .utf8)
        }

        var pages: [String] = []
        if var backgroundEntry = manifest["background"] as? [String: Any] {
            if let worker = backgroundEntry["service_worker"] as? String, (worker as NSString).lastPathComponent != workerWrapper {
                // The wrapper sits beside the original, so the worker's own relative
                // importScripts and imports still resolve from the same folder.
                let original = worker.hasPrefix("/") ? String(worker.dropFirst()) : worker
                let directory = (original as NSString).deletingLastPathComponent
                let name = (original as NSString).lastPathComponent
                // Classic workers carry the compat code inline: an imported script
                // didn't take effect again after WebKit restarted an idle worker.
                // A module's imports run before its body, so modules import it first.
                let wrapper = backgroundEntry["type"] as? String == "module"
                    ? "import '/\(backgroundFile)';\nimport './\(name)';\n"
                    : background + "\nimportScripts('./\(name)');\n"
                let wrapperPath = directory.isEmpty ? workerWrapper : directory + "/" + workerWrapper
                try? wrapper.write(to: folder.appendingPathComponent(wrapperPath), atomically: true, encoding: .utf8)
                backgroundEntry["service_worker"] = wrapperPath
            }
            if var scripts = backgroundEntry["scripts"] as? [String], !scripts.contains(backgroundFile) {
                scripts.insert(backgroundFile, at: 0)
                backgroundEntry["scripts"] = scripts
            }
            if let page = backgroundEntry["page"] as? String { pages.append(page) }
            manifest["background"] = backgroundEntry
        }

        if var scripts = manifest["content_scripts"] as? [[String: Any]] {
            for index in scripts.indices {
                guard var js = scripts[index]["js"] as? [String], !js.isEmpty, !js.contains(contentFile) else { continue }
                // In the page's own world (MAIN) this adds requestIdleCallback to the
                // page too, which Safari lacks and the extension's code expects there.
                js.insert(contentFile, at: 0)
                scripts[index]["js"] = js
            }
            manifest["content_scripts"] = scripts
        }

        for key in ["action", "browser_action", "page_action"] {
            if let popup = (manifest[key] as? [String: Any])?["default_popup"] as? String { pages.append(popup) }
        }
        if let options = manifest["options_page"] as? String { pages.append(options) }
        if let options = (manifest["options_ui"] as? [String: Any])?["page"] as? String { pages.append(options) }
        if let panel = (manifest["side_panel"] as? [String: Any])?["default_path"] as? String { pages.append(panel) }

        for page in Set(pages) {
            // "index.html?action" → index.html
            let path = String(page.split(separator: "?").first?.split(separator: "#").first ?? Substring(page))
            let url = folder.appendingPathComponent(path.hasPrefix("/") ? String(path.dropFirst()) : path)
            guard fm.fileExists(atPath: url.path), var html = try? String(contentsOf: url, encoding: .utf8),
                  !html.contains(backgroundFile) else { continue }
            let tag = "<script src=\"/\(backgroundFile)\"></script>"
            if let head = html.range(of: "<head[^>]*>", options: [.regularExpression, .caseInsensitive]) {
                html.insert(contentsOf: tag, at: head.upperBound)
            } else {
                html = tag + html
            }
            try? html.write(to: url, atomically: true, encoding: .utf8)
        }

        guard let updated = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return false }
        if updated != data { try? updated.write(to: manifestURL, options: .atomic) }
        return true
    }
}

extension ExtensionCompat {
    /// The extension folder, with the scripts from the app bundle applied. Called
    /// before every `WKWebExtension(resourceBaseURL:)`, so installs, updates and
    /// extensions installed by earlier versions all get them.
    static func prepared(_ folder: URL) -> URL {
        apply(to: folder, background: SharedScript.extensionCompat.body, content: SharedScript.extensionCompatContent.body)
        return folder
    }

    /// What extension pages and backgrounds call themselves. WebKit's default has
    /// neither " Chrome/" nor " Safari/", and extensions that pick code paths by
    /// browser (Bitwarden) then stop. These are Chrome extensions on the `chrome`
    /// APIs WebKit provides, so they're told it's Chrome.
    static let userAgentSuffix = "Chrome/140.0.0.0 Safari/605.1.15"
}
