import SwiftUI

/// The single floating control: back, forward, address/search, tabs, menu.
struct BottomPill: View {
    /// Two lines, address above buttons, for a split page too narrow to fit both on one.
    var stacked = false
    @Environment(BrowserModel.self) private var browser
    @State private var editing = false
    @FocusState private var fieldFocused: Bool
    @AppStorage(SettingsKey.desktopSwitchInPill) private var desktopSwitchInPill = false
    @AppStorage(SettingsKey.statusBarMode) private var statusBarMode = StatusBarMode.inAddressBar.rawValue
    @AppStorage(SettingsKey.tabStrip) private var tabStrip = AppSettings.tabStripDefault
    @State private var text = ""
    @State private var suggestions: [Suggestion] = []
    @Environment(\.verticalSizeClass) private var heightClass

    var body: some View {
        VStack(spacing: 8) {
            if editing, !suggestions.isEmpty {
                // Less room above the keyboard when the phone is on its side.
                SuggestionList(suggestions: Array(suggestions.prefix(heightClass == .compact ? 2 : 5))) { picked in
                    (browser.activeTab ?? browser.newTab(activate: true)).load(picked.url)
                    editing = false
                }
            }
            pill
        }
        .onChange(of: text) { _, typed in
            // Nothing to suggest until the current address has been changed.
            let untouched = typed == browser.activeTab?.shownURL?.absoluteString
            suggestions = editing && !untouched ? browser.suggestions(for: typed) : []
        }
    }

    private var pill: some View {
        let tab = browser.activeTab
        let twoLines = stacked && !editing
        return VStack(spacing: 0) {
            HStack(spacing: 2) {
                if !editing, !stacked { backForward(tab) }
                addressField(tab)
                if editing {
                    Button("Cancel") { editing = false }
                        .font(.body)
                        .padding(.horizontal, 10)
                } else if !stacked {
                    controls(tab)
                }
            }
            .frame(height: twoLines ? 44 : 52)
            if twoLines {
                HStack(spacing: 2) {
                    backForward(tab)
                    Spacer(minLength: 0)
                    controls(tab)
                }
                .frame(height: 44)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, twoLines ? 2 : 0)
        .overlay(alignment: .bottom) { progressBar(tab) }
        .glassEffect(.regular.interactive(), in: twoLines ? AnyShape(RoundedRectangle(cornerRadius: 26, style: .continuous)) : AnyShape(Capsule()))
        .padding(.horizontal, stacked ? 0 : 12)
        .padding(.bottom, 4)
        .animation(.snappy(duration: 0.2), value: editing)
        .onChange(of: browser.focusAddressBar) { _, focus in
            if focus { editing = true; browser.focusAddressBar = false }
        }
        .onAppear {
            if browser.focusAddressBar { editing = true; browser.focusAddressBar = false }
        }
        .onChange(of: fieldFocused) { _, focused in
            if !focused { editing = false }
        }
        .onChange(of: editing) { _, isEditing in
            browser.editingAddress = isEditing
            if isEditing {
                suggestions = []
                text = tab?.shownURL?.absoluteString ?? ""
                browser.setChromeVisible(true)
            }
        }
    }

    // MARK: - Pieces

    @ViewBuilder
    private func backForward(_ tab: BrowserTab?) -> some View {
        iconButton("chevron.backward", enabled: tab.map { $0.canGoBack || $0.canLeaveError } ?? false) { tab?.goBack() }
        iconButton("chevron.forward", enabled: tab?.canGoForward ?? false) { tab?.webView.goForward() }
    }

    @ViewBuilder
    private func controls(_ tab: BrowserTab?) -> some View {
        if desktopSwitchInPill, let tab, tab.url != nil {
            desktopSwitch(tab)
        }
        // On iPad the real clock stays above the row of tabs, so there's no need for another.
        if statusBarMode == StatusBarMode.inAddressBar.rawValue, !(Device.isPad && tabStrip && browser.fitsTabStrip) {
            PillStatus()
        }
        if browser.screenMode == .unfolded { splitButton }
        tabsButton
        menuButton(tab)
    }

    private func addressField(_ tab: BrowserTab?) -> some View {
        ZStack {
            if editing {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search or enter address", text: $text)
                        .focused($fieldFocused)
                        .onAppear {
                            DispatchQueue.main.async {
                                fieldFocused = true
                                // Select the whole address so typing replaces it (like Safari).
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                    UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
                                }
                            }
                        }
                        .keyboardType(.webSearch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit {
                            browser.open(text)
                            editing = false
                        }
                    if !text.isEmpty {
                        Button { text = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear Text")
                    }
                }
                .padding(.horizontal, 10)
            } else {
                Button { editing = true } label: {
                    HStack(spacing: 5) {
                        if tab?.isPrivate == true {
                            Image(systemName: "eye.slash.fill")
                                .font(.caption2)
                                .foregroundStyle(.purple)
                                .accessibilityLabel("Private")
                        }
                        if let tab, tab.shownURL != nil {
                            Image(systemName: tab.isSecure ? "lock.fill" : "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(tab?.shownURL == nil ? "Search or enter address" : (tab?.displayHost ?? ""))
                            .lineLimit(1)
                            // Keep the end visible: that's the part that says whose site it is.
                            .truncationMode(tab?.shownURL == nil ? .tail : .head)
                            .foregroundStyle(tab?.shownURL == nil ? .secondary : .primary)
                    }
                    .font(.callout.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// One-tap desktop/mobile switch for the current tab (optional, from Settings).
    private func desktopSwitch(_ tab: BrowserTab) -> some View {
        let desktop = tab.wantsDesktop
        return Button {
            tab.setDesktop(!desktop)
        } label: {
            Image(systemName: desktop ? "desktopcomputer" : "iphone")
                .font(.body.weight(.semibold))
                .foregroundStyle(desktop ? Color.accentColor : Color.primary)
                .frame(width: 38, height: 44)
                .contentShape(Rectangle())
                .hoverEffect(.highlight)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(desktop ? "Desktop site on" : "Desktop site off")
        .contextMenu {
            if tab.desktopOverride != nil {
                Button { tab.setDesktop(nil) } label: { Label("Use Default Site Version", systemImage: "arrow.uturn.backward") }
            }
        }
    }

    /// One-tap split view, only there when the phone is unfolded or the iPad window is wide enough.
    private var splitButton: some View {
        let on = browser.splitViewEnabled
        return Button {
            browser.splitViewEnabled.toggle()
        } label: {
            Image(systemName: on ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                .font(.body.weight(.semibold))
                .foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
                .hoverEffect(.highlight)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Split View")
        .accessibilityValue(on ? "On" : "Off")
    }

    private var tabsButton: some View {
        Button {
            Task { await browser.openTabSwitcher() }
        } label: {
            TabCount()
                .frame(minWidth: 40, minHeight: 44)
                .contentShape(Rectangle())
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tabs")
        .accessibilityValue(browser.showsSides
            ? "\(browser.tabs(on: .left).count) left, \(browser.tabs(on: .right).count) right"
            : "\(browser.tabs.count) open")
        .contextMenu {
            Button { browser.newTab(activate: true) } label: { Label("New Tab", systemImage: "plus") }
            Button { browser.newTab(isPrivate: true, activate: true) } label: { Label("New Private Tab", systemImage: "eye.slash") }
            if let tab = browser.activeTab {
                Button(role: .destructive) { browser.close(tab) } label: { Label("Close Tab", systemImage: "xmark") }
            }
        }
    }

    private func menuButton(_ tab: BrowserTab?) -> some View {
        Menu {
            // One row at the near end of the menu, or a long menu hides these on a short screen.
            ControlGroup {
                Button { browser.sheet = .bookmarks } label: { Label("Bookmarks", systemImage: "book") }
                Button { browser.sheet = .history } label: { Label("History", systemImage: "clock") }
                Button { browser.sheet = .settings } label: { Label("Settings", systemImage: "gearshape") }
            }
            .controlGroupStyle(.menu)
            if let tab {
                Section {
                    let _ = browser.zoomRevision
                    ControlGroup {
                        Button { browser.stepZoom(-1) } label: { Label("Smaller", systemImage: "textformat.size.smaller") }
                        Button { browser.setZoom(100) } label: { Text("\(browser.zoomPercent)%") }
                        Button { browser.stepZoom(1) } label: { Label("Larger", systemImage: "textformat.size.larger") }
                    } label: {
                        Text("Page Zoom")
                    }
                    .controlGroupStyle(.compactMenu)
                }
                Section {
                    Button { browser.newTab(activate: true) } label: { Label("New Tab", systemImage: "plus.square.on.square") }
                    Button { browser.newTab(isPrivate: true, activate: true) } label: { Label("New Private Tab", systemImage: "eye.slash") }
                    if tab.isLoading {
                        Button { tab.webView.stopLoading() } label: { Label("Stop", systemImage: "xmark") }
                    } else {
                        Button { tab.reload() } label: { Label("Reload", systemImage: "arrow.clockwise") }
                    }
                    if tab.url != nil, tab.loadError == nil {
                        Button { tab.findOnPage() } label: { Label("Find on Page", systemImage: "doc.text.magnifyingglass") }
                    }
                    if tab.url != nil, tab.loadError == nil {
                        Button { browser.markUpPage() } label: { Label("Mark Up Page", systemImage: "pencil.tip.crop.circle") }
                    }
                    if let url = tab.url {
                        ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    }
                }
                if tab.url != nil {
                    Section {
                        let saved = browser.bookmark(for: tab.url) != nil
                        Button { browser.toggleBookmark(tab: tab) } label: {
                            Label(saved ? "Remove Bookmark" : "Add Bookmark", systemImage: saved ? "bookmark.slash" : "bookmark")
                        }
                        Button { tab.setDesktop(!tab.wantsDesktop) } label: {
                            Label(tab.wantsDesktop ? "Request Mobile Site" : "Request Desktop Site",
                                  systemImage: tab.wantsDesktop ? "iphone" : "desktopcomputer")
                        }
                        if tab.desktopOverride != nil {
                            Button { tab.setDesktop(nil) } label: { Label("Use Default Site Version", systemImage: "arrow.uturn.backward") }
                        }
                        if AppSettings.blockerEnabled {
                            Button { browser.toggleBlockerForActiveSite() } label: {
                                Label(tab.blockerActive ? "Allow Ads on \(tab.displayHost)" : "Block Ads on \(tab.displayHost)",
                                      systemImage: tab.blockerActive ? "shield.slash" : "shield.lefthalf.filled")
                            }
                        }
                    }
                }
            }
            if browser.screenMode == .unfolded {
                Section {
                    Toggle(isOn: Binding(get: { browser.splitViewEnabled },
                                         set: { browser.splitViewEnabled = $0 })) {
                        Label("Split View", systemImage: "rectangle.split.2x1")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Menu")
    }

    private func iconButton(_ name: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.body.weight(.semibold))
                .frame(width: 38, height: 44)
                .contentShape(Rectangle())
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
    }

    @ViewBuilder
    private func progressBar(_ tab: BrowserTab?) -> some View {
        if let tab, tab.isLoading {
            GeometryReader { g in
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(8, g.size.width * tab.progress), height: 2.5)
            }
            .frame(height: 2.5)
            .padding(.horizontal, 22)
            .padding(.bottom, 3)
            .animation(.linear(duration: 0.15), value: tab.progress)
        }
    }
}
