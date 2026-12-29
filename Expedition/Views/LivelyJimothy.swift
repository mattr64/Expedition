import SwiftUI

/// Jimothy on the start page. He watches your pointer, Pencil or finger, dozes off when nothing
/// happens, and rolls round his ring when poked. Poke him too much and he leaves for a moment.
/// His body and ring are separate pictures (made by Design/split-jimothy.py) and his eyes are drawn here.
struct LivelyJimothy: View {
    let size: CGFloat
    /// Where to look, in the start page's coordinates. Nil means nothing's moving.
    let target: CGPoint?
    /// An address is being typed: he looks down at it.
    let watchingTyping: Bool
    /// How far he must go to be off the page.
    let escapeDistance: CGFloat

    @AppStorage(SettingsKey.livelyJimothy) private var lively = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var center: CGPoint = .zero
    @State private var lastActivity = Date.now
    @State private var blinking = false
    @State private var asleep = false
    @State private var startled = false
    @State private var dizzy = false
    @State private var away = false
    @State private var bodyTurn = 0.0
    @State private var ringTurn = 0.0
    @State private var squash = 1.0
    @State private var offset: CGFloat = 0
    @State private var pokes: [Date] = []
    static let space = "startPage"

    var body: some View {
        if lively {
            jimothy
                .frame(width: size, height: size)
                .onGeometryChange(for: CGPoint.self) { g in
                    let f = g.frame(in: .named(Self.space)); return CGPoint(x: f.midX, y: f.midY)
                } action: { center = $0 }
                .contentShape(Circle())
                .onTapGesture { poke() }
                .onChange(of: target) { _, new in if new != nil { stir() } }
                .onChange(of: watchingTyping) { _, typing in if typing { stir() } }
                .task { await live() }
                .accessibilityElement()
                .accessibilityLabel("Jimothy")
                .accessibilityValue(asleep ? "Asleep" : "Awake")
                .accessibilityHint("Pokes him")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { poke() }
        } else {
            Image("Jimothy").resizable().scaledToFit().frame(width: size, height: size).accessibilityLabel("Expedition")
        }
    }

    private var jimothy: some View {
        ZStack {
            Image("JimothyRing").resizable().rotationEffect(.degrees(ringTurn))
            ZStack {
                Image("JimothyBody").resizable()
                JimothyEyes(look: look, mood: mood)
                    .animation(.spring(response: 0.28, dampingFraction: 0.75), value: look)
                    .animation(.easeOut(duration: 0.1), value: mood)
            }
            .rotationEffect(.degrees(bodyTurn), anchor: UnitPoint(x: 0.5, y: 0.49))
            .scaleEffect(x: 2 - squash, y: squash, anchor: .bottom)
            if asleep { Snore(size: size) }
        }
        .offset(x: offset)
    }

    private var mood: JimothyEyes.Mood {
        if dizzy { return .dizzy }
        if asleep || blinking { return .closed }
        if startled { return .wide }
        return target != nil || watchingTyping ? .watching : .calm
    }

    /// -1...1 each way.
    private var look: CGSize {
        if asleep { return .zero }
        if let target {
            let dx = target.x - center.x, dy = target.y - center.y
            let distance = max(1, hypot(dx, dy)), reach = min(1, distance / (size * 0.8))
            return CGSize(width: dx / distance * reach, height: dy / distance * reach)
        }
        return watchingTyping ? CGSize(width: 0, height: 1) : .zero
    }

    /// Blinks now and then, and nods off. Raccoons are nocturnal, so he lasts much longer at night.
    private func live() async {
        lastActivity = .now
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(.random(in: 2.5...6)))
            guard !Task.isCancelled, !away else { continue }
            let hour = Calendar.current.component(.hour, from: .now)
            let patience: TimeInterval = hour >= 21 || hour < 6 ? 90 : 20
            if !asleep, target == nil, !watchingTyping, Date.now.timeIntervalSince(lastActivity) > patience {
                withAnimation(.easeInOut(duration: 0.6)) { asleep = true; squash = 0.97 }
            } else if !asleep {
                blinking = true
                try? await Task.sleep(for: .milliseconds(130))
                blinking = false
            }
        }
    }

    private func stir() {
        lastActivity = .now
        guard asleep else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { asleep = false; squash = 1 }
        startle()
    }

    private func startle() {
        startled = true
        Task { try? await Task.sleep(for: .milliseconds(600)); startled = false }
    }

    private func poke() {
        guard !away else { return }
        let wasAsleep = asleep
        stir()
        pokes = pokes.filter { $0.timeIntervalSinceNow > -4 } + [.now]
        UIImpactFeedbackGenerator(style: pokes.count > 1 ? .medium : .soft).impactOccurred()
        startle()
        guard !reduceMotion else { return }
        if pokes.count >= 5 { pokes = []; Task { await storm() }; return }
        withAnimation(.easeOut(duration: 0.09)) { squash = 0.86 }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.4).delay(0.09)) { squash = 1 }
        // The first poke only wakes him or makes him jump. After that he rolls away from it.
        if pokes.count > 1 || !wasAsleep {
            withAnimation(.spring(response: 0.9, dampingFraction: 0.72)) { bodyTurn += 360; ringTurn -= 120 }
        }
    }

    /// He's had enough: rolls off one side, and comes back dizzy from the other.
    private func storm() async {
        away = true
        withAnimation(.easeIn(duration: 0.55)) { offset = escapeDistance; bodyTurn += 540; ringTurn += 540 }
        try? await Task.sleep(for: .seconds(1.5))
        offset = -escapeDistance
        dizzy = true
        withAnimation(.easeOut(duration: 0.9)) { offset = 0; bodyTurn += 540; ringTurn += 540 }
        try? await Task.sleep(for: .seconds(2.6))
        dizzy = false
        away = false
        lastActivity = .now
        // Back to a small number, so it doesn't grow for ever. Whole turns look the same.
        bodyTurn = bodyTurn.truncatingRemainder(dividingBy: 360)
        ringTurn = ringTurn.truncatingRemainder(dividingBy: 360)
    }
}

/// Drawn over the dark patches on his face. Positions are fractions of the whole logo.
private struct JimothyEyes: View, Animatable {
    enum Mood { case calm, watching, wide, closed, dizzy }
    var look: CGSize
    let mood: Mood

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(look.width, look.height) }
        set { look = CGSize(width: newValue.first, height: newValue.second) }
    }

    var body: some View {
        Canvas { context, size in
            let k = size.width
            let cream = GraphicsContext.Shading.color(Color(red: 0.98, green: 0.97, blue: 0.92))
            let ink = GraphicsContext.Shading.color(Color(red: 0.1, green: 0.1, blue: 0.14))
            let scale: CGFloat = switch mood { case .wide: 1.12; case .calm: 0.82; default: 1 }
            for (x, y, rx, ry) in [(0.688, 0.402, 0.029, 0.032), (0.800, 0.393, 0.020, 0.029)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                let c = CGPoint(x: x * k, y: y * k), w = rx * k * scale, h = ry * k * scale
                switch mood {
                case .closed:
                    var lid = Path()
                    lid.move(to: CGPoint(x: c.x - w, y: c.y))
                    lid.addQuadCurve(to: CGPoint(x: c.x + w, y: c.y), control: CGPoint(x: c.x, y: c.y + h * 0.9))
                    context.stroke(lid, with: cream, style: StrokeStyle(lineWidth: 0.008 * k, lineCap: .round))
                case .dizzy:
                    context.fill(Path(ellipseIn: CGRect(x: c.x - w, y: c.y - h, width: w * 2, height: h * 2)), with: cream)
                    var swirl = Path()
                    for step in 0...40 {
                        let t = CGFloat(step) / 40, angle = t * .pi * 4.5
                        let p = CGPoint(x: c.x + cos(angle) * w * 0.85 * t, y: c.y + sin(angle) * h * 0.85 * t)
                        if step == 0 { swirl.move(to: p) } else { swirl.addLine(to: p) }
                    }
                    context.stroke(swirl, with: ink, lineWidth: 0.006 * k)
                default:
                    context.fill(Path(ellipseIn: CGRect(x: c.x - w, y: c.y - h, width: w * 2, height: h * 2)), with: cream)
                    // Big pupils when calm (like the logo), small ones when startled.
                    let p = w * (mood == .wide ? 0.42 : mood == .calm ? 0.72 : 0.58)
                    let o = CGPoint(x: c.x + look.width * w * 0.42, y: c.y + look.height * h * 0.42)
                    context.fill(Path(ellipseIn: CGRect(x: o.x - p, y: o.y - p, width: p * 2, height: p * 2)), with: ink)
                    context.fill(Path(ellipseIn: CGRect(x: o.x, y: o.y - p * 0.7, width: p * 0.6, height: p * 0.6)), with: .color(.white))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Little z's drifting up from his head.
private struct Snore: View {
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { timeline in
            let now = reduceMotion ? 1.2 : timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let t = ((now / 3) + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Text("z")
                        .font(.system(size: size * (0.09 + 0.08 * t), weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .opacity(sin(t * .pi))
                        .position(x: size * (0.86 + 0.12 * t + 0.03 * sin(t * 9)), y: size * (0.2 - 0.38 * t))
                }
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
