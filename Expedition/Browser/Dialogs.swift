import UIKit
import WebKit

/// Finds somewhere to show an alert, and turns UIKit's callbacks into simple async calls.
@MainActor
enum Presenter {
    /// The front-most screen, or nil if it's busy or already showing an alert.
    static var top: UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        guard var top = windows.first?.rootViewController else { return nil }
        while let next = top.presentedViewController { top = next }
        guard !(top is UIAlertController), !top.isBeingPresented, !top.isBeingDismissed else { return nil }
        return top
    }

    /// Waits for the screen to be free. For things that mustn't be lost, like a finished download.
    static func whenFree() async -> UIViewController {
        while true {
            if UIApplication.shared.applicationState == .active, let top { return top }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Shows an alert and returns the index of the button tapped, plus what was typed.
    static func ask(_ title: String, message: String?, buttons: [(String, UIAlertAction.Style)],
                    fields: [(UITextField) -> Void] = [], on host: UIViewController) async -> (Int, [String]) {
        await withCheckedContinuation { done in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            fields.forEach { alert.addTextField(configurationHandler: $0) }
            for (index, button) in buttons.enumerated() {
                alert.addAction(UIAlertAction(title: button.0, style: button.1) { [weak alert] _ in
                    done.resume(returning: (index, alert?.textFields?.map { $0.text ?? "" } ?? []))
                })
            }
            host.present(alert, animated: true)
        }
    }

    static func tell(_ title: String, _ message: String) async {
        _ = await ask(title, message: message, buttons: [("OK", .default)], on: await whenFree())
    }
}

// MARK: - Messages and questions from web pages

extension BrowserTab {
    /// Shows a page's own dialog. Returns nil if it can't or shouldn't be shown.
    private func pageDialog(_ message: String, from frame: WKFrameInfo, buttons: [(String, UIAlertAction.Style)],
                            fields: [(UITextField) -> Void] = []) async -> (Int, [String])? {
        // Only the page on screen may interrupt.
        guard !dialogsBlocked, browser?.isVisible(self) == true, webView.window != nil,
              let host = Presenter.top else { return nil }
        dialogCount += 1
        var buttons = buttons
        let blockIndex = buttons.count
        // A page can open dialogs in an endless loop, so offer a way out.
        if dialogCount > 2 { buttons.append(("Stop Messages from This Page", .destructive)) }
        let site = frame.securityOrigin.host.isEmpty ? "This page" : frame.securityOrigin.host
        let answer = await Presenter.ask("\(site) says", message: String(message.prefix(2000)),
                                         buttons: buttons, fields: fields, on: host)
        if answer.0 == blockIndex { dialogsBlocked = true; return nil }
        return answer
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        _ = await pageDialog(message, from: frame, buttons: [("OK", .default)])
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await pageDialog(message, from: frame, buttons: [("Cancel", .cancel), ("OK", .default)])?.0 == 1
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        let answer = await pageDialog(prompt, from: frame, buttons: [("Cancel", .cancel), ("OK", .default)],
                                      fields: [{ $0.text = defaultText }])
        guard let answer, answer.0 == 1 else { return nil }
        return answer.1.first
    }

    // MARK: - Links that leave the browser

    /// Phone, email and app links. Asks first, so a page or an advert can't throw you into another app.
    func openOutside(_ url: URL, tapped: Bool) async {
        let scheme = url.scheme?.lowercased() ?? ""
        let wellKnown = ["tel", "mailto", "sms", "facetime"].contains(scheme)
        if !(wellKnown && tapped) {
            guard !dialogsBlocked, browser?.isVisible(self) == true, let host = Presenter.top else { return }
            dialogCount += 1
            let site = displayHost.isEmpty ? "This page" : displayHost
            var buttons: [(String, UIAlertAction.Style)] = [("Cancel", .cancel), ("Open", .default)]
            if dialogCount > 2 { buttons.append(("Stop Messages from This Page", .destructive)) }
            let choice = await Presenter.ask("Open another app?", message: "\(site) wants to open a “\(scheme)” link.",
                                             buttons: buttons, on: host).0
            if choice == 2 { dialogsBlocked = true }
            guard choice == 1 else { return }
        }
        if await UIApplication.shared.open(url) == false {
            await Presenter.tell("Couldn’t open the link", "None of your apps can open “\(scheme)” links.")
        }
    }

    // MARK: - Sign-in boxes (routers, network drives and some private sites)

    func signIn(for challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        // Reuse a password that already worked. Only ask for the site in the address bar, never for
        // something embedded in it, and give up after three wrong tries. (Default handling would keep
        // retrying the last wrong password, so refusals say no outright.)
        if challenge.previousFailureCount == 0, challenge.proposedCredential?.hasPassword == true {
            return (.performDefaultHandling, nil)
        }
        guard challenge.previousFailureCount < 3, space.host == webView.url?.host(),
              browser?.isVisible(self) == true, let host = Presenter.top else { return (.rejectProtectionSpace, nil) }

        var message = challenge.previousFailureCount > 0 ? "That didn’t work. Check your username and password." : "Enter your username and password."
        if space.protocol == "http" { message += "\n\nThis connection isn’t encrypted, so other people on the network could see them." }
        let answer = await Presenter.ask("Sign in to \(space.host)", message: message,
                                         buttons: [("Cancel", .cancel), ("Sign In", .default)],
                                         // Marked as one-time codes because iOS would otherwise offer to save them as
                                         // Expedition's own password, and suggest them for the wrong site later.
                                         fields: [
                                            { $0.placeholder = "Username"; $0.textContentType = .oneTimeCode
                                              $0.autocapitalizationType = .none; $0.autocorrectionType = .no },
                                            { $0.placeholder = "Password"; $0.textContentType = .oneTimeCode; $0.isSecureTextEntry = true },
                                         ], on: host)
        guard answer.0 == 1, answer.1.count == 2 else { return (.rejectProtectionSpace, nil) }
        // Remembered until the app closes, never saved.
        return (.useCredential, URLCredential(user: answer.1[0], password: answer.1[1], persistence: .forSession))
    }
}
