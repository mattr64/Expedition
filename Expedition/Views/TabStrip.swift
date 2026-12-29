import SwiftUI

/// A row of tabs along the top, for wide screens and windows. In split view it holds both sides'
/// tabs: the active one stands out most, and the one on the other side is lighter.
struct TabStrip: View {
    @Environment(BrowserModel.self) private var browser
    static let height: CGFloat = 44

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { geo in
                let count = CGFloat(max(1, browser.tabs.count))
                let width = min(260, max(130, (geo.size.width - 4 * (count - 1)) / count))
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(browser.tabs) { tab in
                                StripTab(tab: tab, active: tab.id == browser.activeTab?.id,
                                         beside: browser.isSplit && tab.id == browser.partnerID)
                                    .frame(width: width)
                                    .id(tab.id)
                            }
                        }
                        .frame(height: Self.height)
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: browser.activeID) { _, id in withAnimation { scroller.scrollTo(id) } }
                }
            }
            Button { browser.newTab(activate: true) } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: Self.height)
                    .contentShape(Rectangle())
                    .hoverEffect(.highlight)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New Tab")
        }
        .frame(height: Self.height)
        // Links dropped here open in the background.
        .dropDestination(for: URL.self) { urls, _ in
            let from = browser.draggedLink?.tab
            browser.draggedLink = nil
            let links = urls.filter { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
            links.forEach { browser.newTab(url: $0, isPrivate: from?.isPrivate ?? false, activate: false).opener = from }
            return !links.isEmpty
        }
    }
}

private struct StripTab: View {
    @Environment(BrowserModel.self) private var browser
    let tab: BrowserTab
    let active: Bool
    let beside: Bool

    private var name: String {
        if tab.isPrivate, browser.privateCovered { return "Private Tab" }
        if !tab.title.isEmpty { return tab.title }
        return tab.shownURL == nil ? (tab.isPrivate ? "New Private Tab" : "New Tab") : tab.displayHost
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { browser.select(tab) } label: {
                HStack(spacing: 5) {
                    if tab.isPrivate { Image(systemName: "eye.slash.fill").font(.caption2).foregroundStyle(.purple) }
                    Text(name).lineLimit(1).font(.footnote.weight(active ? .semibold : .regular))
                }
                .foregroundStyle(active || beside ? .primary : .secondary)
                .padding(.leading, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(tab.isPrivate ? "\(name), private tab" : "\(name), tab")
            .accessibilityAddTraits(active ? .isSelected : [])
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
        .frame(height: 34)
        .background(Color(.systemBackground).opacity(active ? 1 : beside ? 0.55 : 0), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .shadow(color: .black.opacity(active ? 0.1 : 0), radius: 2, y: 1)
        .hoverEffect(.highlight)
        .contextMenu {
            if !active, !beside {
                Button { browser.showOnOtherSide(tab) } label: { Label("Show on Other Side", systemImage: "rectangle.split.2x1") }
            }
            Button(role: .destructive) { browser.close(tab) } label: { Label("Close Tab", systemImage: "xmark") }
            if browser.tabs.count > 1 {
                Button(role: .destructive) { browser.closeOthers(than: tab) } label: { Label("Close Other Tabs", systemImage: "xmark.square") }
            }
        }
    }
}
