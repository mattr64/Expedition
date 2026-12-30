import SwiftUI
import SwiftData

/// What a blank tab shows: Jimothy, home devices and bookmarks.
struct StartPage: View {
    @Environment(BrowserModel.self) private var browser
    let tab: BrowserTab
    @Query(sort: \Bookmark.created, order: .reverse) private var bookmarks: [Bookmark]
    @State private var renaming: HomeDevice?
    @State private var newName = ""
    /// The pointer, Pencil or finger, for Jimothy to watch.
    @State private var pointer: CGPoint?

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 24) {
                    LivelyJimothy(size: Device.isPad ? 170 : 120, target: pointer,
                                  watchingTyping: browser.editingAddress && tab.id == browser.activeTab?.id,
                                  escapeDistance: geo.size.width / 2 + 170)
                    if tab.isPrivate {
                        VStack(spacing: 6) {
                            Label("Private Tab", systemImage: "eye.slash.fill")
                                .font(.headline)
                                .foregroundStyle(.purple)
                            Text("Pages you open here aren\u{2019}t added to your history. Cookies are forgotten when you close your private tabs. Websites and your network can still see your visit.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: 340)
                    }
                    if !browser.homeDevices.isEmpty {
                        section("On Your Network") {
                            ForEach(browser.homeDevices) { device in
                                tile(letter: device.name, name: device.name) { open(device.address) }
                                    .contextMenu {
                                        Button { newName = device.name; renaming = device } label: { Label("Rename", systemImage: "pencil") }
                                        Button(role: .destructive) { browser.removeDevice(device) } label: { Label("Remove", systemImage: "trash") }
                                    }
                            }
                        }
                    }
                    if !bookmarks.isEmpty {
                        section("Bookmarks") {
                            ForEach(bookmarks.prefix(12)) { b in
                                let name = label(for: b)
                                tile(letter: name, name: name) { open(b.urlString) }
                            }
                        }
                    }
                }
                .padding(.top, max(60, browser.screenSize.height * (Device.isPad ? 0.1 : 0.16)))
                .padding(.bottom, browser.isSplit ? 140 : 100)   // clear of the address bar, which can be two lines in split view
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)   // the keyboard and address bar would cover the middle
            }
            .scrollBounceBehavior(.basedOnSize)
            .coordinateSpace(.named(LivelyJimothy.space))
            .onContinuousHover(coordinateSpace: .named(LivelyJimothy.space)) { phase in
                if case .active(let point) = phase { pointer = point } else { pointer = nil }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(LivelyJimothy.space))
                .onChanged { pointer = $0.location }
                .onEnded { _ in pointer = nil })
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { device in
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { browser.renameDevice(device, to: newName) }
        }
    }

    /// The bookmark's title, or its site when it has none.
    private func label(for bookmark: Bookmark) -> String {
        let title = bookmark.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        let host = URL(string: bookmark.urlString)?.host() ?? bookmark.urlString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private func open(_ address: String) {
        browser.focus(tab)
        if let url = URL(string: address) { tab.load(url) }
    }

    private func section(_ title: String, @ViewBuilder tiles: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 16)], spacing: 16, content: tiles)
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 24)
    }

    private func tile(letter: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Text(String(letter.first { $0.isLetter || $0.isNumber } ?? letter.first ?? "?").uppercased())
                    .font(.title2.weight(.semibold))
                    .frame(width: 56, height: 56)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                Text(name).font(.caption).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

/// Hides a private page while the app isn't in front.
struct PrivateCover: View {
    var body: some View {
        ZStack {
            Color(.systemBackground)
            Image(systemName: "eye.slash.fill").font(.largeTitle).foregroundStyle(.purple)
        }
        .ignoresSafeArea()
    }
}
