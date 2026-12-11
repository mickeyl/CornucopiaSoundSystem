import SwiftUI

/// A share of matching player calls as a bar with its number: how much of
/// what the tune wrote an instrument repeats.
struct SIDFitShareMeter: View {
    var share: Double
    /// What the share is of, for a reader who does not see the label
    /// beside the bar.
    var label: String
    var width: CGFloat = 120

    var body: some View {
        HStack(spacing: Design.Spacing.sm) {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.18))
                Capsule()
                    .fill(Self.color(of: share))
                    .frame(width: max(4, width * min(1, max(0, share))))
            }
            .frame(width: width, height: 6)
            Text(SIDSoundLabText.percent(share))
                .font(Design.Typography.value)
                .monospacedDigit()
                .frame(minWidth: 48, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(SIDSoundLabText.percent(share))
    }

    /// Green where an instrument can stand in for the sound, orange and red
    /// where the tune does something the instrument model cannot follow.
    static func color(of share: Double) -> Color {
        if share >= 0.95 { return .green }
        if share >= 0.8 { return .accentColor }
        if share >= 0.5 { return .orange }
        return .red
    }
}
