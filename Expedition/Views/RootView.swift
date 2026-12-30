import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(BrowserModel.self) private var browser
    @AppStorage(SettingsKey.statusBarMode) private var statusBarMode = StatusBarMode.inAddressBar.rawValue
    @AppStorage(SettingsKey.launchAnimation) private var launchAnimation = true
    @AppStorage(SettingsKey.tabStrip) private var tabStrip = AppSettings.tabStripDefault
    @State private var showJimothy = true

    private var showsTabStrip: Bool { tabStrip && browser.fitsTabStrip }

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
                            PaneView(tab: left)
                                .frame(width: split.leftWidth)
                            if Device.isPad {
                                SplitDivider(totalWidth: geo.size.width).zIndex(1)
                            } else {
                                Color.black.frame(width: split.gap)
                            }
                            PaneView(tab: right)
                        }
                    } else {
                        PaneView(tab: browser.activeTab)
                    }
                }
                .overlay { dropZone(split: split, width: geo.size.width) }
                // Start below the row of tabs, or an iPad window's close and resize buttons.
                .padding(.top, topInset(in: geo))
                .overlay(alignment: .top) {
                    if showsTabStrip {
                        tabStrips(split: split, leading: windowButtons(in: geo).width, height: topInset(in: geo))
                    }
                }
                .ignoresSafeArea(.container)

                VStack(spacing: 8) {
                    ForEach(Downloads.shared.items) { DownloadStrip(item: $0) }
                    BottomPill(stacked: browser.isSplit && segment.width < 400)
                }
                    .frame(maxWidth: min(segment.width - 24, 560))
                    .frame(width: segment.width)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(x: segment.minX)
                    .padding(.bottom, (geo.safeAreaInsets.bottom > 0 || browser.dockedKeyboard > 0 ? 0 : 10) + keyboardLift(segment: segment, in: geo))
                    .offset(y: browser.chromeVisible ? 0 : 160)
                    .opacity(browser.chromeVisible ? 1 : 0)
            }
        }
        .padding(.bottom, browser.dockedKeyboard)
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
        .overlay { DraggedTabGhost() }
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
        .fullScreenCover(item: $browser.markup) { MarkupView(page: $0).duoNoVerticalBar() }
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
        if Device.isPad, showsTabStrip { return false }   // the tabs sit under it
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
        if Device.isPad {
            let gap = SplitDivider.width
            return ((width - gap) * BrowserModel.clampedSplit(browser.splitFraction, width: width), gap)
        }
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

    /// Lifts the address bar over a floating keyboard, but only while typing in it and only if it's covered.
    private func keyboardLift(segment: (minX: CGFloat, width: CGFloat), in geo: GeometryProxy) -> CGFloat {
        guard browser.editingAddress, let keyboard = browser.floatingKeyboard else { return 0 }
        let area = geo.frame(in: .global), height: CGFloat = 64
        let bar = CGRect(x: area.minX + segment.minX, y: area.maxY - height, width: segment.width, height: height)
        guard bar.intersects(keyboard) else { return 0 }
        return min(max(0, area.maxY - keyboard.minY + 4), max(0, area.height - height - 120))
    }

    /// Where a dragged link can go: over the page it didn't come from, or the right-hand side of a single page.
    @ViewBuilder
    private func dropZone(split: (leftWidth: CGFloat, gap: CGFloat), width: CGFloat) -> some View {
        if let drag = browser.tabDrag, drag.moving, browser.isSplit || drag.location.y > (browser.rowFrames[-1]?.maxY ?? 0) + 14 {
            let target = browser.tabTarget
            let onLeft = browser.isSplit && drag.tab.side == .right
            let zone = !browser.isSplit ? width * 0.36 : onLeft ? split.leftWidth : width - split.leftWidth - split.gap
            let side: Side = onLeft ? .left : .right
            DropZoneLook(text: browser.isSplit ? "Move to \(side.name) Side" : "Open in Split View",
                         color: side.color, over: target?.side == side && (browser.isSplit || target?.splits == true))
                .frame(width: zone)
                .frame(maxWidth: .infinity, alignment: onLeft ? .leading : .trailing)
                .allowsHitTesting(false)
                .transition(.opacity)
        } else if let link = browser.draggedLink, browser.screenMode == .unfolded {
            let onLeft = browser.isSplit && browser.splitTabs.0 !== link.tab
            let zone = !browser.isSplit ? width * 0.36 : onLeft ? split.leftWidth : width - split.leftWidth - split.gap
            LinkDropZone(link: link)
                .frame(width: zone)
                .frame(maxWidth: .infinity, alignment: onLeft ? .leading : .trailing)
                .transition(.opacity)
        }
    }

    /// Split view has a row of tabs above each page.
    @ViewBuilder
    private func tabStrips(split: (leftWidth: CGFloat, gap: CGFloat), leading: CGFloat, height: CGFloat) -> some View {
        if browser.isSplit {
            HStack(spacing: 0) {
                TabStrip(side: .left, leading: leading, height: height).frame(width: split.leftWidth)
                Color.black.frame(width: split.gap, height: height)
                TabStrip(side: .right, leading: 0, height: height)
            }
        } else {
            TabStrip(side: nil, leading: leading, height: height)
        }
    }

    /// Room left above the page.
    private func topInset(in geo: GeometryProxy) -> CGFloat {
        let buttons = windowButtons(in: geo).height
        guard showsTabStrip else { return buttons }
        // iPadOS keeps the very top edge for moving windows, even in full screen, and would take a tab's
        // drag for that. So the tabs sit just below it: under the window's buttons, or under the clock.
        return TabStrip.height + (buttons > 0 ? 26 : geo.safeAreaInsets.top)
    }

    /// Size of the corner holding an iPad window's buttons, or zero when there aren't any.
    private func windowButtons(in geo: GeometryProxy) -> CGSize {
        guard Device.isPad else { return .zero }
        let corner = geo.containerCornerInsets.topLeading
        // Wider than the plain rounded corner on the other side means there are buttons in it.
        guard corner.width > geo.containerCornerInsets.topTrailing.width, corner.width > 40 else { return .zero }
        return CGSize(width: corner.width, height: max(0, corner.height - geo.safeAreaInsets.top))   // the same whether or not the clock is showing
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
/// In split view both look the same; the address bar sits under the active one.
struct PaneView: View {
    @Environment(BrowserModel.self) private var browser
    let tab: BrowserTab?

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
                    .clipped()   // Jimothy sometimes leaves by the side
            }
            if let tab, let error = tab.loadError {
                LoadErrorView(tab: tab, error: error)
                    .simultaneousGesture(TapGesture().onEnded { browser.focus(tab) })
            }
            if let tab, tab.isPrivate, browser.privateCovered { PrivateCover() }
        }
        .onChange(of: tab?.id, initial: true) { tab?.wake() }
    }
}
