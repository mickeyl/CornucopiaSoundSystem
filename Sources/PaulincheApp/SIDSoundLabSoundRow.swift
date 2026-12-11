import PaulincheCore
import SwiftUI

/// One imported sound in the lab: whether it goes into a song, how well the
/// instrument repeats it, and the tune's own example next to the
/// instrument playing the same note.
struct SIDSoundLabSoundRow: View {
    var session: SIDSoundLabSession
    var index: Int
    var previewState: InstrumentPreviewState
    var play: (SampleInstrument) -> Void
    var stop: () -> Void

    var body: some View {
        let sound = session.sounds[index]
        let audition = session.soundAuditions[index]
        VStack(alignment: .leading, spacing: Design.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Design.Spacing.md) {
                Toggle(isOn: isChosen) {
                    Text(sound.instrument.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                }
                .toggleStyle(.checkbox)
                Text(SIDSoundLabText.use(of: sound))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: Design.Spacing.md)
                SIDFitShareMeter(share: sound.score.voice.share, label: SIDStrings.text("Voice Registers"))
                    .help(SIDStrings.text("Share of the player calls in which the instrument wrote to its voice what the tune wrote. The filter is listed on its own."))
            }
            SIDFitPartsView(score: sound.score)
            ForEach(SIDSoundLabText.hints(of: sound), id: \.self) { hint in
                Label(hint, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if session.failedSounds.contains(index) {
                Label(SIDStrings.text("The sound could not be rendered."), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                SIDSoundLabAuditionPair(audition: audition, previewState: previewState, play: play, stop: stop)
            }
        }
        .padding(.vertical, Design.Spacing.sm)
        .task(id: index) {
            await session.prepareAudition(ofSound: index)
        }
    }

    private var isChosen: Binding<Bool> {
        Binding(
            get: { session.chosenSounds.contains(index) },
            set: { chosen in
                if chosen {
                    session.chosenSounds.insert(index)
                } else {
                    session.chosenSounds.remove(index)
                }
            }
        )
    }
}

struct SIDSoundLabAuditionPair: View {
    var audition: SIDSoundLabSession.Audition?
    var previewState: InstrumentPreviewState
    var play: (SampleInstrument) -> Void
    var stop: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Design.Spacing.lg) {
            SIDSoundLabAuditionStrip(title: SIDStrings.text("Recording"), sample: audition?.recorded,
                                     previewState: previewState, play: play, stop: stop)
            if audition == nil || audition?.fitted != nil {
                SIDSoundLabAuditionStrip(title: SIDStrings.text("Instrument"), sample: audition?.fitted,
                                         previewState: previewState, play: play, stop: stop)
            }
        }
    }
}
