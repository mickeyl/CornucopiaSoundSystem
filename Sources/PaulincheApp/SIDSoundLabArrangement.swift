import PaulincheCore
import SwiftUI

struct SIDSoundLabArrangement: View {
    var model: PaulincheAppModel
    var session: SIDSoundLabSession

    var body: some View {
        HStack(spacing: Design.Spacing.md) {
            switch session.arrangement {
                case .preparing:
                    ProgressView().controlSize(.small)
                    Text(SIDStrings.text("Building editable patterns…"))
                case let .failed(reason):
                    SIDSoundLabFailureLabel(text: SIDStrings.text("Song import unavailable. \(reason)"))
                case let .ready(sketch, blocked):
                    VStack(alignment: .leading, spacing: Design.Spacing.xs) {
                        Text(SIDStrings.text("Entire recording · \(sketch.song.patterns.count) patterns · \(sketch.song.orders.count) orders · Speed \(sketch.song.speed)"))
                            .monospacedDigit()
                        Text(SIDStrings.text("Uses all detected sounds. Timing and pattern boundaries are reconstructed."))
                            .foregroundStyle(.secondary)
                        if sketch.approximatedSlides + sketch.omittedLegatos + sketch.omittedDigiTriggers > 0 {
                            Text(SIDStrings.text("Approximate slide rows: \(sketch.approximatedSlides) · Omitted legatos: \(sketch.omittedLegatos) · Omitted digi triggers: \(sketch.omittedDigiTriggers)"))
                                .foregroundStyle(.secondary)
                        }
                        if blocked {
                            Label(SIDStrings.text("C64 export blocked. See the target check for details."), systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Design.Spacing.sm)
                    Button(SIDStrings.text("Import Song (Experimental)")) {
                        model.openSIDSoundLabArrangement()
                    }
                    .keyboardShortcut("i", modifiers: [.command, .option, .shift])
                    .disabled(model.isImportingModule)
                    .help(SIDStrings.text("Opens the recorded interval as a new C64 song with editable patterns. Ignores the sound selection."))
            }
        }
        .font(.caption)
        .controlSize(.small)
    }
}
