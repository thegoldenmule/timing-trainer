import SwiftUI

/// A one-off confetti burst in the brand colors, for genuinely tight sessions
/// only. Drawn in a Canvas from a fixed seed; stops drawing after `duration`.
/// The caller must not show it under Reduce Motion.
struct ConfettiView: View {
    var particleCount = 120
    var duration: Double = 2.5

    @State private var start = Date()
    private let particles: [Particle]

    init(particleCount: Int = 120, duration: Double = 2.5) {
        self.particleCount = particleCount
        self.duration = duration
        var rng = SplitMix(seed: 0xC0FFEE)
        let colors = [Palette.purple, Palette.teal, Palette.green, Palette.greenSoft, Palette.amber]
        particles = (0..<particleCount).map { i in
            Particle(
                angle: -Double.pi / 2 + (rng.unit() - 0.5) * 1.9,
                speed: 420 + rng.unit() * 520,
                size: 5 + rng.unit() * 6,
                spin: (rng.unit() - 0.5) * 14,
                color: colors[i % colors.count],
                delay: rng.unit() * 0.15
            )
        }
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            let elapsed = timeline.date.timeIntervalSince(start)
            Canvas { context, size in
                guard elapsed < duration else { return }
                let origin = CGPoint(x: size.width / 2, y: size.height * 0.42)
                let gravity = 900.0
                for p in particles {
                    let t = elapsed - p.delay
                    guard t > 0 else { continue }
                    let px = origin.x + CGFloat(cos(p.angle) * p.speed * t * 0.75)
                    let py = origin.y + CGFloat(sin(p.angle) * p.speed * t + 0.5 * gravity * t * t)
                    let fade = max(0, min(1, (duration - elapsed) / 0.7))
                    var piece = context
                    piece.opacity = fade
                    piece.translateBy(x: px, y: py)
                    piece.rotate(by: .radians(p.spin * t))
                    let rect = CGRect(x: -p.size / 2, y: -p.size / 4, width: p.size, height: p.size / 2)
                    piece.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(p.color))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { start = Date() }
    }

    private struct Particle {
        let angle: Double
        let speed: Double
        let size: Double
        let spin: Double
        let color: Color
        let delay: Double
    }

    /// Tiny deterministic RNG so the burst looks the same every time.
    private struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        ConfettiView()
    }
}
