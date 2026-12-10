import PaulincheCore
import SwiftUI

/// What the one chip of a SID song is and how the player drives it: model,
/// master volume and the hard restart around note triggers.
struct SIDChipSettingsCard: View {
    @Bindable var model: PaulincheAppModel

    private var settings: SIDSongSettings { model.song.sidSettings }

    var body: some View {
        EditorCard(title: SIDStrings.text("SID Chip")) {
            ParameterControlRow(title: SIDStrings.text("Model")) {
                Picker(SIDStrings.text("Model"), selection: Binding(
                    get: { settings.chipModel },
                    set: { chipModel in model.setSIDSongSettings { $0.chipModel = chipModel } }
                )) {
                    Text(verbatim: "6581").tag(SIDChipModel.mos6581)
                    Text(verbatim: "8580").tag(SIDChipModel.csg8580)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            Text(chipModelNote)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            SIDRegisterRow(
                title: SIDStrings.text("Master Volume"),
                value: settings.masterVolume,
                range: SIDSongSettings.masterVolumeRange
            ) { value in
                model.setSIDSongSettings(continuous: true) { $0.masterVolume = value }
            }
            .frame(maxWidth: 360)

            ParameterControlRow(title: SIDStrings.text("Hard Restart")) {
                Picker(SIDStrings.text("Hard Restart"), selection: Binding(
                    get: { settings.hardRestart },
                    set: { mode in model.setSIDSongSettings { $0.hardRestart = mode } }
                )) {
                    Text(SIDStrings.text("Off")).tag(SIDHardRestartMode.off)
                    Text(AppUnitFormatter.integer(SIDHardRestartMode.short300GapCycles, unit: SIDStrings.text("cycles")))
                        .tag(SIDHardRestartMode.short300)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            Text(SIDStrings.text("Hard restart resets a voice's envelope just before each new note, so fast attacks start reliably. Without it, notes can come in late or weak on a real chip."))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var chipModelNote: String {
        switch settings.chipModel {
            case .mos6581:
                SIDStrings.text("The original chip: darker, with a strong and uneven filter. Samples on channel 4 are loud.")
            case .csg8580:
                SIDStrings.text("The later chip: cleaner, with a wider and more even filter. Samples on channel 4 are very quiet.")
        }
    }
}
