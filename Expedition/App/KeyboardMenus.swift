import UIKit

/// Keyboard shortcuts for people with a keyboard attached. They also fill in the iPad menu bar.
/// The same keys as Safari wherever it has one.
@MainActor
enum KeyboardMenus {
    static func build(with builder: UIMenuBuilder) {
        // Expedition has one window, so Command-W closes a tab, and it has its own find and settings.
        for menu in [UIMenu.Identifier.close, .find, .preferences, .toolbar, .format] { builder.remove(menu: menu) }

        builder.insertChild(group([
            key("Settings…", #selector(AppDelegate.showSettings), ","),
        ]), atEndOfMenu: .application)
        builder.insertChild(group([
            key("New Tab", #selector(AppDelegate.newTab), "t"),
            key("New Private Tab", #selector(AppDelegate.newPrivateTab), "n", [.command, .shift]),
            key("Open Address…", #selector(AppDelegate.openAddress), "l"),
            key("Close Tab", #selector(AppDelegate.closeTab), "w"),
        ]), atStartOfMenu: .file)
        builder.insertChild(group([
            key("Find on Page…", #selector(AppDelegate.findOnPage), "f"),
        ]), atEndOfMenu: .edit)

        // Command-= too, so there's no need to hold Shift. The number is only there because iOS
        // crashes the app if two items share an action and nothing tells them apart.
        let zoomInUnshifted = key("Zoom In", #selector(AppDelegate.zoomIn), "=", .command, 1)
        zoomInUnshifted.attributes = .hidden
        builder.insertChild(group([
            key("Reload Page", #selector(AppDelegate.reloadPage), "r"),
            key("Zoom In", #selector(AppDelegate.zoomIn), "+"), zoomInUnshifted,
            key("Zoom Out", #selector(AppDelegate.zoomOut), "-"),
            key("Actual Size", #selector(AppDelegate.actualSize), "0"),
            key("Split View", #selector(AppDelegate.toggleSplit), "s", [.command, .shift]),
            key("Mark Up Page", #selector(AppDelegate.markUpPage), "m", [.command, .shift]),
        ]), atStartOfMenu: .view)

        let tabs = UIMenu(title: "Tabs", children: [
            group([
                key("Show All Tabs", #selector(AppDelegate.showTabs), "\\", [.command, .shift]),
                key("Next Tab", #selector(AppDelegate.nextTab), "\t", .control),
                key("Previous Tab", #selector(AppDelegate.previousTab), "\t", [.control, .shift]),
            ]),
            group([key("Go to Other Side", #selector(AppDelegate.otherSide), "\\", [.command, .alternate])]),
            group((1...9).map { number in
                key(number == 9 ? "Last Tab" : "Tab \(number)", #selector(AppDelegate.goToTab), "\(number)", .command, number)
            }),
        ])
        let history = UIMenu(title: "History", children: [
            key("Back", #selector(AppDelegate.pageBack), "["),
            key("Forward", #selector(AppDelegate.pageForward), "]"),
            key("Show History", #selector(AppDelegate.showHistory), "y"),
        ])
        let bookmarks = UIMenu(title: "Bookmarks", children: [
            key("Add or Remove Bookmark", #selector(AppDelegate.toggleBookmark), "d"),
            key("Show Bookmarks", #selector(AppDelegate.showBookmarks), "b", [.command, .alternate]),
        ])
        builder.insertSibling(history, afterMenu: .view)
        builder.insertSibling(bookmarks, afterMenu: history.identifier)
        builder.insertSibling(tabs, afterMenu: bookmarks.identifier)
    }

    private static func group(_ items: [UIMenuElement]) -> UIMenu { UIMenu(options: .displayInline, children: items) }

    private static func key(_ title: String, _ action: Selector, _ input: String,
                            _ modifiers: UIKeyModifierFlags = .command, _ number: Int? = nil) -> UIKeyCommand {
        let command = UIKeyCommand(title: title, action: action, input: input, modifierFlags: modifiers, propertyList: number)
        command.wantsPriorityOverSystemBehavior = input == "\t"   // otherwise Tab moves between controls
        return command
    }
}

/// What each shortcut does. The app delegate is the last to be asked, so it hears them
/// whatever has the keyboard's attention. (iOS doesn't ask the scene delegate at all.)
extension AppDelegate {
    private var browser: BrowserModel? { scene?.browser }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        guard sender is UIKeyCommand else { return super.canPerformAction(action, withSender: sender) }
        // Always take Command-W: if we turn it down, iPadOS closes the whole app.
        if action == #selector(closeTab) { return true }
        // Behind a sheet, the tab grid or an alert, nothing should change.
        guard let browser, scene?.window?.rootViewController?.presentedViewController == nil else { return false }
        let tab = browser.activeTab
        switch action {
        case #selector(pageBack): return tab.map { $0.canGoBack || $0.canLeaveError } ?? false
        case #selector(pageForward): return tab?.canGoForward ?? false
        case #selector(reloadPage), #selector(toggleBookmark): return tab?.shownURL != nil
        case #selector(findOnPage), #selector(markUpPage): return tab?.url != nil && tab?.loadError == nil
        case #selector(toggleSplit): return browser.screenMode == .unfolded
        case #selector(nextTab), #selector(previousTab): return browser.tabsInReach.count > 1
        case #selector(otherSide): return browser.isSplit
        default: return super.canPerformAction(action, withSender: sender)
        }
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        if command.action == #selector(toggleSplit) { command.state = browser?.isSplit == true ? .on : .off }
    }

    @objc func newTab() { browser?.newTab(activate: true) }
    @objc func newPrivateTab() { browser?.newTab(isPrivate: true, activate: true) }
    @objc func openAddress() { browser?.focusAddressBar = true }
    /// Closes whatever is in front: settings, bookmarks or the tab grid if one is open, otherwise the tab.
    @objc func closeTab() {
        guard let browser else { return }
        if browser.sheet != nil { browser.sheet = nil }
        else if browser.showingTabs { browser.showingTabs = false }
        else if browser.markup != nil { return }   // its own Cancel button asks about the drawing first
        else if scene?.window?.rootViewController?.presentedViewController == nil, let tab = browser.activeTab { browser.close(tab) }
    }
    @objc func findOnPage() { browser?.activeTab?.findOnPage() }
    @objc func reloadPage() { browser?.activeTab?.reload() }
    @objc func zoomIn() { browser?.stepZoom(1) }
    @objc func zoomOut() { browser?.stepZoom(-1) }
    @objc func actualSize() { browser?.setZoom(100) }
    @objc func toggleSplit() { browser?.splitViewEnabled.toggle() }
    @objc func markUpPage() { browser?.markUpPage() }
    @objc func showTabs() { Task { await browser?.openTabSwitcher() } }
    @objc func nextTab() { browser?.cycleTab(1) }
    @objc func previousTab() { browser?.cycleTab(-1) }
    @objc func otherSide() { if let tab = browser?.partnerTab { browser?.focus(tab) } }
    @objc func goToTab(_ command: UIKeyCommand) {
        guard let browser, let number = command.propertyList as? Int else { return }
        let row = browser.tabsInReach
        if number == 9, let last = row.last { browser.select(last) }
        else if row.indices.contains(number - 1) { browser.select(row[number - 1]) }
    }
    @objc func pageBack() { browser?.activeTab?.goBack() }
    @objc func pageForward() { browser?.activeTab?.webView.goForward() }
    @objc func showHistory() { browser?.sheet = .history }
    @objc func showBookmarks() { browser?.sheet = .bookmarks }
    @objc func showSettings() { browser?.sheet = .settings }
    @objc func toggleBookmark() { if let tab = browser?.activeTab { browser?.toggleBookmark(tab: tab) } }
}
