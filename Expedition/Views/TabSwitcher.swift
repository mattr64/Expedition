import SwiftUI

struct TabSwitcher: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(.systemGroupedBackground).ignoresSafeArea()

            if browser.showsSides {
                // The same halves as split view, even while one page is showing.
                HStack(spacing: 0) {
                    ForEach(Side.allCases, id: \.self) { side in
                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                Capsule().fill(side.color).frame(width: 18, height: 4)
                                Text(side.name).font(.headline)
                                Spacer()
                                Button { browser.newTab(side: side, activate: true); dismiss() } label: {
                                    Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("New Tab, \(side.name)")
                            }
                            .padding(.leading, 18)
                            .padding(.trailing, 6)
                            .padding(.top, 12)
                            grid(browser.tabs(on: side))
                        }
                        .modifier(SideDrop(side: side))
                    }
                }
            } else {
                grid(browser.tabs)
            }

            HStack(spacing: 4) {
                Menu {
                    Button(role: .destructive) { browser.closeAll(); dismiss() } label: {
                        Label("Close All Tabs", systemImage: "xmark")
                    }
                } label: {
                    Text("\(browser.tabs.count) Tabs").font(.callout.weight(.medium))
                        .padding(.horizontal, 14).frame(height: 44)
                }
                Spacer()
                Button {
                    browser.newTab(activate: true)
                    dismiss()
                } label: {
                    Image(systemName: "plus").font(.title3.weight(.semibold)).frame(width: 52, height: 44)
                }
                .accessibilityLabel("New Tab")
                .contextMenu {
                    Button { browser.newTab(isPrivate: true, activate: true); dismiss() } label: {
                        Label("New Private Tab", systemImage: "eye.slash")
                    }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 14).frame(height: 44)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 6)
            .frame(maxWidth: 420)
            .frame(height: 52)
            .glassEffect(.regular.interactive(), in: Capsule())
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
    }

    private func grid(_ tabs: [BrowserTab]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 14)], spacing: 14) {
                ForEach(tabs) { tab in
                    TabCard(tab: tab, isActive: tab.id == browser.activeTab?.id) {
                        browser.select(tab)
                        dismiss()
                    } onClose: {
                        withAnimation { browser.close(tab) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 100)
        }
    }
}

/// Half of the tab grid. Tabs dropped here join this side.
private struct SideDrop: ViewModifier {
    @Environment(BrowserModel.self) private var browser
    let side: Side
    @State private var over = false

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(side.color.opacity(over ? 0.2 : 0.06).ignoresSafeArea())
            .animation(.easeOut(duration: 0.15), value: over)
            .onDrop(of: [.expeditionTab, .url], delegate: TabDrop(browser: browser, side: side, over: $over))
    }
}

private struct TabCard: View {
    @Environment(BrowserModel.self) private var browser
    let tab: BrowserTab
    let isActive: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    private var name: String {
        if !tab.title.isEmpty { return tab.title }
        return tab.shownURL == nil ? (tab.isPrivate ? "New Private Tab" : "New Tab") : tab.displayHost
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if tab.isPrivate, browser.privateCovered {
                        PrivateCover()
                    } else if let img = tab.snapshot {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        ZStack {
                            Color(.secondarySystemGroupedBackground)
                            Text(String(tab.displayHost.prefix(1)).uppercased())
                                .font(.largeTitle.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(height: 200, alignment: .top)
                .frame(maxWidth: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(isActive ? (browser.showsSides ? tab.side.color : Color.accentColor) : Color.primary.opacity(0.1), lineWidth: isActive ? 3 : 1)
                )

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 26, height: 26)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(8)
            }
            HStack(spacing: 4) {
                if tab.isPrivate { Image(systemName: "eye.slash.fill").foregroundStyle(.purple) }
                Text(tab.isPrivate && browser.privateCovered ? "Private Tab" : name)
            }
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onDrag { browser.dragItem(for: tab) }
        .contextMenu { TabMoves(tab: tab) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.isPrivate ? "\(name), private" : name)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
        .accessibilityAction(named: "Close Tab", onClose)
    }
}
