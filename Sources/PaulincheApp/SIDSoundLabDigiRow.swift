import PaulincheCore
import SwiftUI

struct SIDSoundLabDigiRow: View {
    var session: SIDSoundLabSession
    var index: Int
    var previewState: InstrumentPreviewState
    var play: (SampleInstrument) -> Void
    var stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.sm) {
            if let digi = session.imported.result.digi {
                let sound = digi.sounds[index - session.sounds.count]
                Toggle(isOn: Binding(get: { session.chosenSounds.contains(index) }, set: {
                    if $0 { session.chosenSounds.insert(index) } else { session.chosenSounds.remove(index) }
                })) {
                    Text(sound.instrument.name).font(.body.weight(.medium))
                }
                .toggleStyle(.checkbox)
                Text(SIDStrings.text("Digi sample for channel 4. Converted to the sample player's fixed rate; not a bit-exact reconstruction."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if session.failedSounds.contains(index) {
                    Label(SIDStrings.text("The sound could not be rendered."), systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    SIDSoundLabAuditionPair(audition: session.soundAuditions[index], previewState: previewState, play: play, stop: stop)
                }
            }
        }
        .padding(.vertical, Design.Spacing.sm)
        .task(id: index) { await session.prepareAudition(ofSound: index) }
    }
}
