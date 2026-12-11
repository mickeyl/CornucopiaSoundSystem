import PaulincheCore
import SwiftUI

/// The tune of a sound lab session: what was recorded, how well all its
/// sounds together repeat it, what the import has to say about it, and the
/// whole tune next to the whole import.
struct SIDSoundLabHeader: View {
    @Bindable var model: PaulincheAppModel
    var session: SIDSoundLabSession
    @State private var song: Int
    @State private var seconds: Double

    init(model: PaulincheAppModel, session: SIDSoundLabSession) {
        self.model = model
        self.session = session
        _song = State(initialValue: session.imported.recording.song)
        _seconds = State(initialValue: session.seconds)
    }

    var body: some View {
        let imported = session.imported
        let score = imported.result.score
        VStack(alignment: .leading, spacing: Design.Spacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: Design.Spacing.md) {
                VStack(alignment: .leading, spacing: Design.Spacing.xs / 2) {
                    Text(imported.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    let credits = SIDSoundLabText.credits(of: imported)
                    if !credits.isEmpty {
                        Text(credits)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: Design.Spacing.md)
                recordingControls
            }
            Text(SIDSoundLabText.recordingSummary(of: session))
                .font(.caption)
                .foregroundStyle(.secondary)
            if let failure = model.sidSoundLabFailure {
                SIDSoundLabFailureLabel(text: failure)
            }

            HStack(spacing: Design.Spacing.xl) {
                labelled(SIDStrings.text("Voice Registers")) {
                    SIDFitShareMeter(share: score.voice.share, label: SIDStrings.text("Voice Registers"), width: 160)
                }
                labelled(SIDStrings.text("With the Filter")) {
                    SIDFitShareMeter(share: score.whole.share, label: SIDStrings.text("With the Filter"), width: 160)
                }
            }
            .help(SIDStrings.text("Share of the player calls in which the instruments wrote what the tune wrote, measured by playing the tune’s notes with them."))
            SIDFitPartsView(score: score)

            ForEach(Array(imported.result.remarks.enumerated()), id: \.offset) { _, remark in
                Label(SIDSoundLabText.remark(remark), systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SIDSoundLabTuneComparison(model: model, session: session)
        }
    }

    private var recordingControls: some View {
        HStack(spacing: Design.Spacing.sm) {
            if session.imported.recording.header.songCount > 1 {
                Picker(SIDStrings.text("Subtune"), selection: $song) {
                    ForEach(1...session.imported.recording.header.songCount, id: \.self) { number in
                        Text("\(number)").tag(number)
                    }
                }
                .fixedSize()
            }
            Picker(SIDStrings.text("Length"), selection: $seconds) {
                ForEach(SIDSoundLabSession.recordingLengths, id: \.self) { length in
                    Text(AppUnitFormatter.integer(Int(length), unit: "s")).tag(length)
                }
            }
            .fixedSize()
            Button(SIDStrings.text("Record Again")) {
                model.importSIDSounds(from: session.fileURL, song: song, seconds: seconds)
            }
            .disabled(model.isImportingSIDSounds)
        }
        .controlSize(.small)
        .font(.caption)
    }

    private func labelled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: Design.Spacing.sm) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }
}
