import SwiftUI

/// A row of tabs along the top, for wide screens and windows. Split view has one above each page.
/// With one page showing, a single row holds everything, left side's tabs first.
struct TabStrip: View {
    @Environment(BrowserModel.self) private var browser
    /// Nil when one row holds both sides.
    let side: Side?
    /// Room for an iPad window's buttons.
    let leading: CGFloat
    let height: CGFloat
    @State private var over = false
    static let height: CGFloat = 44

    private var tabs: [BrowserTab] { side.map(browser.tabs(on:)) ?? browser.orderedTabs }

    var body: some View {
        HStack(spacing: 2) {
            GeometryReader { geo in
                let count = CGFloat(max(1, tabs.count))
                let fair = (geo.size.width - 4 * (count - 1)) / count
                let width = min(260, max(120, fair))
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(tabs) { tab in
                                StripTab(tab: tab, active: tab.id == browser.activeTab?.id,
                                         beside: browser.isSplit && tab.id == browser.partnerID, width: width, scrolls: fair < 120)
                                    .id(tab.id)
                            }
                        }
                        .frame(height: Self.height)
                        .overlay(alignment: .leading) { insertionMark }
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: side.flatMap { browser.shown[$0] } ?? browser.activeID) { _, id in
                        withAnimation { scroller.scrollTo(id) }
                    }
                }
            }
            Button { browser.newTab(side: side, activate: true) } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: Self.height)
                    .contentShape(Rectangle())
                    .hoverEffect(.highlight)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(side.map { "New Tab, \($0.name)" } ?? "New Tab")
        }
        .frame(height: Self.height)
        .padding(.leading, leading + 8)
        .padding(.trailing, 4)
        .frame(height: height, alignment: .bottom)
        .background((side?.color ?? .clear).opacity(over || (side != nil && browser.tabTarget?.side == side) ? 0.28 : 0.07))
        .background(Color(.secondarySystemBackground))
        .animation(.easeOut(duration: 0.15), value: over)
        .contentShape(Rectangle())
        .onDrop(of: [.url], delegate: TabDrop(browser: browser, side: side ?? browser.activeSide, over: $over))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { browser.rowFrames[side?.rawValue ?? -1] = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(side.map { "\($0.name) tabs" } ?? "Tabs row")
    }

    /// A line where a dragged tab would go.
    @ViewBuilder
    private var insertionMark: some View {
        if let target = browser.tabTarget, target.inRow, side == nil || target.side == side,
           let first = tabs.first, let start = browser.tabFrames[first.id]?.minX {
            let last = tabs.last { $0.side == target.side } ?? first
            let x = target.before.flatMap { browser.tabFrames[$0]?.minX } ?? (browser.tabFrames[last.id]?.maxX ?? start) + 4
            Capsule().fill(target.side.color).frame(width: 3, height: 30).offset(x: x - start - 3.5)
        }
    }
}

private struct StripTab: View {
    @Environment(BrowserModel.self) private var browser
    let tab: BrowserTab
    let active: Bool
    let beside: Bool
    let width: CGFloat
    let scrolls: Bool
    @State private var over = false
    @State private var showsMenu = false

    private var name: String { tab.rowName(covered: browser.privateCovered) }
    private var isDragged: Bool { browser.tabDrag?.tab === tab }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let coloured = browser.showsSides
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                if tab.isPrivate { Image(systemName: "eye.slash.fill").font(.caption2).foregroundStyle(.purple) }
                Text(name).lineLimit(1).font(.footnote.weight(active ? .semibold : .regular))
            }
            .foregroundStyle(active || beside ? .primary : .secondary)
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(touch)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tab.isPrivate ? "\(name), private tab" : "\(name), tab")
            .accessibilityValue(coloured ? tab.side.name : "")
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { browser.select(tab) }
            .accessibilityActions { TabMoves(tab: tab) }
            Button { withAnimation(.snappy(duration: 0.2)) { browser.close(tab) } } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close \(name)")
        }
        .buttonStyle(.plain)
        .frame(width: width, height: 34)
        .background(coloured ? tab.side.color.opacity(active ? 0.16 : beside ? 0.1 : 0) : .clear, in: shape)
        .background(Color(.systemBackground).opacity(active ? 1 : beside ? 0.6 : 0), in: shape)
        // The flourish: a line of the side's colour, stronger on the tab you're looking at.
        .overlay(alignment: .bottom) {
            if coloured {
                Capsule()
                    .fill(tab.side.color.opacity(active ? 1 : beside ? 0.7 : 0.35))
                    .frame(height: active ? 3 : 2)
                    .padding(.horizontal, 12)
            }
        }
        .overlay { if over { shape.stroke(tab.side.color, lineWidth: 2) } }
        .shadow(color: .black.opacity(active ? 0.1 : 0), radius: 2, y: 1)
        .hoverEffect(.highlight)
        .opacity(isDragged && browser.tabDrag?.moving == true ? 0.35 : 1)
        .scaleEffect(isDragged && browser.tabDrag?.moving == false ? 1.06 : 1)
        .animation(.snappy(duration: 0.18), value: isDragged)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { browser.tabFrames[tab.id] = $0 }
        .onDrop(of: [.url], delegate: TabDrop(browser: browser, side: tab.side, target: tab, width: width, over: $over))
        .confirmationDialog(name, isPresented: $showsMenu) { TabMoves(tab: tab) }
    }
}

private extension StripTab {
    var touch: TabTouch {
        TabTouch(scrolls: scrolls) {
            browser.select(tab)
        } onMenu: {
            showsMenu = true
        } onLift: { point in
            guard let frame = browser.tabFrames[tab.id] else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            browser.tabDrag = TabDrag(tab: tab, size: frame.size,
                                      grip: CGSize(width: frame.minX - point.x, height: frame.minY - point.y), location: point)
        } onMove: { point in
            let before = browser.tabTarget?.side
            browser.tabDrag?.location = point
            if browser.tabDrag?.moving == false { withAnimation(.snappy(duration: 0.2)) { browser.tabDrag?.moving = true } }
            if let before, let now = browser.tabTarget?.side, now != before { UISelectionFeedbackGenerator().selectionChanged() }
        } onEnd: { dropped in
            withAnimation(.snappy(duration: 0.25)) { dropped ? browser.dropTab() : (browser.tabDrag = nil) }
        }
    }
}

extension BrowserTab {
    func rowName(covered: Bool) -> String {
        if isPrivate, covered { return "Private Tab" }
        if !title.isEmpty { return title }
        return shownURL == nil ? (isPrivate ? "New Private Tab" : "New Tab") : displayHost
    }
}

/// The menu for holding down a tab, in the row and in the grid.
struct TabMoves: View {
    @Environment(BrowserModel.self) private var browser
    let tab: BrowserTab

    var body: some View {
        if browser.screenMode == .unfolded {
            Button {
                browser.move(tab, to: tab.side.other)
                if !browser.splitViewEnabled { browser.splitViewEnabled = true }
            } label: {
                Label("Move to \(tab.side.other.name) Side", systemImage: tab.side == .left ? "arrow.right" : "arrow.left")
            }
        }
        Button(role: .destructive) { browser.close(tab) } label: { Label("Close Tab", systemImage: "xmark") }
        if browser.tabs.count > 1 {
            Button(role: .destructive) { browser.closeOthers(than: tab) } label: {
                Label(browser.isSplit ? "Close Others on This Side" : "Close Other Tabs", systemImage: "xmark.square")
            }
        }
    }
}
