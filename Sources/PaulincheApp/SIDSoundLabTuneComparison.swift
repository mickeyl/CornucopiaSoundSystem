import SwiftUI

/// The whole tune as recorded next to the whole import: all instruments
/// playing the tune's notes. Rendering both takes seconds, so it waits to
/// be asked for.
struct SIDSoundLabTuneComparison: View {
    @Bindable var model: PaulincheAppModel
    var session: SIDSoundLabSession

    var body: some View {
        switch session.tuneAudition {
            case .notRendered:
                Button(SIDStrings.text("Compare the Whole Tune")) {
                    Task { await session.prepareTuneAudition() }
                }
                .controlSize(.small)
                .help(SIDStrings.text("Renders the recording and the instruments playing the tune’s notes, to hear one next to the other."))
            case .rendering:
                HStack(spacing: Design.Spacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text(SIDStrings.text("Rendering the tune and the import…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case let .ready(audition):
                HStack(alignment: .top, spacing: Design.Spacing.lg) {
                    SIDSoundLabAuditionStrip(
                        title: SIDStrings.text("Whole tune, recording"),
                        sample: audition.recorded,
                        previewState: model.instrumentPreviewState,
                        waveformHeight: 40,
                        play: model.playSIDSoundLabAudition,
                        stop: model.stopInstrumentPreview
                    )
                    if let fitted = audition.fitted {
                        SIDSoundLabAuditionStrip(
                            title: SIDStrings.text("Whole tune, instruments"),
                            sample: fitted,
                            previewState: model.instrumentPreviewState,
                            waveformHeight: 40,
                            play: model.playSIDSoundLabAudition,
                            stop: model.stopInstrumentPreview
                        )
                    }
                }
            case .failed:
                Label(SIDStrings.text("The tune could not be rendered."), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
        }
    }
}
