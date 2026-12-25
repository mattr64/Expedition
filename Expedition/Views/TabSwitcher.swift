import SwiftUI

struct TabSwitcher: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(.systemGroupedBackground).ignoresSafeArea()

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 14)], spacing: 14) {
                    ForEach(browser.tabs) { tab in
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
                        .stroke(isActive ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: isActive ? 3 : 1)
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.isPrivate ? "\(name), private" : name)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
        .accessibilityAction(named: "Close Tab", onClose)
    }
}
