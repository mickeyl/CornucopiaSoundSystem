import PaulincheCore
import SwiftUI

/// The parts of a fit score side by side, so a low share says where it was
/// lost: in the waveform program, the envelope, the pitch, the pulse width
/// or the filter.
struct SIDFitPartsView: View {
    var score: SIDFitScore

    var body: some View {
        HStack(spacing: Design.Spacing.md) {
            part(SIDStrings.text("Control"), score.control)
            part(SIDStrings.text("Envelope"), score.envelope)
            part(SIDStrings.text("Pitch"), score.pitch)
            part(SIDStrings.text("Pulse Width"), score.pulseWidth)
            part(SIDStrings.text("Filter"), score.filter)
        }
        .font(.caption)
    }

    private func part(_ title: String, _ part: SIDFitScore.Part) -> some View {
        HStack(spacing: Design.Spacing.xs) {
            Text(title)
                .foregroundStyle(.secondary)
            Text(SIDSoundLabText.percent(of: part))
                .monospacedDigit()
                .foregroundStyle(part.compared == 0 ? AnyShapeStyle(.tertiary) : AnyShapeStyle(SIDFitShareMeter.color(of: part.share)))
        }
        .accessibilityElement(children: .combine)
    }
}
