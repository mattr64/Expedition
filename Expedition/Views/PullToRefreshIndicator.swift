import SwiftUI

/// Pull-to-refresh: as the page is dragged down past its top, Jimothy appears,
/// spins with the pull, and a ring around him fills. Let go with the ring full and he
/// does a springy bounce while the page reloads; let go early and nothing happens.
struct PullToRefreshIndicator: View {
    let tab: BrowserTab
    @State private var celebrating = false
    @State private var bounce = false

    private let size: CGFloat = 54

    var body: some View {
        let threshold = BrowserTab.pullThreshold
        let pull = tab.pullDistance
        let progress = min(1, pull / threshold)
        let visible = celebrating || pull > 4

        GeometryReader { geo in
            ZStack {
                Circle()
                    .fill(.regularMaterial)
                Circle()
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: celebrating ? 1 : progress)
                    .stroke(progress >= 1 || celebrating ? Color.green : Color.accentColor,
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image("Jimothy")
                    .resizable()
                    .scaledToFit()
                    .padding(6)
                    // Spins as you pull: one full turn per threshold's worth of drag.
                    .rotationEffect(.degrees(Double(pull / threshold) * 360))
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
            .scaleEffect(bounce ? 1.35 : (0.6 + 0.4 * progress))
            .opacity(visible ? min(1, Double(pull / 24) + (celebrating ? 1 : 0)) : 0)
            // Sits in the gap above the page's top edge, so the pull reveals him and
            // he springs back up with the page.
            .position(x: geo.size.width / 2,
                      y: max(size / 2 + 8, pull - size / 2 - 6) - (bounce ? 16 : 0))
        }
        .allowsHitTesting(false)
        .onChange(of: tab.refreshCount) { _, _ in
            celebrating = true
            withAnimation(.spring(response: 0.28, dampingFraction: 0.35)) { bounce = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.5)) { bounce = false }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                withAnimation(.easeOut(duration: 0.25)) { celebrating = false }
            }
        }
    }
}
