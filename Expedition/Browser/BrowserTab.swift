import Foundation
import UIKit
import WebKit
import SwiftUI
import Observation

/// One browser tab: owns a WKWebView and mirrors its state for SwiftUI.
@MainActor
@Observable
final class BrowserTab: NSObject, Identifiable {
    let id = UUID()
    let webView: WKWebView

    var title: String = ""
    var url: URL?
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
    var progress: Double = 0
    var snapshot: UIImage?
    /// Set when the last page failed to load. Shown over whatever was there before.
    var loadError: LoadError?

    /// Home-network devices ("host:port") whose unrecognised certificate the person accepted.
    /// Kept only until the app closes.
    private static var acceptedDevices: Set<String> = []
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

    init(browser: BrowserModel, configuration: WKWebViewConfiguration? = nil) {
        self.browser = browser
        let config = configuration ?? BrowserTab.makeConfiguration()
        let webView = WKWebView(frame: .zero, configuration: config)
        self.webView = webView
        super.init()

        webView.allowsBackForwardNavigationGestures = true   // edge swipe back/forward
        webView.allowsLinkPreview = true
        webView.isInspectable = true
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
        applyBlocker(for: nil)
        applyZoom()
    }

    static func makeConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.websiteDataStore = .default()
        return config
    }

    private func observe() {
        observations = [
            webView.observe(\.title, options: .new) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.title = wv.title ?? "" }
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
        startLoad(url)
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
        BrowserTab.acceptedDevices.insert(BrowserTab.deviceKey(loadError.url))
        load(loadError.url)
    }

    private static func deviceKey(_ url: URL) -> String { "\(url.host() ?? ""):\(url.port ?? 443)" }

    /// The address to show: the one that failed, or the page's own.
    var shownURL: URL? { loadError?.url ?? url }

    /// Whether to show the padlock. Not for certificates the person had to wave through.
    var isSecure: Bool {
        guard loadError == nil, let url, url.scheme == "https" else { return false }
        return !BrowserTab.acceptedDevices.contains(BrowserTab.deviceKey(url))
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
        // In split view each pane is about phone-sized, so it follows the folded-portrait rule.
        guard let browser else { return false }
        return AppSettings.wantsDesktop(in: browser.isSplit ? .foldedPortrait : browser.screenMode)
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
        let percent = AppSettings.zoomPercent(in: browser.screenMode)
        // The width this page actually gets (half the screen in split view).
        let screenWidth = webView.bounds.width > 0 ? webView.bounds.width : browser.screenSize.width
        let width: Int? = (percent == 100 || screenWidth <= 0) ? nil : Int((screenWidth * 100 / CGFloat(percent)).rounded())
        guard width != appliedViewportWidth else { return }
        appliedViewportWidth = width

        let script = BrowserTab.viewportScript(width: width, scale: CGFloat(percent) / 100)
        // Future page loads in this tab: re-install the script with the new width.
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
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
        return browser?.isBlockerEnabled(forHost: host) ?? true
    }

    /// Adds or removes the rule list for the site about to load.
    func applyBlocker(for host: String?) {
        let controller = webView.configuration.userContentController
        let enabled: Bool = {
            guard AppSettings.blockerEnabled else { return false }
            guard let host else { return true }
            return browser?.isBlockerEnabled(forHost: host) ?? true
        }()
        ContentBlocker.shared.whenReady { list in
            guard let list else { return }
            controller.remove(list)
            if enabled { controller.add(list) }
        }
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
        updatePull(sv)
        guard browser?.activeTab === self else { return }
        let y = sv.contentOffset.y
        let delta = y - lastScrollY
        lastScrollY = y
        guard sv.isTracking || sv.isDecelerating else { return }
        if y <= 0 {
            browser?.setChromeVisible(true)
        } else if delta > 6 {
            browser?.setChromeVisible(false)
        } else if delta < -6 {
            browser?.setChromeVisible(true)
        }
    }

    private func updatePull(_ sv: UIScrollView) {
        // Pull distance is driven by the finger in handlePan (many sites disable the
        // page's own overscroll bounce, so it can't be read from contentOffset alone).
    }

    @ObservationIgnored private var pullStartY: CGFloat?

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
            // tel:, mailto:, App Store links, etc.
            await UIApplication.shared.open(url)
            return (.cancel, preferences)
        }
        if action.targetFrame?.isMainFrame ?? true {
            applyBlocker(for: action.request.url?.host())
            let desktop = wantsDesktop
            appliedDesktop = desktop
            preferences.preferredContentMode = desktop ? .desktop : .mobile
        }
        return (.allow, preferences)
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
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust,
           space.host.isPrivateNetworkHost,
           BrowserTab.acceptedDevices.contains("\(space.host):\(space.port)") {
            return (.useCredential, URLCredential(trust: trust))
        }
        return (.performDefaultHandling, nil)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        httpOriginal = nil
        browser?.setChromeVisible(true)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        browser?.recordVisit(tab: self)
        browser?.saveSession()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

extension BrowserTab: WKUIDelegate {
    /// target=_blank and window.open → open a new tab.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let browser else { return nil }
        let tab = browser.newTab(configuration: configuration, activate: true)
        return tab.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        browser?.close(self)
    }
}
