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

    /// True while the app isn't in front. Private pages hide themselves.
    var privateCovered = false
    /// Sites where a private tab turned the ad blocker off. Never saved.
    @ObservationIgnored private var privateBlockerOff: Set<String> = []

    /// Home-network devices for the start page, most recently opened first.
    var homeDevices: [HomeDevice] = [] {
        didSet { HomeDevices.save(homeDevices) }
    }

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
            tabs.forEach { $0.applyZoom() }
            activeTab?.reloadIfDesktopModeChanged()
            partnerTab?.reloadIfDesktopModeChanged()
        }
    }
    /// The tab in the pane that isn't active.
    var partnerID: UUID?
    /// Whether the active tab is in the left pane.
    var activeOnLeft = true

    /// How much of the screen the left page gets. iPad only: the Duo splits at its fold.
    var splitFraction: CGFloat = UserDefaults.standard.object(forKey: SettingsKey.splitFraction) as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(Double(splitFraction), forKey: SettingsKey.splitFraction) }
    }

    /// Keeps both pages wide enough to use.
    static func clampedSplit(_ fraction: CGFloat, width: CGFloat) -> CGFloat {
        let least = min(0.5, 290 / max(1, width))
        return min(1 - least, max(least, fraction))
    }

    /// Wide enough for a row of tabs: any iPad held either way, or an open Duo on its side.
    var fitsTabStrip: Bool { screenMode == .unfolded && screenSize.width >= 740 }

    /// A link being dragged out of a page, and the tab it came from.
    struct DraggedLink { let url: URL; let tab: BrowserTab }
    var draggedLink: DraggedLink?

    /// An address is being typed.
    var editingAddress = false
    /// A picture of the page being drawn on.
    var markup: MarkupPage?

    func markUpPage() {
        guard let tab = activeTab, tab.url != nil, tab.loadError == nil else { return }
        Task {
            guard let image = try? await tab.webView.takeSnapshot(configuration: nil) else {
                await Presenter.tell("Couldn\u{2019}t take a picture of this page", "Try again once it has finished loading.")
                return
            }
            markup = MarkupPage(image: image, title: tab.title.isEmpty ? tab.displayHost : tab.title)
        }
    }

    var isSplit: Bool { splitViewEnabled && screenMode == .unfolded }

    /// How pages are being shown right now.
    var pageLayout: PageLayout {
        let landscape = screenSize.width > screenSize.height
        switch screenMode {
        case .foldedPortrait: return .foldedPortrait
        case .foldedLandscape: return .foldedLandscape
        case .unfolded:
            if isSplit { return landscape ? .splitLandscape : .splitPortrait }
            return landscape ? .onePageLandscape : .onePagePortrait
        }
    }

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
        }
    }

    /// Full screen size in points (used for the zoom/viewport width).
    var screenSize: CGSize = .zero

    func updateScreenMode(for size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let firstTime = screenSize == .zero
        if screenSize != size {
            screenSize = size
            tabs.forEach { $0.applyZoom() }
        }
        if Device.isPad {
            // Only the width matters: a wide, short window still has room for two pages.
            screenMode = size.width >= 600 ? .unfolded : .foldedPortrait
        } else if min(size.width, size.height) >= 600 {
            // The Duo's inner screen is the only iPhone screen whose shorter side is this big.
            screenMode = .unfolded
        } else {
            screenMode = size.width > size.height ? .foldedLandscape : .foldedPortrait
        }
        // Dragging an iPad window's edge mustn't reload the page and lose what's been typed in it.
        // The next page opened there gets the right version anyway.
        if firstTime || !Device.isPad { visibleTabs.forEach { $0.reloadIfDesktopModeChanged() } }
    }

    enum Sheet: String, Identifiable {
        case bookmarks, history, settings
        var id: String { rawValue }
    }

    @ObservationIgnored let context: ModelContext

    init(context: ModelContext) {
        self.context = context
        loadHomeDevices()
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
    func newTab(url: URL? = nil, configuration: WKWebViewConfiguration? = nil, isPrivate: Bool = false,
                activate: Bool) -> BrowserTab {
        draggedLink = nil
        let tab = BrowserTab(browser: self, configuration: configuration, isPrivate: isPrivate)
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
        endPrivateSessionIfDone()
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
        endPrivateSessionIfDone()
        partnerID = nil
        newTab(activate: true)
        if isSplit { ensurePartner() }
        saveSession()
    }

    /// Moves to the next (or previous) tab, going round at the ends.
    func cycleTab(_ step: Int) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0 === activeTab }) else { return }
        select(tabs[(index + step + tabs.count) % tabs.count])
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

    /// Opens a link from a page in a tab of its own, which goes back to that page when closed.
    func openLink(_ url: URL, from tab: BrowserTab, isPrivate: Bool) {
        focus(tab)
        newTab(url: url, isPrivate: isPrivate, activate: true).opener = tab
    }

    /// Opens a link beside the page it came from, turning on split view if needed.
    func openOnOtherSide(_ url: URL, from tab: BrowserTab) {
        focus(tab)
        if isSplit, let partner = partnerTab, partner.shownURL == nil, partner.isPrivate == tab.isPrivate {
            partner.load(url)   // the other side is blank, so use that
            return
        }
        let other = newTab(url: url, isPrivate: tab.isPrivate, activate: false)
        other.opener = tab
        partnerID = other.id
        if !splitViewEnabled { splitViewEnabled = true }
    }

    /// Puts an open tab beside the current one.
    func showOnOtherSide(_ tab: BrowserTab) {
        guard tab.id != activeTab?.id else { return }
        partnerID = tab.id
        if !splitViewEnabled { splitViewEnabled = true }
    }

    func closeOthers(than tab: BrowserTab) {
        activeID = tab.id
        tabs.filter { $0 !== tab }.forEach { $0.webView.stopLoading() }
        tabs = [tab]
        partnerID = nil
        endPrivateSessionIfDone()
        if isSplit { ensurePartner() }
        saveSession()
    }

    // MARK: - Address bar suggestions

    /// Bookmarks first, then recent pages. Sites whose name starts with the text come before other matches.
    func suggestions(for typed: String, limit: Int = 5) -> [Suggestion] {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        var marks = FetchDescriptor<Bookmark>(
            predicate: #Predicate { $0.title.localizedStandardContains(text) || $0.urlString.localizedStandardContains(text) },
            sortBy: [SortDescriptor(\.created, order: .reverse)])
        marks.fetchLimit = 20
        var visits = FetchDescriptor<HistoryEntry>(
            predicate: #Predicate { $0.title.localizedStandardContains(text) || $0.urlString.localizedStandardContains(text) },
            sortBy: [SortDescriptor(\.visited, order: .reverse)])
        visits.fetchLimit = 60

        let found = ((try? context.fetch(marks)) ?? []).map { ($0.title, $0.urlString, true) }
            + ((try? context.fetch(visits)) ?? []).map { ($0.title, $0.urlString, false) }
        var seen: Set<String> = []
        let unique = found.compactMap { title, address, isBookmark -> Suggestion? in
            // Same name on the same site counts once: login pages often have a new address every time.
            guard let url = URL(string: address),
                  seen.insert("\(url.host() ?? "")\(url.port ?? 0) \(title.isEmpty ? address : title)").inserted else { return nil }
            return Suggestion(title: title, url: url, isBookmark: isBookmark)
        }
        let startsWithText = { (s: Suggestion) -> Bool in
            let host = (s.url.host() ?? "").lowercased()
            let short = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            return short.hasPrefix(text.lowercased())
        }
        return Array((unique.filter(startsWithText) + unique.filter { !startsWithText($0) }).prefix(limit))
    }

    // MARK: - Home devices

    private func loadHomeDevices() {
        if let saved = HomeDevices.load() { homeDevices = saved; return }
        // First run with this feature: pick up devices already in the history.
        var recent = FetchDescriptor<HistoryEntry>(sortBy: [SortDescriptor(\.visited, order: .reverse)])
        recent.fetchLimit = 1000
        var found: [HomeDevice] = []
        for entry in (try? context.fetch(recent)) ?? [] {
            guard let url = URL(string: entry.urlString), let device = HomeDevice(url: url, title: entry.title),
                  !found.contains(where: { $0.id == device.id }) else { continue }
            found.append(device)
            if found.count == HomeDevices.limit { break }
        }
        homeDevices = found
    }

    private func rememberDevice(_ url: URL, title: String) {
        guard var device = HomeDevice(url: url, title: title) else { return }
        // Keep the name it already has: it may have been renamed, and page titles change.
        if let known = homeDevices.first(where: { $0.id == device.id }) { device.name = known.name }
        guard homeDevices.first != device else { return }
        homeDevices = Array(([device] + homeDevices.filter { $0.id != device.id }).prefix(HomeDevices.limit))
    }

    /// Pages often give their name just after they finish loading, so fill it in if it was missing.
    func titleArrived(for tab: BrowserTab) {
        guard !tab.isPrivate, !tab.title.isEmpty, let url = tab.url else { return }
        var recent = FetchDescriptor<HistoryEntry>(sortBy: [SortDescriptor(\.visited, order: .reverse)])
        recent.fetchLimit = 1
        if let last = try? context.fetch(recent).first, last.title.isEmpty, last.urlString == url.absoluteString {
            last.title = tab.title
            try? context.save()
        }
        if let id = HomeDevice(url: url, title: "")?.id,
           let index = homeDevices.firstIndex(where: { $0.id == id && $0.name == $0.place }) {
            homeDevices[index].name = tab.title
        }
    }

    private func endPrivateSessionIfDone() {
        guard !tabs.contains(where: \.isPrivate) else { return }
        privateBlockerOff = []
        BrowserTab.endPrivateSession()
    }

    func renameDevice(_ device: HomeDevice, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = homeDevices.firstIndex(where: { $0.id == device.id }) else { return }
        homeDevices[index].name = name
    }

    func removeDevice(_ device: HomeDevice) {
        homeDevices.removeAll { $0.id == device.id }
    }

    // MARK: - Page zoom (one for each page layout)

    var zoomPercent: Int { AppSettings.zoomPercent(in: pageLayout) }

    func stepZoom(_ direction: Int) {
        let steps = AppSettings.zoomSteps
        let current = zoomPercent
        let index = steps.firstIndex(where: { $0 >= current }) ?? steps.count - 1
        let next = steps[max(0, min(steps.count - 1, index + direction))]
        setZoom(next)
    }

    /// Sets the zoom for one layout, or the current one.
    func setZoom(_ percent: Int, in layout: PageLayout? = nil) {
        AppSettings.setZoomPercent(percent, in: layout ?? pageLayout)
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
        guard !tab.isPrivate, let url = tab.url, url.scheme?.hasPrefix("http") == true else { return }
        rememberDevice(url, title: tab.title)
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
        homeDevices = []
    }

    /// Signs out of every website and removes everything they've stored.
    func clearWebsiteData() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                      modifiedSince: .distantPast)
        visibleTabs.filter { $0.url != nil }.forEach { $0.reload() }
    }

    // MARK: - Per-site content blocker

    func isBlockerEnabled(forHost host: String, isPrivate: Bool = false) -> Bool {
        if isPrivate, privateBlockerOff.contains(host) { return false }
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
        let enable = !isBlockerEnabled(forHost: host, isPrivate: tab.isPrivate)
        if !tab.isPrivate {
            setBlocker(enable, forHost: host)
        } else if enable {
            privateBlockerOff.remove(host)
        } else {
            privateBlockerOff.insert(host)   // saving it would leave a trace of the visit
        }
        tab.applyBlocker(for: host)
        tab.webView.reload()
    }

    // MARK: - Session restore

    func saveSession() {
        // Blank and private tabs aren't saved, so count positions among the ones that are.
        let saved = tabs.filter { $0.shownURL != nil && !$0.isPrivate }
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
