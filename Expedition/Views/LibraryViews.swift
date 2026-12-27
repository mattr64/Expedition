import SwiftUI
import SwiftData

/// A plain header used instead of a navigation bar (system bars would move
/// into the Duo's trailing vertical bar when folded).
struct SheetHeader: View {
    let title: String
    var trailing: AnyView? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack {
            Text(title).font(.title2.weight(.bold))
            Spacer()
            if let trailing { trailing }
            Button("Done") { dismiss() }.font(.body.weight(.semibold))
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 8)
    }
}

struct BookmarksView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Bookmark.created, order: .reverse) private var bookmarks: [Bookmark]

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Bookmarks")
            if bookmarks.isEmpty {
                ContentUnavailableView("No Bookmarks", systemImage: "book",
                                       description: Text("Use the ••• menu and choose Add Bookmark."))
            } else {
                List {
                    ForEach(bookmarks) { b in
                        Button {
                            browser.open(b.urlString); dismiss()
                        } label: {
                            LinkRow(title: b.title, url: b.urlString)
                        }
                        .contextMenu {
                            Button { if let u = URL(string: b.urlString) { browser.openInNewTab(u) }; dismiss() } label: {
                                Label("Open in New Tab", systemImage: "plus.square.on.square")
                            }
                        }
                    }
                    .onDelete { idx in
                        idx.map { bookmarks[$0] }.forEach(context.delete)
                        try? context.save()
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}

struct HistoryView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \HistoryEntry.visited, order: .reverse) private var history: [HistoryEntry]
    @State private var search = ""
    @State private var confirmClear = false

    private var filtered: [HistoryEntry] {
        guard !search.isEmpty else { return Array(history.prefix(500)) }
        return history.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.urlString.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "History", trailing: AnyView(
                Button("Clear") { confirmClear = true }.padding(.trailing, 12).disabled(history.isEmpty)
            ))
            TextField("Search history", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            if filtered.isEmpty {
                ContentUnavailableView("No History", systemImage: "clock")
            } else {
                List {
                    ForEach(filtered) { h in
                        Button {
                            browser.open(h.urlString); dismiss()
                        } label: {
                            LinkRow(title: h.title, url: h.urlString, date: h.visited)
                        }
                    }
                    .onDelete { idx in
                        idx.map { filtered[$0] }.forEach(context.delete)
                        try? context.save()
                    }
                }
                .listStyle(.plain)
            }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { browser.clearHistory() }
        }
    }
}

struct LinkRow: View {
    let title: String
    let url: String
    var date: Date? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.isEmpty ? url : title).lineLimit(1).foregroundStyle(.primary)
            HStack {
                Text(URL(string: url)?.host() ?? url).lineLimit(1)
                if let date { Spacer(); Text(date, style: .relative) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private func zoomPicker(_ title: String, selection: Binding<Int>) -> some View {
    Picker(title, selection: selection) {
        ForEach(AppSettings.zoomSteps, id: \.self) { Text("\($0)%").tag($0) }
    }
    .pickerStyle(.menu)
}

struct SettingsView: View {
    @Environment(BrowserModel.self) private var browser
    @AppStorage(SettingsKey.searchEngine) private var engine = SearchEngine.duckDuckGo.rawValue
    @AppStorage(SettingsKey.desktopUnfolded) private var desktopUnfolded = true
    @AppStorage(SettingsKey.desktopFoldedLandscape) private var desktopFoldedLandscape = false
    @AppStorage(SettingsKey.desktopFoldedPortrait) private var desktopFoldedPortrait = false
    @AppStorage(SettingsKey.desktopSwitchInPill) private var desktopSwitchInPill = false
    @AppStorage(SettingsKey.zoomUnfolded) private var zoomUnfolded = 100
    @AppStorage(SettingsKey.zoomFoldedLandscape) private var zoomFoldedLandscape = 100
    @AppStorage(SettingsKey.zoomFoldedPortrait) private var zoomFoldedPortrait = 100
    @AppStorage(SettingsKey.blockerEnabled) private var blocker = true
    @AppStorage(SettingsKey.statusBarMode) private var statusBarMode = StatusBarMode.inAddressBar.rawValue
    @AppStorage(SettingsKey.launchAnimation) private var launchAnimation = true
    @State private var confirmClearData = false

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Settings")
            Form {
                Section {
                    Picker("Clock & Status Bar", selection: $statusBarMode) {
                        ForEach(StatusBarMode.allCases) { Text($0.name).tag($0.rawValue) }
                    }
                    .pickerStyle(.menu)
                    Toggle("Split View When Unfolded", isOn: Binding(get: { browser.splitViewEnabled },
                                                                     set: { browser.splitViewEnabled = $0 }))
                } header: {
                    Text("Display")
                } footer: {
                    Text("\"In Address Bar\" hides the corner clock after a few seconds and shows the time, battery and connection in the address bar instead (tap it to peek at the full status bar). Split view shows two tabs side by side when unfolded: tap a side to control it with the address bar.")
                }
                Section("Search") {
                    Picker("Search Engine", selection: $engine) {
                        ForEach(SearchEngine.allCases) { Text($0.name).tag($0.rawValue) }
                    }
                    .pickerStyle(.menu)
                }
                Section {
                    Toggle("Unfolded", isOn: $desktopUnfolded)
                    Toggle("Folded, Landscape", isOn: $desktopFoldedLandscape)
                    Toggle("Folded, Portrait", isOn: $desktopFoldedPortrait)
                } header: {
                    Text("Request Desktop Site When…")
                } footer: {
                    Text("Pages switch automatically as you fold, unfold or rotate. Each tab can override this from the ••• menu or the address-bar switch.")
                }
                Section {
                    zoomPicker("Unfolded", selection: $zoomUnfolded)
                    zoomPicker("Folded, Landscape", selection: $zoomFoldedLandscape)
                    zoomPicker("Folded, Portrait", selection: $zoomFoldedPortrait)
                } header: {
                    Text("Page Zoom")
                } footer: {
                    Text("Below 100% fits more on screen, as if the display had a higher resolution. Quick-adjust from the ••• menu.")
                }
                Section {
                    Toggle("Desktop Switch in Address Bar", isOn: $desktopSwitchInPill)
                } footer: {
                    Text("Adds a one-tap desktop/mobile switch to the address bar for the current tab.")
                }
                Section {
                    Toggle("Block Ads & Trackers", isOn: $blocker)
                } header: {
                    Text("Content Blocker")
                } footer: {
                    Text("Turn it off for a single site from the ••• menu.")
                }
                Section {
                    Button("Clear Cookies & Website Data", role: .destructive) { confirmClearData = true }
                        .confirmationDialog("Clear cookies and website data?", isPresented: $confirmClearData, titleVisibility: .visible) {
                            Button("Clear", role: .destructive) { Task { await browser.clearWebsiteData() } }
                        }
                } header: {
                    Text("Privacy")
                } footer: {
                    Text("Signs you out of websites. Your bookmarks, history and open tabs stay.")
                }
                Section("Jimothy") {
                    Toggle("Jimothy on Launch", isOn: $launchAnimation)
                }
            }
        }
        .onChange(of: blocker) { _, _ in
            browser.tabs.forEach { $0.applyBlocker(for: $0.url?.host()) }
            browser.visibleTabs.filter { $0.url != nil }.forEach { $0.reload() }
        }
        .onChange(of: [zoomUnfolded, zoomFoldedLandscape, zoomFoldedPortrait]) { _, _ in
            browser.tabs.forEach { $0.applyZoom() }
        }
        .onChange(of: [desktopUnfolded, desktopFoldedLandscape, desktopFoldedPortrait]) { _, _ in
            browser.visibleTabs.forEach { $0.reloadIfDesktopModeChanged() }
        }
    }
}
