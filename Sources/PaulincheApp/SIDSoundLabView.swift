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
                    // A new recording starts with its own picker values,
                    // and its rows ask for their renders anew.
                    .id(session.id)
            } else {
                emptyState
            }
        }
        .disabled(model.isImportingSIDSounds)
        .overlay {
            if model.isImportingSIDSounds {
                recordingOverlay
            }
        }
        // A whole tune must not play on behind a closed window.
        .onDisappear {
            model.stopSIDSoundLabAudition()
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
                        previewState: model.sidSoundLabPreviewState,
                        play: model.playSIDSoundLabAudition,
                        stop: model.stopSIDSoundLabAudition
                    )
                }
                ForEach(session.digiIndices, id: \.self) { index in
                    SIDSoundLabDigiRow(session: session, index: index, previewState: model.sidSoundLabPreviewState,
                                       play: model.playSIDSoundLabAudition, stop: model.stopSIDSoundLabAudition)
                }
            }
            .listStyle(.inset)
            Divider()
            SIDSoundLabArrangement(model: model, session: session)
                .padding(.horizontal, Design.Spacing.lg)
                .padding(.vertical, Design.Spacing.md)
                .task(id: session.id) { await session.prepareArrangement() }
            Divider()
            SIDSoundLabFooter(model: model, session: session)
                .padding(Design.Spacing.lg)
        }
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
            Button(SIDStrings.text("Import SID Sounds or Song…")) {
                model.importSIDSoundsWithPanel()
            }
            .disabled(model.isImportingSIDSounds)
            if let failure = model.sidSoundLabFailure {
                SIDSoundLabFailureLabel(text: failure)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Design.Spacing.xxl)
    }

    private var recordingOverlay: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor).opacity(0.82)
                .contentShape(Rectangle())
                .onTapGesture {}
            VStack(spacing: Design.Spacing.md) {
                ProgressView()
                    .controlSize(.large)
                let name = model.importingSIDSoundsFileName ?? ""
                Text(SIDStrings.text("Recording \(name) in the C64 emulator…"))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(SIDStrings.text("The recording is analyzed as soon as it finishes. The sounds appear here when the import is ready."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 420)
            .padding(Design.Spacing.xl)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Design.Radius.sheet))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
