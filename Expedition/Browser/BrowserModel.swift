import Foundation
import SwiftUI
import SwiftData
import WebKit
import Observation

@MainActor
@Observable
final class BrowserModel {
    var tabs: [BrowserTab] = []

    // MARK: Sides
    // Every tab belongs to the left or right half, whether or not both are showing, so split view
    // comes back the way it was left.

    /// The tab each side is showing, or will show when it's next on screen.
    var shown: [Side: UUID] = [:]
    /// The side the address bar works on.
    var activeSide: Side = .left
    /// False until split view has been used, so its first use can put an open tab on the empty side.
    @ObservationIgnored private var sidesKnown = false

    var activeID: UUID? {
        get { shown[activeSide] }
        set {
            guard let tab = tabs.first(where: { $0.id == newValue }) else { return }
            activeSide = tab.side
            shown[tab.side] = tab.id
        }
    }

    func tabs(on side: Side) -> [BrowserTab] { tabs.filter { $0.side == side } }

    /// Left tabs, then right ones.
    var orderedTabs: [BrowserTab] { tabs(on: .left) + tabs(on: .right) }

    /// Whether left and right mean anything at the moment. Not on a folded phone or in a small window.
    var showsSides: Bool { screenMode == .unfolded && (isSplit || !tabs(on: .right).isEmpty && !tabs(on: .left).isEmpty) }

    /// The tab to show on a side when this one leaves it: the next along, or else the one before.
    private func neighbour(of tab: BrowserTab) -> BrowserTab? {
        let row = tabs(on: tab.side)
        guard let index = row.firstIndex(where: { $0 === tab }) else { return nil }
        return index + 1 < row.count ? row[index + 1] : index > 0 ? row[index - 1] : nil
    }

    /// Moves a tab along its row, or over to the other side, where it's shown.
    func move(_ tab: BrowserTab, to side: Side, before target: BrowserTab? = nil) {
        guard tab !== target else { return }
        let from = tab.side, wasActive = tab === activeTab
        if from != side {
            if shown[from] == tab.id { shown[from] = neighbour(of: tab)?.id }
            tab.side = side
        }
        tabs.removeAll { $0 === tab }
        let index = target.flatMap { t in tabs.firstIndex { $0 === t } }
            ?? tabs.lastIndex { $0.side == side }.map { $0 + 1 } ?? tabs.count
        tabs.insert(tab, at: index)
        if from != side { shown[side] = tab.id }
        if from != side, isSplit || wasActive { activeSide = side }
        ensurePartner()
        saveSession()
    }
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
            ensurePartner()
            tabs.forEach { $0.applyZoom() }
            activeTab?.reloadIfDesktopModeChanged()
            partnerTab?.reloadIfDesktopModeChanged()
        }
    }
    /// The tab in the pane that isn't active.
    var partnerID: UUID? { shown[activeSide.other] }
    var activeOnLeft: Bool { activeSide == .left }

    /// How much of the screen the left page gets. iPad only: the Duo splits at its fold.
    var splitFraction: CGFloat = UserDefaults.standard.object(forKey: SettingsKey.splitFraction) as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(Double(splitFraction), forKey: SettingsKey.splitFraction) }
    }

    /// Keeps both pages wide enough to use.
    static func clampedSplit(_ fraction: CGFloat, width: CGFloat) -> CGFloat {
        let least = min(0.5, 330 / max(1, width))
        return min(1 - least, max(least, fraction))
    }

    /// Wide enough for a row of tabs: any iPad held either way, or an open Duo on its side.
    var fitsTabStrip: Bool { screenMode == .unfolded && screenSize.width >= 740 }

    /// A link being dragged out of a page, and the tab it came from.
    struct DraggedLink { let url: URL; let tab: BrowserTab }
    var draggedLink: DraggedLink?
    /// The tab being dragged. Only believed if the thing dropped says it's a tab.
    @ObservationIgnored weak var draggedTab: BrowserTab?
    /// A tab being dragged in the row of tabs, and where everything in the row is (in the window).
    var tabDrag: TabDrag?
    @ObservationIgnored var tabFrames: [UUID: CGRect] = [:]
    /// Keyed by side, or -1 for the single row.
    @ObservationIgnored var rowFrames: [Int: CGRect] = [:]

    /// How far a docked keyboard reaches above the bottom safe area.
    var dockedKeyboard: CGFloat = 0
    /// Where a floating keyboard is. Pages carry on underneath it.
    var floatingKeyboard: CGRect?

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
        tabs.first { $0.id == partnerID && $0.side != activeSide }
    }

    /// (left, right) tabs while split.
    var splitTabs: (BrowserTab?, BrowserTab?) {
        activeOnLeft ? (activeTab, partnerTab) : (partnerTab, activeTab)
    }

    /// Makes sure both sides have something to show. An empty side gets a blank tab. The very first
    /// time, it gets the most recent other tab instead.
    func ensurePartner() {
        guard isSplit else { return }
        for side in Side.allCases where !tabs.contains(where: { $0.id == shown[side] && $0.side == side }) {
            if let tab = tabs(on: side).last {
                shown[side] = tab.id
            } else if !sidesKnown, let tab = tabs.last(where: { $0.id != shown[side.other] }) {
                tab.side = side
                shown[side] = tab.id
            } else {
                let tab = BrowserTab(browser: self, configuration: nil)
                tab.side = side
                tabs.append(tab)
                shown[side] = tab.id
            }
        }
        sidesKnown = true
    }

    /// Makes a pane's tab the active one (where the pill's controls act).
    func focus(_ tab: BrowserTab) {
        guard isSplit, tab.id == partnerID else { return }
        activeSide = tab.side
        chromeVisible = true
    }

    /// Folded portrait, folded landscape or unfolded. Each has its own desktop-site default.
    var screenMode: ScreenMode = .foldedPortrait {
        didSet {
            guard oldValue != screenMode else { return }
            ensurePartner()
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
                side: Side? = nil, activate: Bool) -> BrowserTab {
        draggedLink = nil
        let tab = BrowserTab(browser: self, configuration: configuration, isPrivate: isPrivate)
        tab.side = side ?? activeSide
        tabs.append(tab)
        if activate { activeID = tab.id }
        if let url { tab.load(url) }
        if url == nil && configuration == nil { focusAddressBar = true }
        chromeVisible = true
        return tab
    }

    func select(_ tab: BrowserTab) {
        activeID = tab.id   // appears on its own side
        chromeVisible = true
        tab.reloadIfDesktopModeChanged()
    }

    func close(_ tab: BrowserTab) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        let side = tab.side, wasActive = tab === activeTab, wasBlank = tab.shownURL == nil
        let opener = tabs.first { $0 === tab.opener }
        let next = opener?.side == side ? opener : neighbour(of: tab)
        tab.webView.stopLoading()
        tabs.removeAll { $0 === tab }
        endPrivateSessionIfDone()
        if shown[side] == tab.id { shown[side] = next?.id }
        if tabs.isEmpty {
            newTab(side: side, activate: true)
        } else if isSplit {
            // Closing a side's last blank tab means that side isn't wanted any more.
            if wasBlank, tabs(on: side).isEmpty {
                activeSide = side.other
                splitViewEnabled = false
            }
        } else if wasActive {
            if let opener { activeID = opener.id }
            else if shown[side] == nil {
                activeSide = side.other
                if activeTab?.side != activeSide || shown[activeSide] == nil { shown[activeSide] = tabs(on: activeSide).last?.id }
            }
        }
        ensurePartner()
        saveSession()
    }

    func closeAll() {
        tabs.forEach { $0.webView.stopLoading() }
        tabs.removeAll()
        endPrivateSessionIfDone()
        shown = [:]
        activeSide = .left
        newTab(activate: true)
        ensurePartner()
        saveSession()
    }

    /// The tabs keyboard shortcuts count through: just the active side's in split view.
    var tabsInReach: [BrowserTab] { isSplit ? tabs(on: activeSide) : orderedTabs }

    /// Moves to the next (or previous) tab, going round at the ends.
    func cycleTab(_ step: Int) {
        let row = tabsInReach
        guard row.count > 1, let index = row.firstIndex(where: { $0 === activeTab }) else { return }
        select(row[(index + step + row.count) % row.count])
    }

    func openTabSwitcher() async {
        for tab in visibleTabs { await tab.takeSnapshot() }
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
        newTab(url: url, isPrivate: isPrivate, side: tab.side, activate: true).opener = tab
    }

    /// Opens a link beside the page it came from, turning on split view if needed.
    func openOnOtherSide(_ url: URL, from tab: BrowserTab) {
        focus(tab)
        let side = tab.side.other
        // If that side is blank, use its blank tab.
        if let there = tabs.first(where: { $0.id == shown[side] }), there.shownURL == nil, there.isPrivate == tab.isPrivate {
            there.load(url)
        } else {
            let other = newTab(url: url, isPrivate: tab.isPrivate, side: side, activate: false)
            other.opener = tab
            shown[side] = other.id
        }
        if !splitViewEnabled { splitViewEnabled = true }
    }

    /// Closes the rest of a tab's row: its own side's in split view, otherwise all of them.
    func closeOthers(than tab: BrowserTab) {
        let going = tabs.filter { $0 !== tab && (!isSplit || $0.side == tab.side) }
        going.forEach { $0.webView.stopLoading() }
        tabs.removeAll { t in going.contains { $0 === t } }
        activeID = tab.id
        endPrivateSessionIfDone()
        ensurePartner()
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
        var session: [String: Any] = ["urls": saved.compactMap { $0.shownURL?.absoluteString },
                                      "titles": saved.map(\.title),
                                      "active": active]
        if sidesKnown {
            session["sides"] = saved.map(\.side.rawValue)
            session["other"] = saved.firstIndex { $0.id == partnerID }
        }
        UserDefaults.standard.set(session, forKey: SettingsKey.session)
    }

    private func restoreSession() {
        guard let saved = UserDefaults.standard.dictionary(forKey: SettingsKey.session),
              let urls = saved["urls"] as? [String], !urls.isEmpty else { return }
        let titles = saved["titles"] as? [String] ?? []
        let sides = saved["sides"] as? [Int]
        sidesKnown = sides != nil
        for (index, s) in urls.enumerated() {
            guard let url = URL(string: s) else { continue }
            // Only the tab on screen loads now. The rest load when they're opened.
            let tab = BrowserTab(browser: self)
            tab.pendingURL = url
            if titles.indices.contains(index) { tab.title = titles[index] }
            if let sides, sides.indices.contains(index) { tab.side = Side(rawValue: sides[index]) ?? .left }
            tabs.append(tab)
        }
        guard !tabs.isEmpty else { return }
        let active = saved["active"] as? Int ?? 0
        // The other side's tab first, then the active one, which sets the active side.
        if let other = saved["other"] as? Int, tabs.indices.contains(other) { activeID = tabs[other].id }
        activeID = tabs[min(max(active, 0), tabs.count - 1)].id
        focusAddressBar = false
    }
}
