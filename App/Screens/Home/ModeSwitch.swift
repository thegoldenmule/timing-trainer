import SessionKit
import SwiftUI

/// Two-option capsule: STANDARD / FADING.
struct ModeSwitch: View {
    @Binding var mode: TestMode
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TestMode.allCases, id: \.self) { option in
                segment(option)
            }
        }
        .padding(4)
        .background(Capsule().fill(Palette.surface))
        .overlay(Capsule().strokeBorder(Palette.surfaceRaised, lineWidth: 1))
        .sensoryFeedback(.selection, trigger: mode)
    }

    private func segment(_ option: TestMode) -> some View {
        let selected = option == mode
        return Button {
            withAnimation(.pop) { mode = option }
        } label: {
            Text(option.title)
                .font(.system(size: 13, weight: .heavy))
                .tracking(2.4)
                .foregroundStyle(selected ? Palette.background : Palette.textSecondary)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .background {
                    if selected {
                        Capsule()
                            .fill(Palette.brandGradient)
                            .glow(Palette.teal, radius: 12, opacity: 0.4)
                            .matchedGeometryEffect(id: "selected", in: selection)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(option.accessibilityName)
    }
}

extension TestMode {
    var title: String {
        switch self {
        case .standard: "STANDARD"
        case .fading: "FADING"
        }
    }

    var accessibilityName: String {
        switch self {
        case .standard: "Standard test"
        case .fading: "Fading click test"
        }
    }
}

#Preview {
    StatefulPreview(TestMode.standard) { mode in
        ZStack {
            Palette.background.ignoresSafeArea()
            ModeSwitch(mode: mode)
        }
    }
}
