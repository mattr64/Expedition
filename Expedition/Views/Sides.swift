import SwiftUI
import UniformTypeIdentifiers

/// The two halves of split view.
enum Side: Int, CaseIterable {
    case left, right
    var other: Side { self == .left ? .right : .left }
    var name: String { self == .left ? "Left" : "Right" }
    /// From Jimothy's ring. Blue and amber stay apart for colour-blind people too.
    var color: Color {
        self == .left ? Color(red: 0.06, green: 0.55, blue: 0.79) : Color(red: 0.96, green: 0.68, blue: 0.16)
    }
}

/// How many tabs are open, for the address bar: one box, or a left and a right half.
struct TabCount: View {
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        let box = RoundedRectangle(cornerRadius: 5)
        if browser.showsSides {
            HStack(spacing: 0) {
                half(.left)
                Rectangle().frame(width: 1.4)
                half(.right)
            }
            .frame(height: 21)
            .clipShape(box)
            .overlay(box.stroke(lineWidth: 1.6))
            .padding(.horizontal, 3)
        } else {
            number(browser.tabs.count).frame(width: 20, height: 20).overlay(box.stroke(lineWidth: 1.6))
        }
    }

    private func half(_ side: Side) -> some View {
        let active = side == browser.activeSide
        return number(browser.tabs(on: side).count)
            .opacity(active ? 1 : 0.65)
            .frame(width: 20)
            .frame(maxHeight: .infinity)
            .background(side.color.opacity(active ? 0.5 : 0.16))
    }

    private func number(_ count: Int) -> some View {
        Text("\(count)").font(.caption.weight(.bold)).minimumScaleFactor(0.7).lineLimit(1)
    }
}

// MARK: - Dragging tabs

extension UTType {
    static let expeditionTab = UTType(exportedAs: "io.zpxl.expedition.tab")
}

extension BrowserModel {
    /// What's carried when a tab is dragged. Other apps get its address, unless it's private.
    func dragItem(for tab: BrowserTab) -> NSItemProvider {
        draggedTab = tab
        let item = NSItemProvider()
        item.registerDataRepresentation(forTypeIdentifier: UTType.expeditionTab.identifier, visibility: .ownProcess) { done in
            done(Data(), nil)
            return nil
        }
        if !tab.isPrivate, let url = tab.shownURL { item.registerObject(url as NSURL, visibility: .all) }
        return item
    }
}

/// Takes a tab (moved here) or a link (opened here in the background).
struct TabDrop: DropDelegate {
    let browser: BrowserModel
    let side: Side
    /// The tab under the pointer and its width. Nil for the empty part of a row.
    var target: BrowserTab?
    var width: CGFloat = 0
    @Binding var over: Bool

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.expeditionTab, .url]) }
    func dropEntered(info: DropInfo) { over = true }
    func dropExited(info: DropInfo) { over = false }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: info.hasItemsConforming(to: [.expeditionTab]) ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        over = false
        if info.hasItemsConforming(to: [.expeditionTab]) {
            guard let tab = browser.draggedTab, browser.tabs.contains(where: { $0 === tab }) else { return false }
            browser.draggedTab = nil
            var before = target
            if let target, info.location.x > width / 2 {
                // On its right half: goes after it, which is before the next one along.
                let row = browser.tabs(on: side)
                before = row.firstIndex { $0 === target }.flatMap { $0 + 1 < row.count ? row[$0 + 1] : nil }
            }
            withAnimation(.snappy(duration: 0.25)) { browser.move(tab, to: side, before: before) }
            return true
        }
        let from = browser.draggedLink?.tab
        browser.draggedLink = nil
        let items = info.itemProviders(for: [.url])
        for item in items {
            _ = item.loadObject(ofClass: URL.self) { url, _ in
                guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
                Task { @MainActor in
                    browser.newTab(url: url, isPrivate: from?.isPrivate ?? false, side: side, activate: false).opener = from
                }
            }
        }
        return !items.isEmpty
    }
}
