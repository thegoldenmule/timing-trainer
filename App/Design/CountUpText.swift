import SwiftUI

/// A number that rolls up to its value when it appears. Shows the final value
/// at once under Reduce Motion or when `animate` is false.
struct CountUpText: View {
    let value: Double
    var duration: Double = 0.9
    var animate: Bool = true
    var format: (Double) -> String = { OffsetText.string(ms: $0) }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        EmptyView()
            .modifier(CountUpModifier(value: shown, format: format))
            .onAppear {
                if animate && !reduceMotion {
                    shown = 0
                    withAnimation(.easeOut(duration: duration)) { shown = value }
                } else {
                    shown = value
                }
            }
            .onChange(of: value) { _, new in
                if reduceMotion { shown = new } else { withAnimation(.easeOut(duration: 0.3)) { shown = new } }
            }
    }
}

private struct CountUpModifier: ViewModifier, Animatable {
    var value: Double
    let format: (Double) -> String

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    func body(content: Content) -> some View {
        Text(format(value))
    }
}
