import PaulincheCore
import SwiftUI

/// The state of the chip's filter while no instrument's filter program owns
/// it.
struct SIDIdleFilterCard: View {
    @Bindable var model: PaulincheAppModel

    var body: some View {
        EditorCard(title: SIDStrings.text("Idle Filter")) {
            VStack(alignment: .leading, spacing: Design.Spacing.sm) {
                SIDFilterSettingEditor(setting: model.song.sidSettings.idleFilter) { continuous, mutate in
                    model.setSIDSongSettings(continuous: continuous) { mutate(&$0.idleFilter) }
                }
            }
            .frame(maxWidth: 360, alignment: .leading)

            Text(SIDStrings.text("The chip has one filter for all voices. These values apply to every routed voice until an instrument with a filter program is triggered."))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
