import Foundation
import SwiftUI
import SwiftData
import WebKit
import Observation

@MainActor
@Observable
final class BrowserModel {
    var tabs: [BrowserTab] = []
    var activeID: UUID?
    var chromeVisible = true
    var showingTabs = false
    var sheet: Sheet?
    var focusAddressBar = false

    /// Temporarily shows the system status bar (on launch, or when the pill's clock is tapped).
    var statusBarRevealed = false
    @ObservationIgnored private var revealToken = 0

    func revealStatusBar(for seconds: Double = 3) {
        revealToken += 1
        let token = revealToken
        withAnimation(.easeInOut(duration: 0.25)) { statusBarRevealed = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.revealToken == token else { return }
            withAnimation(.easeInOut(duration: 0.35)) { self.statusBarRevealed = false }
        }
    }

    // MARK: Split view (unfolded only)

    /// User preference: show two tabs side by side when unfolded.
    var splitViewEnabled = UserDefaults.standard.bool(forKey: SettingsKey.splitView) {
        didSet {
            UserDefaults.standard.set(splitViewEnabled, forKey: SettingsKey.splitView)
            if isSplit { ensurePartner() }
            activeTab?.reloadIfDesktopModeChanged()
            partnerTab?.reloadIfDesktopModeChanged()
        }
    }
    /// The tab in the pane that isn't active.
    var partnerID: UUID?
    /// Whether the active tab is in the left pane.
    var activeOnLeft = true

    var isSplit: Bool { splitViewEnabled && screenMode == .unfolded }

    var partnerTab: BrowserTab? {
        guard let partnerID, partnerID != activeID else { return nil }
        return tabs.first { $0.id == partnerID }
    }

    /// (left, right) tabs while split.
    var splitTabs: (BrowserTab?, BrowserTab?) {
        activeOnLeft ? (activeTab, partnerTab) : (partnerTab, activeTab)
    }

    /// Makes sure the second pane has a tab: the most recent other tab, or a new blank one.
    func ensurePartner() {
        guard isSplit, partnerTab == nil else { return }
        if let other = tabs.last(where: { $0.id != activeID }) {
            partnerID = other.id
        } else {
            let tab = BrowserTab(browser: self, configuration: nil)
            tabs.append(tab)
            partnerID = tab.id
        }
    }

    /// Makes a pane's tab the active one (where the pill's controls act).
    func focus(_ tab: BrowserTab) {
        guard tab.id != activeID else { return }
        if isSplit, tab.id == partnerID {
            partnerID = activeID
            activeID = tab.id
            activeOnLeft.toggle()
            chromeVisible = true
        }
    }

    /// Folded portrait, folded landscape or unfolded. Each has its own desktop-site default.
    var screenMode: ScreenMode = .foldedPortrait {
        didSet {
            guard oldValue != screenMode else { return }
            if isSplit { ensurePartner() }
            tabs.forEach { $0.applyZoom() }
            activeTab?.reloadIfDesktopModeChanged()
            partnerTab?.reloadIfDesktopModeChanged()
        }
    }

    /// Full screen size in points (used for the zoom/viewport width).
    var screenSize: CGSize = .zero

    func updateScreenMode(for size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        if screenSize != size {
            screenSize = size
            tabs.forEach { $0.applyZoom() }
        }
        // The large inner screen is the only one whose shorter side is this big.
        if min(size.width, size.height) >= 600 {
            screenMode = .unfolded
        } else {
            screenMode = size.width > size.height ? .foldedLandscape : .foldedPortrait
        }
    }

    enum Sheet: String, Identifiable {
        case bookmarks, history, settings
        var id: String { rawValue }
    }

    @ObservationIgnored let context: ModelContext

    init(context: ModelContext) {
        self.context = context
        restoreSession()
        if tabs.isEmpty { newTab(activate: true) }
    }

    var activeTab: BrowserTab? {
        tabs.first { $0.id == activeID } ?? tabs.first
    }

    func isVisible(_ tab: BrowserTab) -> Bool {
        tab === activeTab || (isSplit && tab === partnerTab)
    }

    var visibleTabs: [BrowserTab] { tabs.filter(isVisible) }

    // MARK: - Tabs

    @discardableResult
    func newTab(url: URL? = nil, configuration: WKWebViewConfiguration? = nil, activate: Bool) -> BrowserTab {
        let tab = BrowserTab(browser: self, configuration: configuration)
        tabs.append(tab)
        if activate { activeID = tab.id }
        if let url { tab.load(url) }
        if url == nil && configuration == nil { focusAddressBar = true }
        chromeVisible = true
        return tab
    }

    func select(_ tab: BrowserTab) {
        if isSplit, tab.id == partnerID { focus(tab); return }
        activeID = tab.id
        chromeVisible = true
        tab.reloadIfDesktopModeChanged()
    }

    func close(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tab.webView.stopLoading()
        tabs.remove(at: index)
        if tabs.isEmpty {
            newTab(activate: true)
        } else if activeID == tab.id {
            if isSplit, let partner = partnerTab {
                activeID = partner.id
                partnerID = nil
            } else if let opener = tab.opener, tabs.contains(where: { $0 === opener }) {
                activeID = opener.id
            } else {
                activeID = tabs[min(index, tabs.count - 1)].id
            }
        }
        if partnerID == tab.id { partnerID = nil }
        if isSplit { ensurePartner() }
        saveSession()
    }

    func closeAll() {
        tabs.forEach { $0.webView.stopLoading() }
        tabs.removeAll()
        partnerID = nil
        newTab(activate: true)
        if isSplit { ensurePartner() }
        saveSession()
    }

    func openTabSwitcher() async {
        await activeTab?.takeSnapshot()
        showingTabs = true
    }

    // MARK: - Navigation

    func open(_ text: String) {
        guard let url = text.asNavigableURL() else { return }
        (activeTab ?? newTab(activate: true)).load(url)
    }

    func openInNewTab(_ url: URL) {
        newTab(url: url, activate: true)
    }

    // MARK: - Page zoom (per screen mode)

    var zoomPercent: Int { AppSettings.zoomPercent(in: screenMode) }

    func stepZoom(_ direction: Int) {
        let steps = AppSettings.zoomSteps
        let current = zoomPercent
        let index = steps.firstIndex(where: { $0 >= current }) ?? steps.count - 1
        let next = steps[max(0, min(steps.count - 1, index + direction))]
        setZoom(next)
    }

    func setZoom(_ percent: Int) {
        AppSettings.setZoomPercent(percent, in: screenMode)
        tabs.forEach { $0.applyZoom() }
        zoomRevision += 1
    }

    /// Bumped when zoom changes so menus showing the percentage refresh.
    var zoomRevision = 0

    func setChromeVisible(_ visible: Bool) {
        guard chromeVisible != visible else { return }
        withAnimation(.snappy(duration: 0.25)) { chromeVisible = visible }
    }

    // MARK: - Bookmarks & history

    func recordVisit(tab: BrowserTab) {
        guard let url = tab.url, url.scheme?.hasPrefix("http") == true else { return }
        let urlString = url.absoluteString
        var recent = FetchDescriptor<HistoryEntry>(sortBy: [SortDescriptor(\.visited, order: .reverse)])
        recent.fetchLimit = 1
        if let last = try? context.fetch(recent).first, last.urlString == urlString {
            last.visited = .now
            last.title = tab.title
        } else {
            context.insert(HistoryEntry(title: tab.title, urlString: urlString))
        }
        try? context.save()
    }

    func bookmark(for url: URL?) -> Bookmark? {
        guard let s = url?.absoluteString else { return nil }
        let d = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.urlString == s })
        return try? context.fetch(d).first
    }

    func toggleBookmark(tab: BrowserTab) {
        guard let url = tab.url else { return }
        if let existing = bookmark(for: url) {
            context.delete(existing)
        } else {
            context.insert(Bookmark(title: tab.title.isEmpty ? tab.displayHost : tab.title, urlString: url.absoluteString))
        }
        try? context.save()
    }

    func clearHistory() {
        try? context.delete(model: HistoryEntry.self)
        try? context.save()
    }

    /// Signs out of every website and removes everything they've stored.
    func clearWebsiteData() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                      modifiedSince: .distantPast)
        visibleTabs.filter { $0.url != nil }.forEach { $0.reload() }
    }

    // MARK: - Per-site content blocker

    func isBlockerEnabled(forHost host: String) -> Bool {
        let d = FetchDescriptor<SiteSetting>(predicate: #Predicate { $0.host == host })
        return (try? context.fetch(d).first)?.blockerEnabled ?? true
    }

    func setBlocker(_ enabled: Bool, forHost host: String) {
        let d = FetchDescriptor<SiteSetting>(predicate: #Predicate { $0.host == host })
        if let existing = try? context.fetch(d).first {
            existing.blockerEnabled = enabled
        } else {
            context.insert(SiteSetting(host: host, blockerEnabled: enabled))
        }
        try? context.save()
    }

    func toggleBlockerForActiveSite() {
        guard let tab = activeTab, let host = tab.url?.host() else { return }
        setBlocker(!isBlockerEnabled(forHost: host), forHost: host)
        tab.applyBlocker(for: host)
        tab.webView.reload()
    }

    // MARK: - Session restore

    func saveSession() {
        // Blank tabs aren't saved, so count positions among the ones that are.
        let saved = tabs.filter { $0.shownURL != nil }
        let active = saved.firstIndex { $0.id == activeID } ?? max(0, saved.count - 1)
        UserDefaults.standard.set(["urls": saved.compactMap { $0.shownURL?.absoluteString },
                                   "titles": saved.map(\.title),
                                   "active": active], forKey: SettingsKey.session)
    }

    private func restoreSession() {
        guard let saved = UserDefaults.standard.dictionary(forKey: SettingsKey.session),
              let urls = saved["urls"] as? [String], !urls.isEmpty else { return }
        let titles = saved["titles"] as? [String] ?? []
        for (index, s) in urls.enumerated() {
            guard let url = URL(string: s) else { continue }
            // Only the tab on screen loads now. The rest load when they're opened.
            let tab = BrowserTab(browser: self)
            tab.pendingURL = url
            if titles.indices.contains(index) { tab.title = titles[index] }
            tabs.append(tab)
        }
        guard !tabs.isEmpty else { return }
        let active = saved["active"] as? Int ?? 0
        activeID = tabs[min(max(active, 0), tabs.count - 1)].id
        focusAddressBar = false
    }
}
