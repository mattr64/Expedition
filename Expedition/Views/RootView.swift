import SwiftUI

struct RootView: View {
    @Environment(BrowserModel.self) private var browser
    @AppStorage(SettingsKey.statusBarMode) private var statusBarMode = StatusBarMode.inAddressBar.rawValue
    @AppStorage(SettingsKey.launchAnimation) private var launchAnimation = true
    @State private var showJimothy = true

    var body: some View {
        @Bindable var browser = browser
        GeometryReader { geo in
            let split = splitLayout(in: geo)
            let segment = browser.isSplit
                ? (browser.activeOnLeft ? (minX: CGFloat(0), width: split.leftWidth) : (minX: split.leftWidth + split.gap, width: geo.size.width - split.leftWidth - split.gap))
                : pillSegment(in: geo)
            ZStack(alignment: .bottom) {
                Group {
                    if browser.isSplit {
                        let (left, right) = browser.splitTabs
                        HStack(spacing: 0) {
                            PaneView(tab: left, dimmed: !browser.activeOnLeft)
                                .frame(width: split.leftWidth)
                            Color.black.frame(width: split.gap)
                            PaneView(tab: right, dimmed: browser.activeOnLeft)
                        }
                    } else {
                        PaneView(tab: browser.activeTab, dimmed: false)
                    }
                }
                .ignoresSafeArea(.container)

                VStack(spacing: 8) {
                    ForEach(Downloads.shared.items) { DownloadStrip(item: $0) }
                    BottomPill()
                }
                    .frame(maxWidth: min(segment.width - 24, 560))
                    .frame(width: segment.width)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(x: segment.minX)
                    .padding(.bottom, geo.safeAreaInsets.bottom > 0 ? 0 : 10)
                    .offset(y: browser.chromeVisible ? 0 : 160)
                    .opacity(browser.chromeVisible ? 1 : 0)
            }
        }
        .background {
            // Unfolded = the large inner screen. Measure the whole screen (ignoring the
            // keyboard) and use its shorter side, so rotating the folded phone to
            // landscape or typing doesn't count as unfolding/folding.
            GeometryReader { full in
                Color.clear
                    .onAppear { browser.updateScreenMode(for: full.size) }
                    .onChange(of: full.size) { _, s in browser.updateScreenMode(for: s) }
            }
            .ignoresSafeArea()
        }
        .overlay {
            if launchAnimation && showJimothy {
                JimothyRoll { showJimothy = false }
            }
        }
        .duoNoVerticalBar()
        // Clock & status icons fade out with the pill while reading (optional in Settings).
        .statusBarHidden(statusBarHidden)
        .onAppear { browser.revealStatusBar(for: 3) }
        .animation(.easeInOut(duration: 0.25), value: browser.chromeVisible)
        .persistentSystemOverlays(.automatic)
        .fullScreenCover(isPresented: $browser.showingTabs) {
            TabSwitcher().duoNoVerticalBar()
        }
        .sheet(item: $browser.sheet) { sheet in
            Group {
                switch sheet {
                case .bookmarks: BookmarksView()
                case .history: HistoryView()
                case .settings: SettingsView()
                }
            }
            .environment(browser)
            .duoNoVerticalBar()
        }
    }

    /// The top-corner clock and icons cover page content, so by default they show for a
    /// few seconds at launch and then live in the address bar instead.
    private var statusBarHidden: Bool {
        switch StatusBarMode(rawValue: statusBarMode) ?? .inAddressBar {
        case .inAddressBar: return !browser.statusBarRevealed
        case .whileScrolling: return !browser.chromeVisible
        case .shown: return false
        }
    }

    /// Where to split the screen in split view: at the fold if iOS reports one
    /// (even while the phone lies flat), otherwise down the middle.
    private func splitLayout(in geo: GeometryProxy) -> (leftWidth: CGFloat, gap: CGFloat) {
        let width = geo.size.width
        if #available(iOS 27.1, *),
           let hinge = geo.reservedRegions(kind: .division, options: .includeInactive)
            .first(where: { $0.frame.height > $0.frame.width }) {
            // Use the crease itself (not its touch margins) as a thin gap.
            let crease = hinge.frame.inset(by: UIEdgeInsets(top: 0, left: hinge.margins.leading, bottom: 0, right: hinge.margins.trailing))
            let gap = max(1, min(crease.width, 24))
            return (max(120, crease.midX - gap / 2), gap)
        }
        return (width / 2 - 0.5, 1)
    }

    /// Where the pill may sit horizontally. If the fold (a "division" reserved region)
    /// runs vertically through the middle of the screen, keep the pill off the crease
    /// by centring it in the right-hand pane.
    private func pillSegment(in geo: GeometryProxy) -> (minX: CGFloat, width: CGFloat) {
        let width = geo.size.width
        guard #available(iOS 27.1, *) else { return (0, width) }
        let regions = geo.reservedRegions(kind: .division)
        guard let hinge = regions.first(where: { $0.frame.height > $0.frame.width }),
              hinge.frame.minX < width / 2 + 120, hinge.frame.maxX > width / 2 - 120 else {
            return (0, width)
        }
        let minX = max(0, hinge.frame.maxX)
        return (minX, max(200, width - minX))
    }
}

/// One browser pane: the tab's page, or the start page for a blank tab.
struct PaneView: View {
    @Environment(BrowserModel.self) private var browser
    let tab: BrowserTab?
    let dimmed: Bool

    var body: some View {
        ZStack {
            WebViewContainer(tab: tab)
            if let tab, tab.url != nil {
                PullToRefreshIndicator(tab: tab)
            }
            if let tab, tab.url == nil, tab.pendingURL == nil {
                StartPage(tab: tab)
                    .ignoresSafeArea(.keyboard)
                    .simultaneousGesture(TapGesture().onEnded { browser.focus(tab) })
            }
            if let tab, let error = tab.loadError {
                LoadErrorView(tab: tab, error: error)
                    .simultaneousGesture(TapGesture().onEnded { browser.focus(tab) })
            }
            if dimmed {
                // The inactive pane is slightly dimmed; tap it to make it active.
                Color.black.opacity(0.12).allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: dimmed)
        .onChange(of: tab?.id, initial: true) { tab?.wake() }
    }
}

struct StartPage: View {
    @Environment(BrowserModel.self) private var browser
    let tab: BrowserTab
    @Query(sort: \Bookmark.created, order: .reverse) private var bookmarks: [Bookmark]

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 24) {
                Image("Jimothy")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .accessibilityLabel("Expedition")
                if !bookmarks.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 16)], spacing: 16) {
                        ForEach(bookmarks.prefix(12)) { b in
                            Button {
                                browser.focus(tab)
                                if let url = b.urlString.asNavigableURL() { tab.load(url) }
                            } label: {
                                VStack(spacing: 6) {
                                    Text(String((URL(string: b.urlString)?.host() ?? b.title).replacingOccurrences(of: "www.", with: "").prefix(1)).uppercased())
                                        .font(.title2.weight(.semibold))
                                        .frame(width: 56, height: 56)
                                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                                    Text(b.title).font(.caption).lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: 480)
                    .padding(.horizontal, 24)
                }
            }
        }
    }
}

import SwiftData
