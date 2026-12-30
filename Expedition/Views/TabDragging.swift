import SwiftUI
import UIKit.UIGestureRecognizerSubclass

// Dragging tabs in the row is Expedition's own work, not iOS's drag and drop. That has to be held
// first, and iOS cancels it near the top of the screen, which is exactly where the row is.

/// A tab on the move.
struct TabDrag {
    let tab: BrowserTab
    let size: CGSize
    /// From the finger to the tab's top left corner.
    let grip: CGSize
    var location: CGPoint
    /// False while it's only been picked up.
    var moving = false
}

/// Where a dragged tab would go if it were dropped now.
struct TabTarget: Equatable {
    let side: Side
    /// The tab it goes in front of. Nil for the end of the row.
    var before: UUID?
    var inRow = false
    /// Dropping it opens split view.
    var splits = false
}

extension BrowserModel {
    /// Both halves count in full, page and all, so there's no need to hit the row exactly.
    var tabTarget: TabTarget? {
        guard let drag = tabDrag, drag.moving else { return nil }
        let point = drag.location
        func inRow(_ row: CGRect?) -> Bool { row.map { point.y <= $0.maxY + 14 } ?? false }

        if isSplit {
            guard let right = rowFrames[Side.right.rawValue] else { return nil }
            let side: Side = point.x >= right.minX ? .right : .left
            guard inRow(right) else { return side == drag.tab.side ? nil : TabTarget(side: side) }
            let next = tabs(on: side).first { $0 !== drag.tab && point.x < (tabFrames[$0.id]?.midX ?? 0) }
            return TabTarget(side: side, before: next?.id, inRow: true)
        }
        guard let row = rowFrames[-1] else { return nil }
        guard inRow(row) else {
            return point.x > row.minX + row.width * 0.64 ? TabTarget(side: .right, splits: true) : nil
        }
        // One row holds both sides, left ones first. Between the two, a tab stays on its own side.
        let others = orderedTabs.filter { $0 !== drag.tab }
        let index = others.firstIndex { point.x < (tabFrames[$0.id]?.midX ?? 0) } ?? others.count
        let previous = index > 0 ? others[index - 1] : nil, next = index < others.count ? others[index] : nil
        guard let next else { return TabTarget(side: previous?.side ?? drag.tab.side, inRow: true) }
        if let previous, previous.side != next.side, previous.side == drag.tab.side {
            return TabTarget(side: previous.side, inRow: true)
        }
        return TabTarget(side: next.side, before: next.id, inRow: true)
    }

    func dropTab() {
        guard let drag = tabDrag else { return }
        let target = tabTarget
        tabDrag = nil
        guard let target, tabs.contains(where: { $0 === drag.tab }) else { return }
        if target.side != drag.tab.side || target.inRow {
            move(drag.tab, to: target.side, before: tabs.first { $0.id == target.before })
        }
        if target.splits {
            activeID = drag.tab.id
            splitViewEnabled = true
        }
    }
}

/// Tap to choose a tab, drag to move it, hold (or right-click) for its menu.
struct TabTouch: UIGestureRecognizerRepresentable {
    /// Without room for every tab a sideways swipe scrolls the row, so a tab must be held or pulled down first.
    let scrolls: Bool
    let onTap: () -> Void
    let onMenu: () -> Void
    let onLift: (CGPoint) -> Void
    let onMove: (CGPoint) -> Void
    /// True if it was let go, false if iOS interrupted.
    let onEnd: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> TabTouchRecognizer { TabTouchRecognizer() }
    func updateUIGestureRecognizer(_ touch: TabTouchRecognizer, context: Context) { touch.scrolls = scrolls }

    func handleUIGestureRecognizerAction(_ touch: TabTouchRecognizer, context: Context) {
        let point = context.converter.location(in: .global)
        switch touch.state {
        case .began:
            guard !touch.isSecondary else { return }
            onLift(point)
            if touch.hasMoved { onMove(point) }
        case .changed:
            if touch.hasMoved { onMove(point) }
        case .ended:
            if touch.isSecondary { onMenu() }
            else if touch.hasMoved { onEnd(true) }
            else {
                onEnd(false)
                touch.heldFor < 0.5 ? onTap() : onMenu()
            }
        default:
            onEnd(false)
        }
    }
}

final class TabTouchRecognizer: UIGestureRecognizer {
    var scrolls = false
    private(set) var hasMoved = false
    private(set) var isSecondary = false
    var heldFor: TimeInterval { ProcessInfo.processInfo.systemUptime - startTime }
    private var start = CGPoint.zero
    private var startTime: TimeInterval = 0
    private var hold: Timer?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard numberOfTouches == 1, let touch = touches.first else {
            if state == .possible { state = .failed }
            return
        }
        start = touch.location(in: nil)
        startTime = ProcessInfo.processInfo.systemUptime
        if event.buttonMask.contains(.secondary) {
            isSecondary = true
            state = .began
            return
        }
        hold = .scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .possible else { return }
                self.state = .began
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first, !isSecondary else { return }
        let now = touch.location(in: nil), dx = abs(now.x - start.x), dy = now.y - start.y
        if !hasMoved {
            guard hypot(dx, dy) > 8 else { return }
            if state == .possible, scrolls, dy < dx { state = .failed; return }
            hasMoved = true
        }
        state = state == .possible ? .began : .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .ended }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = state == .possible ? .failed : .cancelled }

    override func reset() {
        hold?.invalidate()
        hold = nil
        hasMoved = false
        isSecondary = false
    }
}

/// The dragged tab, under the finger.
struct DraggedTabGhost: View {
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        GeometryReader { geo in
            if let drag = browser.tabDrag, drag.moving {
                let origin = geo.frame(in: .global).origin
                let side = browser.tabTarget?.side ?? drag.tab.side
                Text(drag.tab.rowName(covered: browser.privateCovered))
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(width: drag.size.width, height: drag.size.height, alignment: .leading)
                    .background(side.color.opacity(0.22), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(side.color, lineWidth: 1.5) }
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    .scaleEffect(1.05)
                    .offset(x: drag.location.x + drag.grip.width - origin.x, y: drag.location.y + drag.grip.height - origin.y)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .ignoresSafeArea()
    }
}
