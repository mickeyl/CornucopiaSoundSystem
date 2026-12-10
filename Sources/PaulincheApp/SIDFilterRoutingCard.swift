import PaulincheCore
import SwiftUI

/// Whether the voice runs through the chip's filter. Separate from the filter
/// program: a voice can be routed and leave the filter values to the song or
/// to another instrument.
struct SIDFilterRoutingCard: View {
    var isRouted: Bool
    var edit: SIDInstrumentEdit

    var body: some View {
        EditorCard(title: SIDStrings.text("Filter Routing")) {
            Toggle(SIDStrings.text("Send this voice through the filter"), isOn: Binding(
                get: { isRouted },
                set: { isOn in edit { $0.filterRouted = isOn } }
            ))
            .toggleStyle(.checkbox)

            Text(SIDStrings.text("The chip has one filter. A routed voice hears whatever it is set to: the song's idle filter, or the program of the instrument that was triggered last."))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
