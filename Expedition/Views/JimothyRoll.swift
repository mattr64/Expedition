import SwiftUI

/// Launch flourish: Jimothy (curled up in his logo circle) rolls across the screen
/// in about half a second, with a couple of little hops, then disappears.
struct JimothyRoll: View {
    var onFinished: () -> Void
    @State private var progress: CGFloat = 0
    @State private var started = false

    var body: some View {
        GeometryReader { geo in
            let size = min(150, geo.size.width * 0.32)
            Image("Jimothy")
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                .modifier(RollEffect(progress: progress,
                                     travel: geo.size.width + size * 2,
                                     size: size))
                .position(x: -size, y: geo.size.height * 0.4)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear { startIfActive() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in startIfActive() }
    }

    /// Roll once the app is actually on screen (after iOS's opening zoom).
    private func startIfActive() {
        guard !started, UIApplication.shared.applicationState == .active else { return }
        started = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            withAnimation(.easeInOut(duration: 0.5)) { progress = 1 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { onFinished() }
    }
}

/// Moves, spins and hops a view along a line; animatable so every frame is computed.
private struct RollEffect: GeometryEffect {
    var progress: CGFloat
    let travel: CGFloat
    let size: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size viewSize: CGSize) -> ProjectionTransform {
        let distance = progress * travel
        // Rolling without slipping: angle = distance / radius.
        let angle = distance / (size / 2)
        let hop = -abs(sin(progress * .pi * 3)) * size * 0.14
        let cx = viewSize.width / 2, cy = viewSize.height / 2
        let t = CGAffineTransform(translationX: cx, y: cy)
            .rotated(by: angle)
            .translatedBy(x: -cx, y: -cy)
            .concatenating(CGAffineTransform(translationX: distance, y: hop))
        return ProjectionTransform(t)
    }
}
