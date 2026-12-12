import PaulincheCore
import SwiftUI

/// The way out of the sound lab: which sounds are chosen, how the list is
/// sorted, and the two commands that put the chosen sounds into a song.
/// A view of its own because it reads the open song, whose edits must not
/// redraw the list of sounds.
struct SIDSoundLabFooter: View {
    var model: PaulincheAppModel
    @Bindable var session: SIDSoundLabSession

    var body: some View {
        HStack(spacing: Design.Spacing.md) {
            Text(SIDSoundLabText.chosen(session))
                .foregroundStyle(.secondary)
            Button(SIDStrings.text("Choose All")) {
                session.chosenSounds = Set(session.allSoundIndices)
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
            // Prominent, but not the Return key: it replaces the open song.
            Button(SIDStrings.text("Open Sound Collection")) {
                model.openSIDSoundLabSong()
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.chosenSounds.isEmpty)
            .help(SIDStrings.text("Opens a new C64 song with the chosen sounds as instruments and one pattern for each."))
        }
        .controlSize(.small)
        .font(.caption)
    }
}
