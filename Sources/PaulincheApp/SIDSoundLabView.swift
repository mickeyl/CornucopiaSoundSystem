import PaulincheCore
import SwiftUI

/// The sound lab: the sounds of a recorded SID tune, each with the measure
/// of how well its instrument repeats it and both to listen to, and the
/// way from there into a song.
struct SIDSoundLabView: View {
    @Bindable var model: PaulincheAppModel

    var body: some View {
        Group {
            if let session = model.sidSoundLab {
                lab(session)
                    // A new recording starts with its own picker values.
                    .id(session.id)
            } else {
                emptyState
            }
        }
        .overlay {
            if model.isImportingSIDSounds {
                recordingOverlay
            }
        }
    }

    private func lab(_ session: SIDSoundLabSession) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SIDSoundLabHeader(model: model, session: session)
                .padding(Design.Spacing.lg)
            Divider()
            List {
                ForEach(session.orderedSounds, id: \.self) { index in
                    SIDSoundLabSoundRow(
                        session: session,
                        index: index,
                        previewState: model.instrumentPreviewState,
                        play: model.playSIDSoundLabAudition,
                        stop: model.stopInstrumentPreview
                    )
                }
            }
            .listStyle(.inset)
            Divider()
            footer(session)
                .padding(Design.Spacing.lg)
        }
    }

    private func footer(_ session: SIDSoundLabSession) -> some View {
        @Bindable var session = session
        return HStack(spacing: Design.Spacing.md) {
            Text(SIDSoundLabText.chosen(session))
                .foregroundStyle(.secondary)
            Button(SIDStrings.text("Choose All")) {
                session.chosenSounds = Set(session.sounds.indices)
            }
            Button(SIDStrings.text("Choose None")) {
                session.chosenSounds = []
            }
            Picker(SIDStrings.text("Sort"), selection: $session.order) {
                ForEach(SIDSoundLabSession.Order.allCases) { order in
                    Text(SIDSoundLabText.title(of: order)).tag(order)
                }
            }
            .fixedSize()
            Spacer(minLength: Design.Spacing.md)
            Button(SIDStrings.text("Add to Song")) {
                model.addSIDSoundLabInstrumentsToSong()
            }
            .disabled(session.chosenSounds.isEmpty || model.song.soundTarget != .commodoreSID)
            .help(SIDStrings.text("Adds the chosen sounds as instruments to the C64 song that is open."))
            Button(SIDStrings.text("Open as New C64 Song")) {
                model.openSIDSoundLabSong()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(session.chosenSounds.isEmpty)
            .help(SIDStrings.text("Opens a new C64 song with the chosen sounds as instruments and one pattern for each."))
        }
        .controlSize(.small)
        .font(.caption)
    }

    private var emptyState: some View {
        VStack(spacing: Design.Spacing.md) {
            Image(systemName: "waveform.badge.magnifyingglass")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text(SIDStrings.text("No Tune Recorded Yet"))
                .font(.headline)
            Text(SIDStrings.text("The lab records a SID file in the C64 emulator, fits instruments to its sounds and lets you hear each sound next to its instrument."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button(SIDStrings.text("Import Sounds from SID File…")) {
                model.importSIDSoundsWithPanel()
            }
            .disabled(model.isImportingSIDSounds)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Design.Spacing.xxl)
    }

    private var recordingOverlay: some View {
        VStack(spacing: Design.Spacing.md) {
            ProgressView()
            Text(model.statusMessage)
                .font(.callout)
                .multilineTextAlignment(.center)
        }
        .padding(Design.Spacing.xl)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Design.Radius.sheet))
    }
}
