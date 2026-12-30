import SwiftUI

/// The bar between two pages on iPad. Drag it to share out the room; double-tap to make them even.
/// (On the Duo the pages always meet at the fold.)
struct SplitDivider: View {
    @Environment(BrowserModel.self) private var browser
    let totalWidth: CGFloat
    @State private var startFraction: CGFloat?
    @State private var snapped: CGFloat?
    static let width: CGFloat = 10

    var body: some View {
        ZStack {
            Color.black
            Capsule()
                .fill(.white.opacity(startFraction == nil ? 0.45 : 0.9))
                .frame(width: 4, height: startFraction == nil ? 44 : 60)
        }
        .frame(width: Self.width)
        .padding(.horizontal, 8)          // easier to grab than it looks
        .contentShape(Rectangle())
        .hoverEffect(.lift)
        .gesture(drag)
        .simultaneousGesture(TapGesture(count: 2).onEnded { withAnimation(.snappy) { browser.splitFraction = 0.5 } })
        .padding(.horizontal, -8)
        .animation(.snappy(duration: 0.2), value: startFraction == nil)
        .accessibilityElement()
        .accessibilityLabel("Divider")
        .accessibilityValue("\(Int((browser.splitFraction * 100).rounded())) percent left")
        .accessibilityAdjustableAction { direction in
            let step: CGFloat = direction == .increment ? 0.1 : -0.1
            browser.splitFraction = BrowserModel.clampedSplit(browser.splitFraction + step, width: totalWidth)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                let start = startFraction ?? browser.splitFraction
                startFraction = start
                let wanted = start + value.translation.width / max(1, totalWidth)
                // Catches gently at a third, half and two-thirds.
                let snap = [1.0 / 3, 0.5, 2.0 / 3].first { abs($0 - wanted) * totalWidth < 14 }
                if snap != nil, snap != snapped { UISelectionFeedbackGenerator().selectionChanged() }
                snapped = snap
                browser.splitFraction = BrowserModel.clampedSplit(snap ?? wanted, width: totalWidth)
            }
            .onEnded { _ in startFraction = nil; snapped = nil }
    }
}

/// Shown while a link is being dragged: somewhere to drop it.
struct LinkDropZone: View {
    @Environment(BrowserModel.self) private var browser
    let link: BrowserModel.DraggedLink
    @State private var over = false

    var body: some View {
        DropZoneLook(text: browser.isSplit ? "Open on This Side" : "Open in Split View", over: over)
            .dropDestination(for: URL.self) { urls, _ in
                browser.draggedLink = nil
                browser.openOnOtherSide(urls.first ?? link.url, from: link.tab)
                return true
            } isTargeted: { over = $0 }
            // If the drag ended without telling us, a touch puts these away.
            .onTapGesture { browser.draggedLink = nil }
            .accessibilityLabel("Open link on the other side")
    }
}

/// How a place to drop something looks.
struct DropZoneLook: View {
    let text: String
    var color = Color.accentColor
    let over: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(color.opacity(over ? 0.28 : 0.12))
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(color, style: StrokeStyle(lineWidth: over ? 4 : 2, dash: over ? [] : [9, 7]))
            }
            .overlay {
                Label(text, systemImage: "rectangle.split.2x1")
                    .font(.headline)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
                    .scaleEffect(over ? 1.08 : 1)
            }
            .padding(14)
            .contentShape(Rectangle())
            .animation(.snappy(duration: 0.2), value: over)
    }
}
