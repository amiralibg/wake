import AppKit
import WebKit

/// The questions a page can make Wake ask, each a sheet on the page's window:
/// JavaScript's alert, confirm and prompt, sign-in for a protected site, and
/// permissions.
@MainActor
enum PageDialogs {
    struct Answer {
        let isConfirmed: Bool
        /// The checkbox, when there is one.
        var isChecked = false
    }

    /// One sheet with a confirming button, an optional cancel button and checkbox.
    static func ask(
        _ title: String,
        detail: String = "",
        confirm: String = "OK",
        cancel: String? = nil,
        checkbox: String? = nil,
        isChecked: Bool = false,
        accessory: NSView? = nil,
        focus: NSView? = nil,
        in window: NSWindow
    ) async -> Answer {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: confirm)
        if let cancel { alert.addButton(withTitle: cancel).keyEquivalent = "\u{1b}" }
        if let checkbox {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = checkbox
            alert.suppressionButton?.state = isChecked ? .on : .off
        }
        if let accessory {
            alert.accessoryView = accessory
            alert.layout()
            alert.window.initialFirstResponder = focus ?? accessory
        }
        let response = await alert.beginSheetModal(for: window)
        return Answer(isConfirmed: response == .alertFirstButtonReturn, isChecked: alert.suppressionButton?.state == .on)
    }

    /// `prompt()`.
    static func askForText(_ message: String, from site: String, initial: String, checkbox: String?, in window: NSWindow) async -> (text: String?, isChecked: Bool) {
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        let answer = await ask(site, detail: message, cancel: "Cancel", checkbox: checkbox, accessory: field, in: window)
        return (answer.isConfirmed ? field.stringValue : nil, answer.isChecked)
    }

    /// Name and password for a site (or proxy) that asks at the HTTP level: staging
    /// servers, routers, printers.
    static func askForSignIn(_ challenge: URLAuthenticationChallenge, in window: NSWindow) async -> URLCredential? {
        let space = challenge.protectionSpace
        let name = NSTextField(string: challenge.proposedCredential?.user ?? "")
        name.placeholderString = "Name"
        let password = NSSecureTextField(string: "")
        password.placeholderString = "Password"
        name.frame = NSRect(x: 0, y: 32, width: 260, height: 24)
        password.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        name.nextKeyView = password
        password.nextKeyView = name
        let fields = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 56))
        fields.addSubview(name)
        fields.addSubview(password)

        var details: [String] = []
        if challenge.previousFailureCount > 0 { details.append("That name or password wasn't right.") }
        if let realm = space.realm, !realm.isEmpty { details.append("The site says: “\(realm)”") }
        if !space.receivesCredentialSecurely { details.append("The password will be sent without encryption.") }
        let isUsualPort = [80, 443, 0].contains(space.port)
        let host = isUsualPort ? space.host : "\(space.host):\(space.port)"
        let place = space.isProxy() ? "the proxy \(host)" : host
        let answer = await ask("Sign in to \(place)", detail: details.joined(separator: "\n"), confirm: "Sign In", cancel: "Cancel",
                               accessory: fields, focus: name, in: window)
        guard answer.isConfirmed else { return nil }
        return URLCredential(user: name.stringValue, password: password.stringValue, persistence: .forSession)
    }

    enum Permission {
        case allowed
        /// A remembered "no", or there was no window to ask in.
        case refused
        /// You said no just now.
        case refusedNow
    }

    /// A permission for `site`, from what was remembered or by asking. With no site to
    /// name (a local page), it asks every time.
    static func permission(for kinds: [SitePermissions.Kind], title: String, detail: String = "", confirm: String = "Allow",
                           on site: String, in window: NSWindow?) async -> Permission {
        let store = SitePermissions.shared
        let known = site.isEmpty ? [nil] : kinds.map { store.answer(for: $0, on: site) }
        if known.contains(false) { return .refused }
        if known.allSatisfy({ $0 == true }) { return .allowed }
        guard let window else { return .refused }
        let answer = await ask(title, detail: detail, confirm: confirm, cancel: "Don't Allow", checkbox: site.isEmpty ? nil : "Remember for \(site)", in: window)
        if answer.isChecked { kinds.forEach { store.remember(answer.isConfirmed, for: $0, on: site) } }
        return answer.isConfirmed ? .allowed : .refusedNow
    }
}
