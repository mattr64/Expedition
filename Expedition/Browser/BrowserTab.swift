import Foundation
import UIKit
import WebKit
import SwiftUI
import Observation
import CryptoKit

/// One browser tab: owns a WKWebView and mirrors its state for SwiftUI.
@MainActor
@Observable
final class BrowserTab: NSObject, Identifiable {
    let id = UUID()
    let webView: WKWebView
    /// Private tabs leave no history, aren't reopened at launch, and forget cookies once they're all closed.
    let isPrivate: Bool
    /// Kept in memory only, and shared by every open private tab.
    private static var privateStore: WKWebsiteDataStore?

    /// Forgets private cookies and anything else sites stored. Called when the last private tab closes.
    static func endPrivateSession() {
        guard let store = privateStore else { return }
        privateStore = nil
        Task { await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) }
    }

    /// The half of split view it belongs to. Kept when only one page is showing.
    var side: Side = .left
    var title: String = ""
    var url: URL?
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
    var progress: Double = 0
    var snapshot: UIImage?
    /// Set when the last page failed to load. Shown over whatever was there before.
    var loadError: LoadError?

    /// A page to load once this tab is first looked at (tabs restored at launch wait their turn).
    var pendingURL: URL?
    /// The page's process was closed while the tab was hidden, so it needs loading again.
    @ObservationIgnored private var needsReload = false
    @ObservationIgnored private var lastCrash: Date?
    /// The tab that opened this one. Closing this tab goes back to it.
    @ObservationIgnored weak var opener: BrowserTab?

    /// Pop-up messages shown by the current page, and whether the person has had enough of them.
    @ObservationIgnored var dialogCount = 0
    @ObservationIgnored var dialogsBlocked = false

    /// Home-network devices ("host:port") whose unrecognised certificate the person accepted, with
    /// that certificate's fingerprint. A different certificate at the same address asks again.
    /// Kept only until the app closes.
    private static var acceptedDevices: [String: Data] = [:]
    @ObservationIgnored private var seenCertificates: [String: Data] = [:]
    /// The http address we started from when trying https instead.
    @ObservationIgnored private var httpOriginal: URL?

    /// nil = follow the global default; true/false = this tab's own choice.
    var desktopOverride: Bool?

    // MARK: Pull to refresh
    /// How far the page is pulled down past the top (points).
    var pullDistance: CGFloat = 0
    /// Bumped each time a pull-to-refresh fires (the indicator bounces on change).
    var refreshCount = 0
    static let pullThreshold: CGFloat = 72
    @ObservationIgnored private var pullArmed = false

    @ObservationIgnored weak var browser: BrowserModel?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var lastScrollY: CGFloat = 0
    @ObservationIgnored private var appliedDesktop: Bool?

    init(browser: BrowserModel, configuration: WKWebViewConfiguration? = nil, isPrivate: Bool = false) {
        self.browser = browser
        self.isPrivate = isPrivate
        let config = configuration ?? BrowserTab.makeConfiguration(isPrivate: isPrivate)
        let webView = WKWebView(frame: .zero, configuration: config)
        self.webView = webView
        super.init()

        webView.allowsBackForwardNavigationGestures = true   // edge swipe back/forward
        webView.allowsLinkPreview = true
        webView.isFindInteractionEnabled = true
        #if DEBUG
        webView.isInspectable = true
        #endif
        webView.backgroundColor = .systemBackground
        webView.isOpaque = false
        webView.underPageBackgroundColor = .systemBackground
        // Run the page truly edge to edge: no automatic safe-area insets.
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.contentInset = .zero
        webView.scrollView.scrollIndicatorInsets = .zero
        webView.insetsLayoutMarginsFromSafeArea = false
        webView.navigationDelegate = self
        webView.uiDelegate = self

        webView.scrollView.alwaysBounceVertical = true
        webView.scrollView.panGestureRecognizer.addTarget(self, action: #selector(handlePan(_:)))

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        webView.addGestureRecognizer(tap)

        observe()
        let controller = webView.configuration.userContentController
        controller.add(LinkDragListener(tab: self), contentWorld: .defaultClient, name: LinkDragListener.name)
        controller.addUserScript(LinkDragListener.script)
        applyBlocker(for: nil)
        applyZoom()
    }

    static func makeConfiguration(isPrivate: Bool) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        if isPrivate {
            let store = privateStore ?? .nonPersistent()
            privateStore = store
            config.websiteDataStore = store
        } else {
            config.websiteDataStore = .default()
        }
        return config
    }

    private func observe() {
        observations = [
            webView.observe(\.title, options: .new) { [weak self] wv, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.title = wv.title ?? ""
                    self.browser?.titleArrived(for: self)
                }
            },
            webView.observe(\.url, options: .new) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.url = wv.url }
            },
            webView.observe(\.canGoBack, options: .new) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.canGoBack = wv.canGoBack }
            },
            webView.observe(\.canGoForward, options: .new) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.canGoForward = wv.canGoForward }
            },
            webView.observe(\.isLoading, options: .new) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.isLoading = wv.isLoading }
            },
            webView.observe(\.estimatedProgress, options: .new) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.progress = wv.estimatedProgress }
            },
            webView.scrollView.observe(\.contentOffset, options: .new) { [weak self] sv, _ in
                MainActor.assumeIsolated { self?.scrolled(sv) }
            },
        ]
    }

    // MARK: - Navigation

    func load(_ url: URL) {
        appliedDesktop = wantsDesktop
        httpOriginal = nil
        pendingURL = nil
        needsReload = false
        startLoad(url)
    }

    /// Called when the tab comes on screen.
    func wake() {
        if let pendingURL {
            load(pendingURL)
        } else if needsReload {
            needsReload = false
            webView.reload()
        }
    }

    private func startLoad(_ url: URL) {
        var request = URLRequest(url: url)
        // A device at home either answers quickly or isn't there.
        if url.host()?.isPrivateNetworkHost == true { request.timeoutInterval = 15 }
        webView.load(request)
    }

    /// Reloads the page, or tries the failed address again.
    func reload() {
        if let loadError { load(loadError.url) } else { webView.reload() }
    }

    var canLeaveError: Bool { loadError != nil && webView.url != nil }

    /// Back from an error returns to the page that was showing before it.
    func goBack() {
        if canLeaveError { loadError = nil } else { webView.goBack() }
    }

    func continueDespiteCertificate() {
        guard let loadError, loadError.canContinue else { return }
        let key = BrowserTab.deviceKey(loadError.url)
        BrowserTab.acceptedDevices[key] = seenCertificates[key]
        load(loadError.url)
    }

    private static func deviceKey(_ url: URL) -> String { "\(url.host() ?? ""):\(url.port ?? 443)" }

    /// The address to show: the one that failed, or the page's own.
    var shownURL: URL? { loadError?.url ?? url ?? pendingURL }

    /// Whether to show the padlock. Not for certificates the person had to wave through.
    var isSecure: Bool {
        guard loadError == nil, let url, url.scheme == "https" else { return false }
        return BrowserTab.acceptedDevices[BrowserTab.deviceKey(url)] == nil
    }

    private func failed(_ error: Error) {
        let error = error as NSError
        // Not failures: a newer page took over, or the link became a download or another app.
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain", [102, 204].contains(error.code) { return }
        guard let failedURL = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? url else { return }

        let failure = LoadError(url: failedURL, error: error)
        // Some home devices only speak https, so try that before giving up.
        if failure.kind == .refused, failure.isLocal, failedURL.scheme == "http", failedURL.port == nil, httpOriginal == nil,
           var parts = URLComponents(url: failedURL, resolvingAgainstBaseURL: false) {
            parts.scheme = "https"
            if let secure = parts.url {
                httpOriginal = failedURL
                startLoad(secure)
                return
            }
        }
        if let httpOriginal, failure.kind == .refused || failure.kind == .timedOut {
            loadError = LoadError(url: httpOriginal, error: error)
        } else {
            loadError = failure
        }
        httpOriginal = nil
        browser?.setChromeVisible(true)
    }

    var displayHost: String {
        guard let host = shownURL?.host() else { return shownURL?.absoluteString ?? "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    // MARK: - Desktop site

    var wantsDesktop: Bool {
        if let desktopOverride { return desktopOverride }
        guard let browser else { return false }
        return browser.isSplit ? AppSettings.wantsDesktopInSplit : AppSettings.wantsDesktop(in: browser.screenMode)
    }

    func setDesktop(_ desktop: Bool?) {
        desktopOverride = desktop
        reloadIfDesktopModeChanged()
    }

    /// Reloads when the effective desktop/mobile mode differs from what the page was loaded with.
    func reloadIfDesktopModeChanged() {
        guard let appliedDesktop, appliedDesktop != wantsDesktop, url != nil else { return }
        self.appliedDesktop = wantsDesktop
        webView.reload()
    }

    // MARK: - Page zoom

    /// "Higher DPI" zoom: tells the page its screen is wider than it is (e.g. 904 px
    /// instead of 678 at 75%), so it lays out more content and WebKit shrinks it to fit.
    /// Works on mobile and desktop sites alike. 100% leaves the page's own viewport alone.
    @ObservationIgnored private var appliedViewportWidth: Int?

    func applyZoom() {
        guard let browser else { return }
        let percent = AppSettings.zoomPercent(in: browser.pageLayout)
        // The width this page actually gets (half the screen in split view).
        let screenWidth = webView.bounds.width > 0 ? webView.bounds.width : browser.screenSize.width
        let width: Int? = (percent == 100 || screenWidth <= 0) ? nil : Int((screenWidth * 100 / CGFloat(percent)).rounded())
        guard width != appliedViewportWidth else { return }
        appliedViewportWidth = width

        let script = BrowserTab.viewportScript(width: width, scale: CGFloat(percent) / 100)
        // Future page loads in this tab: re-install the script with the new width.
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(LinkDragListener.script)
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        // The page that's showing now.
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private static func viewportScript(width: Int?, scale: CGFloat) -> String {
        let w = width.map(String.init) ?? "null"
        let s = String(format: "%.4f", scale)
        return """
        (function(w, s) {
          var m = document.querySelector('meta[name="viewport"]');
          if (!m) {
            if (w === null) return 'none';
            m = document.createElement('meta'); m.name = 'viewport';
            (document.head || document.documentElement).appendChild(m);
          }
          if (m.dataset.duoOriginal === undefined) m.dataset.duoOriginal = m.getAttribute('content') || '';
          m.setAttribute('content', w === null ? m.dataset.duoOriginal
            : 'width=' + w + ', initial-scale=' + s + ', minimum-scale=' + s);
        })(\(w), \(s));
        """
    }

    // MARK: - Content blocker

    var blockerActive: Bool {
        guard AppSettings.blockerEnabled else { return false }
        guard let host = url?.host() else { return true }
        return browser?.isBlockerEnabled(forHost: host, isPrivate: isPrivate) ?? true
    }

    /// Adds or removes the rule list for the site about to load.
    func applyBlocker(for host: String?) {
        let controller = webView.configuration.userContentController
        let enabled: Bool = {
            guard AppSettings.blockerEnabled else { return false }
            guard let host else { return true }
            return browser?.isBlockerEnabled(forHost: host, isPrivate: isPrivate) ?? true
        }()
        ContentBlocker.shared.whenReady { list in
            guard let list else { return }
            controller.remove(list)
            if enabled { controller.add(list) }
        }
    }

    // MARK: - Find on page

    func findOnPage() {
        browser?.setChromeVisible(false)   // the find bar takes the pill's place
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    // MARK: - Snapshots

    func takeSnapshot() async {
        guard webView.bounds.width > 0 else { return }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = 360
        if let image = try? await webView.takeSnapshot(configuration: config) {
            snapshot = image
        }
    }

    // MARK: - Pill auto-hide

    private func scrolled(_ sv: UIScrollView) {
        guard browser?.activeTab === self else { return }
        let y = sv.contentOffset.y
        let delta = y - lastScrollY
        lastScrollY = y
        guard sv.isTracking || sv.isDragging || sv.isDecelerating else { return }
        if y <= 0 {
            browser?.setChromeVisible(true)
        } else if delta > 6 {
            browser?.setChromeVisible(false)
        } else if delta < -6 {
            browser?.setChromeVisible(true)
        }
    }

    @ObservationIgnored private var pullStartY: CGFloat?

    /// Pull distance follows the finger rather than contentOffset, because many sites
    /// turn off the page's own overscroll bounce.
    @objc private func handlePan(_ gr: UIPanGestureRecognizer) {
        let sv = webView.scrollView
        let atTop = sv.contentOffset.y <= 1
        switch gr.state {
        case .began:
            pullStartY = nil
        case .changed:
            guard url != nil, atTop else {
                pullStartY = nil
                if pullDistance != 0 { setPull(0) }
                return
            }
            let y = gr.translation(in: webView).y
            if pullStartY == nil { pullStartY = y }
            // Rubber-band feel: the page moves a bit slower than the finger.
            let raw = max(0, y - (pullStartY ?? y))
            let pull = raw * 0.55
            setPull(pull)
            if pull >= BrowserTab.pullThreshold, !pullArmed {
                pullArmed = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else if pull < BrowserTab.pullThreshold {
                pullArmed = false
            }
        case .ended, .cancelled, .failed:
            let fire = url != nil && pullDistance >= BrowserTab.pullThreshold
            if fire {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                refreshCount += 1
                reload()
            }
            pullArmed = false
            pullStartY = nil
            // Spring the page (and Jimothy, who follows pullDistance) back up.
            UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.62,
                           initialSpringVelocity: 0.4, options: [.allowUserInteraction]) {
                self.webView.transform = .identity
            }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.62)) { pullDistance = 0 }
        default:
            break
        }
    }

    /// Updates the pull and slides the page down by whatever the site's own bounce didn't.
    private func setPull(_ pull: CGFloat) {
        pullDistance = pull
        let bounced = max(0, -webView.scrollView.contentOffset.y)
        let extra = max(0, pull - bounced)
        webView.transform = CGAffineTransform(translationX: 0, y: extra)
    }

    @objc private func handleTap(_ gr: UITapGestureRecognizer) {
        browser?.focus(self)   // split view: tapping a pane makes it the active one
        let p = gr.location(in: webView)
        if p.y > webView.bounds.height - 90 {
            browser?.setChromeVisible(true)
        }
    }
}

extension BrowserTab: UIGestureRecognizerDelegate {
    nonisolated func gestureRecognizer(_ g: UIGestureRecognizer,
                                       shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

extension BrowserTab: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        if let url = action.request.url, let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "data", "blob", "file", "javascript"].contains(scheme) {
            // tel:, mailto:, App Store links, etc. Asked about separately so the page isn't held up.
            let tapped = action.navigationType == .linkActivated
            Task { await openOutside(url, tapped: tapped) }
            return (.cancel, preferences)
        }
        if action.shouldPerformDownload { return (.download, preferences) }
        // No target frame means it's opening in a new tab, which does this for itself.
        if action.targetFrame?.isMainFrame == true {
            // Try the encrypted version of http links first. Devices on a home network rarely have one.
            if let host = action.request.url?.host(), !host.isLocalNetworkAddress {
                preferences.preferredHTTPSNavigationPolicy = .automaticFallbackToHTTP
            }
            applyBlocker(for: action.request.url?.host())
            let desktop = wantsDesktop
            appliedDesktop = desktop
            preferences.preferredContentMode = desktop ? .desktop : .mobile
        }
        return (.allow, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let http = response.response as? HTTPURLResponse
        let attachment = http?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false
        return attachment || !response.canShowMIMEType ? .download : .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        Downloads.shared.start(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        Downloads.shared.start(download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard space.host.isPrivateNetworkHost, let trust = space.serverTrust,
                  let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else { break }
            let key = "\(space.host):\(space.port)"
            let fingerprint = Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data))
            seenCertificates[key] = fingerprint
            if BrowserTab.acceptedDevices[key] == fingerprint { return (.useCredential, URLCredential(trust: trust)) }
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest:
            return await signIn(for: challenge)
        default:
            break
        }
        return (.performDefaultHandling, nil)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        httpOriginal = nil
        dialogCount = 0
        dialogsBlocked = false
        if browser?.activeTab === self { browser?.setChromeVisible(true) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        browser?.recordVisit(tab: self)
        browser?.saveSession()
    }

    /// iOS closes pages to free up memory. Hidden tabs wait until they're needed again, and a
    /// page that keeps crashing stops with a message instead of reloading forever.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard browser?.isVisible(self) == true else { needsReload = true; return }
        if let lastCrash, lastCrash.timeIntervalSinceNow > -20, let url {
            loadError = LoadError(crashed: url)
        } else {
            lastCrash = .now
            webView.reload()
        }
    }
}

extension BrowserTab: WKUIDelegate {
    /// target=_blank and window.open → open a new tab.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let browser else { return nil }
        // The new tab arrives sharing this tab's ad blocker and zoom settings. Give it its own.
        configuration.userContentController = WKUserContentController()
        let tab = browser.newTab(configuration: configuration, isPrivate: isPrivate, side: side, activate: true)
        tab.opener = self
        return tab.webView
    }

    /// Holding a link: adds ways to open it to the usual menu.
    func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                 completionHandler: @escaping @MainActor (UIContextMenuConfiguration?) -> Void) {
        guard let url = elementInfo.linkURL, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let browser else {
            completionHandler(nil)
            return
        }
        completionHandler(UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] suggested in
            guard let self else { return nil }
            var actions = [UIAction(title: "Open in New Tab", image: UIImage(systemName: "plus.square.on.square")) { _ in
                browser.openLink(url, from: self, isPrivate: self.isPrivate)
            }]
            if !self.isPrivate {
                actions.append(UIAction(title: "Open in Private Tab", image: UIImage(systemName: "eye.slash")) { _ in
                    browser.openLink(url, from: self, isPrivate: true)
                })
            }
            if browser.screenMode == .unfolded {
                actions.append(UIAction(title: browser.isSplit ? "Open on Other Side" : "Open in Split View",
                                        image: UIImage(systemName: "rectangle.split.2x1")) { _ in
                    browser.openOnOtherSide(url, from: self)
                })
            }
            return UIMenu(children: [UIMenu(options: .displayInline, children: actions)] + suggested)
        })
    }

    func webViewDidClose(_ webView: WKWebView) {
        browser?.close(self)
    }
}

/// Hears when someone starts dragging a link in a page, so there's somewhere to drop it.
/// WebKit has no other way of telling us. It runs in a world of its own that pages can't reach.
final class LinkDragListener: NSObject, WKScriptMessageHandler {
    static let name = "linkDrag"
    private weak var tab: BrowserTab?

    init(tab: BrowserTab) { self.tab = tab }

    static let script = WKUserScript(source: """
        (function() {
          const say = (url) => webkit.messageHandlers.linkDrag.postMessage(url);
          let dragging = false;
          const stop = () => { if (dragging) { dragging = false; say(''); } };
          window.addEventListener('dragstart', (e) => {
            if (!e.isTrusted) return;
            const at = e.target && e.target.nodeType === 3 ? e.target.parentElement : e.target;
            const link = at && at.closest ? at.closest('a[href]') : null;
            if (!link || !/^https?:/i.test(link.href)) return;
            setTimeout(() => { if (!e.defaultPrevented) { dragging = true; say(link.href); } }, 0);
          }, true);
          window.addEventListener('dragend', stop, true);
          window.addEventListener('pointerdown', stop, true);
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let tab, let browser = tab.browser, let text = message.body as? String else { return }
        if let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
           browser.isVisible(tab), browser.screenMode == .unfolded {
            withAnimation(.snappy(duration: 0.2)) { browser.draggedLink = .init(url: url, tab: tab) }
        } else if browser.draggedLink?.tab === tab {
            withAnimation(.snappy(duration: 0.2)) { browser.draggedLink = nil }
        }
    }
}
