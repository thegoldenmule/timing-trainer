import SwiftUI

/// The giant tempo number. Drag up/down to change it (1 bpm per 6 pt), with
/// VoiceOver adjustable actions.
struct TempoDial: View {
    @Binding var tempo: Int
    var range: ClosedRange<Int> = 30...300

    @AppStorage("tempoDialUsed") private var used = false
    @State private var dragStart: Int?

    private let pointsPerStep: CGFloat = 6

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "chevron.compact.up")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Palette.textSecondary.opacity(used ? 0 : 0.6))

            Text("\(tempo)")
                .font(.stat(140))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .brandGradientFill()
                .contentTransition(.numericText(value: Double(tempo)))
                .animation(.snappy(duration: 0.15), value: tempo)
                .glow(Palette.purple, radius: 24, opacity: 0.35)

            Eyebrow("BPM")

            Image(systemName: "chevron.compact.down")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Palette.textSecondary.opacity(used ? 0 : 0.6))
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(drag)
        .sensoryFeedback(.selection, trigger: tempo)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tempo")
        .accessibilityValue("\(tempo) beats per minute")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(tempo + 1)
            case .decrement: set(tempo - 1)
            @unknown default: break
            }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let start = dragStart ?? tempo
                if dragStart == nil { dragStart = start }
                // Faster drags move further: scale steps by speed.
                let speed = abs(value.velocity.height)
                let accel: CGFloat = speed > 1500 ? 2 : 1
                let steps = Int((-value.translation.height / pointsPerStep * accel).rounded())
                set(start + steps)
            }
            .onEnded { _ in
                dragStart = nil
                withAnimation(.easeOut(duration: 0.4)) { used = true }
            }
    }

    private func set(_ new: Int) {
        let clamped = min(max(new, range.lowerBound), range.upperBound)
        if clamped != tempo { tempo = clamped }
    }
}

#Preview {
    StatefulPreview(120) { tempo in
        ZStack {
            Palette.background.ignoresSafeArea()
            TempoDial(tempo: tempo)
        }
    }
}
