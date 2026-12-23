import SwiftUI

// Decorative animation layers. All are stateless functions of time (drawn in
// a `Canvas` inside a `TimelineView`), so they cost nothing when off-screen
// and never fall out of sync with app state. All honour Reduce Motion.

// MARK: - Embers

/// Glowing sparks drifting upward. `intensity` (0...1) scales how many are
/// visible and how fast they rise — the cook screen feeds it the heating
/// rate, so the animation is a readout, not just decoration.
struct EmberField: View {
    var intensity: Double
    var color: Color = Theme.ember

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let maxParticles = 28

    var body: some View {
        if reduceMotion || intensity <= 0 {
            Color.clear
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, size in
                    let count = Int((Double(Self.maxParticles) * min(1, intensity)).rounded(.up))
                    for i in 0..<count {
                        draw(particle: i, at: t, in: size, context: &context)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func draw(particle i: Int, at t: Double, in size: CGSize, context: inout GraphicsContext) {
        let seed = Self.hash(i)
        let lifetime = 2.4 + seed * 2.2                       // seconds to rise
        let speed = 0.6 + 0.8 * min(1, intensity)
        let phase = ((t * speed / lifetime) + seed * 7).truncatingRemainder(dividingBy: 1)

        let baseX = Self.hash(i &* 31 &+ 7) * size.width
        let sway = sin((t * 1.3) + seed * 20) * 10
        let x = baseX + sway
        let y = size.height * (1.05 - phase * 1.1)
        let radius = 1.2 + Self.hash(i &* 13 &+ 3) * 2.2
        // Fade in quickly, fade out towards the top.
        let alpha = min(1, phase * 6) * (1 - phase) * 0.9

        let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
        context.opacity = alpha
        context.fill(Path(ellipseIn: rect.insetBy(dx: -radius, dy: -radius)), with: .color(color.opacity(0.25)))
        context.fill(Path(ellipseIn: rect), with: .color(color))
    }

    /// Deterministic pseudo-random value in 0..<1 for a particle index.
    private static func hash(_ i: Int) -> Double {
        let x = sin(Double(i) * 12.9898 + 78.233) * 43758.5453
        return x - x.rounded(.down)
    }
}

// MARK: - Confetti

/// One-shot confetti burst. Starts when it appears and stops drawing after
/// `duration`. Under Reduce Motion it renders nothing.
struct ConfettiBurst: View {
    var colors: [Color] = [Theme.ember, Theme.amber, Theme.done, Theme.cool, Theme.rest]
    var duration: Double = 3.2

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    private static let pieces = 70

    var body: some View {
        if reduceMotion {
            Color.clear
        } else {
            TimelineView(.animation) { timeline in
                let elapsed = timeline.date.timeIntervalSince(start)
                Canvas { context, size in
                    guard elapsed < duration else { return }
                    for i in 0..<Self.pieces {
                        draw(piece: i, elapsed: elapsed, in: size, context: &context)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { start = Date() }
        }
    }

    private func draw(piece i: Int, elapsed: Double, in size: CGSize, context: inout GraphicsContext) {
        let a = Self.hash(i), b = Self.hash(i &* 17 &+ 5), c = Self.hash(i &* 29 &+ 11)
        // Launch upward from the top-centre in a fan, then fall under gravity.
        let angle = (-150.0 + a * 120.0) * .pi / 180
        let launch = 380.0 + b * 420.0
        let gravity = 900.0
        let t = elapsed
        let x = size.width / 2 + cos(angle) * launch * t * 0.75
        let y = size.height * 0.28 + sin(angle) * launch * t + 0.5 * gravity * t * t
        guard y < size.height + 20 else { return }

        let spin = Angle(radians: t * (4 + c * 8))
        let w = 6.0 + c * 5, h = 9.0 + a * 6
        var piece = context
        piece.translateBy(x: x, y: y)
        piece.rotate(by: spin)
        // Flip around the vertical axis for a paper-flutter look.
        piece.scaleBy(x: cos(t * (5 + b * 6)), y: 1)
        piece.opacity = max(0, 1 - t / duration)
        piece.fill(
            Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: 1.5),
            with: .color(colors[i % colors.count])
        )
    }

    private static func hash(_ i: Int) -> Double {
        let x = sin(Double(i) * 91.3458 + 47.853) * 28461.1237
        return x - x.rounded(.down)
    }
}

// MARK: - Pulse rings

/// Concentric rings expanding outward — radar while scanning, urgency while
/// "pull now". Static single ring under Reduce Motion.
struct PulseRings: View {
    var color: Color
    var ringCount: Int = 3
    var period: Double = 2.4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            Circle().stroke(color.opacity(0.3), lineWidth: 2)
        } else {
            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    ForEach(0..<ringCount, id: \.self) { i in
                        let phase = ((t / period) + Double(i) / Double(ringCount))
                            .truncatingRemainder(dividingBy: 1)
                        Circle()
                            .stroke(color, lineWidth: 2)
                            .scaleEffect(0.45 + phase * 0.55)
                            .opacity((1 - phase) * 0.55)
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Staggered entrance

private struct StaggeredAppear: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 14)
            .onAppear {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)
                    .delay(Double(index) * 0.04)) {
                    shown = true
                }
            }
    }
}

extension View {
    /// Fade-and-rise entrance, delayed by position in a list/grid.
    func staggeredAppear(index: Int) -> some View {
        modifier(StaggeredAppear(index: index))
    }
}
