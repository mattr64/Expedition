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
                let width = min(260, max(120, (geo.size.width - 4 * (count - 1)) / count))
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(tabs) { tab in
                                StripTab(tab: tab, active: tab.id == browser.activeTab?.id,
                                         beside: browser.isSplit && tab.id == browser.partnerID, width: width)
                                    .id(tab.id)
                            }
                        }
                        .frame(height: Self.height)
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
        .background((side?.color ?? .clear).opacity(over ? 0.28 : 0.07))
        .background(Color(.secondarySystemBackground))
        .animation(.easeOut(duration: 0.15), value: over)
        .contentShape(Rectangle())
        .onDrop(of: [.expeditionTab, .url],
                delegate: TabDrop(browser: browser, side: side ?? browser.activeSide, over: $over))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(side.map { "\($0.name) tabs" } ?? "Tabs row")
    }
}

private struct StripTab: View {
    @Environment(BrowserModel.self) private var browser
    let tab: BrowserTab
    let active: Bool
    let beside: Bool
    let width: CGFloat
    @State private var over = false

    private var name: String {
        if tab.isPrivate, browser.privateCovered { return "Private Tab" }
        if !tab.title.isEmpty { return tab.title }
        return tab.shownURL == nil ? (tab.isPrivate ? "New Private Tab" : "New Tab") : tab.displayHost
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let coloured = browser.showsSides
        HStack(spacing: 0) {
            // Not a Button: that would keep the hold that picks the tab up.
            HStack(spacing: 5) {
                if tab.isPrivate { Image(systemName: "eye.slash.fill").font(.caption2).foregroundStyle(.purple) }
                Text(name).lineLimit(1).font(.footnote.weight(active ? .semibold : .regular))
            }
            .foregroundStyle(active || beside ? .primary : .secondary)
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { browser.select(tab) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tab.isPrivate ? "\(name), private tab" : "\(name), tab")
            .accessibilityValue(coloured ? tab.side.name : "")
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { browser.select(tab) }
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
        .contentShape(.dragPreview, shape)
        .onDrag { browser.dragItem(for: tab) }
        .onDrop(of: [.expeditionTab, .url],
                delegate: TabDrop(browser: browser, side: tab.side, target: tab, width: width, over: $over))
        .contextMenu { TabMoves(tab: tab) }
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
