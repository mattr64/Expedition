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
                    .confirmationDialog("Clear all history?", isPresented: $confirmClear, titleVisibility: .visible) {
                        Button("Clear History", role: .destructive) { browser.clearHistory() }
                    }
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

struct SettingsView: View {
    @Environment(BrowserModel.self) private var browser
    @AppStorage(SettingsKey.searchEngine) private var engine = SearchEngine.duckDuckGo.rawValue
    @AppStorage(SettingsKey.desktopUnfolded) private var desktopUnfolded = true
    @AppStorage(SettingsKey.desktopFoldedLandscape) private var desktopFoldedLandscape = false
    @AppStorage(SettingsKey.desktopFoldedPortrait) private var desktopFoldedPortrait = false
    @AppStorage(SettingsKey.desktopSplit) private var desktopSplit = false
    @AppStorage(SettingsKey.desktopSwitchInPill) private var desktopSwitchInPill = false
    @AppStorage(SettingsKey.blockerEnabled) private var blocker = true
    @AppStorage(SettingsKey.statusBarMode) private var statusBarMode = StatusBarMode.inAddressBar.rawValue
    @AppStorage(SettingsKey.launchAnimation) private var launchAnimation = true
    @AppStorage(SettingsKey.livelyJimothy) private var livelyJimothy = true
    @AppStorage(SettingsKey.tabStrip) private var tabStrip = AppSettings.tabStripDefault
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
                    Toggle(Device.isPad ? "Split View" : "Split View When Unfolded", isOn: Binding(get: { browser.splitViewEnabled },
                                                                     set: { browser.splitViewEnabled = $0 }))
                    Toggle("Row of Tabs", isOn: $tabStrip)
                } header: {
                    InfoHeader(title: "Display", info: "In Address Bar hides the corner clock after a few seconds and shows the time, battery and connection in the address bar. Tap them to see the full status bar for a moment.\(Device.isPad ? " While the row of tabs is showing, the status bar stays above it instead." : "")\n\nSplit view shows two pages side by side \(Device.isPad ? "when the window is wide enough" : "when the phone is unfolded"). Tap a page to use the address bar with it.\(Device.isPad ? " Drag the bar between them to give one more room, or double-tap it to make them even." : "") You can also drag a link from a page to the other side.\n\nEach side keeps its own tabs, blue for left and amber for right, even while you\u{2019}re looking at one page. Drag a tab to move it across.\n\nRow of Tabs shows your tabs along the top when \(Device.isPad ? "the window is wide enough" : "the phone is unfolded and on its side").")
                }
                Section("Search") {
                    Picker("Search Engine", selection: $engine) {
                        ForEach(SearchEngine.allCases) { Text($0.name).tag($0.rawValue) }
                    }
                    .pickerStyle(.menu)
                }
                Section {
                    if Device.isPad {
                        desktopToggle("Small Window", .foldedPortrait, $desktopFoldedPortrait)
                        desktopToggle("One Page", .onePageLandscape, $desktopUnfolded)
                        desktopToggle("Split View", .splitLandscape, $desktopSplit)
                    } else {
                        desktopToggle("Folded, Portrait", .foldedPortrait, $desktopFoldedPortrait)
                        desktopToggle("Folded, Landscape", .foldedLandscape, $desktopFoldedLandscape)
                        desktopToggle("One Page", .onePageLandscape, $desktopUnfolded)
                    }
                    Toggle("Switch in Address Bar", isOn: $desktopSwitchInPill)
                } header: {
                    InfoHeader(title: "Desktop Sites", info: "Choose when to ask websites for their desktop version. \(Device.isPad ? "If you resize the window, the next page you open uses the new setting." : "Pages change over as you fold, unfold or turn the phone. Split view uses the Folded, Portrait setting, because each page is about that size.")\n\nSwitch in Address Bar adds a button for changing just the tab you\u{2019}re on. It\u{2019}s in the ••• menu too.")
                }
                Section {
                    ForEach(PageLayout.Group.allCases, id: \.self) { ZoomRow(group: $0) }
                } header: {
                    InfoHeader(title: "Page Zoom", info: "\(Device.isPad ? "Each layout has its own zoom, for portrait and landscape. The blue drawing is the one you\u{2019}re using now." : "Each way of holding the phone has its own zoom, for portrait and landscape. The blue drawing is how you\u{2019}re holding it now.")\n\nBelow 100% fits more of the page on the screen, and above 100% makes everything bigger. You can also change it from the ••• menu.")
                }
                Section {
                    Toggle("Block Ads & Trackers", isOn: $blocker)
                } header: {
                    InfoHeader(title: "Content Blocker", info: "Blocks many common ads and trackers. If a website doesn\u{2019}t work properly, you can allow ads on just that site from the ••• menu.")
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
                    Toggle("Lively on the Start Page", isOn: $livelyJimothy)
                }
            }
        }
        .onChange(of: blocker) { _, _ in
            browser.tabs.forEach { $0.applyBlocker(for: $0.url?.host()) }
            browser.visibleTabs.filter { $0.url != nil }.forEach { $0.reload() }
        }
        .onChange(of: [desktopUnfolded, desktopFoldedLandscape, desktopFoldedPortrait, desktopSplit]) { _, _ in
            browser.visibleTabs.forEach { $0.reloadIfDesktopModeChanged() }
        }
    }

    private func desktopToggle(_ title: String, _ layout: PageLayout, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                ScreenIcon(layout: layout)
                Text(title)
            }
        }
    }
}
