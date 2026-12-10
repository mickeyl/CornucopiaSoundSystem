import PaulincheCore
import SwiftUI

/// How the pulse width moves after a trigger.
struct SIDPulseTableCard: View {
    var instrument: SIDInstrument
    var edit: SIDInstrumentEdit

    /// Shown while the block is off, so its rows have values to draw.
    private var shownTable: SIDPulseTable {
        instrument.pulseTable ?? Self.seed(around: instrument.pulseWidth)
    }

    var body: some View {
        EditorCard(
            title: SIDStrings.text("Pulse Table"),
            isOn: Binding(
                get: { instrument.pulseTable != nil },
                set: { isOn in edit { $0.pulseTable = isOn ? Self.seed(around: $0.pulseWidth) : nil } }
            )
        ) {
            SIDModulationTableEditor<SIDPulseWidthTarget, SIDIntegerField>(
                table: shownTable,
                start: instrument.pulseWidth,
                seed: instrument.pulseWidth,
                edit: { mutate in
                    edit {
                        guard var table = $0.pulseTable else { return }
                        mutate(&table)
                        $0.pulseTable = table
                    }
                },
                setEditor: { width, change in
                    SIDIntegerField(
                        title: SIDStrings.text("Pulse Width"),
                        value: width,
                        range: SIDInstrument.pulseWidthRange,
                        onChange: change
                    )
                }
            )

            Menu(SIDStrings.text("Start From")) {
                Button(SIDStrings.text("Triangle Sweep")) {
                    edit { $0.pulseTable = Self.seed(around: $0.pulseWidth) }
                }
                Button(SIDStrings.text("Sweep Up, Then Hold")) {
                    edit { $0.pulseTable = SIDPulseTable(segments: [.move(delta: 24, calls: 40)]) }
                }
                Button(SIDStrings.text("Endless Rise")) {
                    edit { $0.pulseTable = SIDPulseTable(segments: [.move(delta: 32, calls: 128)], loopStart: 0) }
                }
            }
            .controlSize(.small)
            .fixedSize()

            Text(SIDStrings.text("The width starts at the oscillator’s pulse width. A segment adds to it on every call it lasts or sets it in one call. Past either end of the range the width wraps around."))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private static func seed(around pulseWidth: Int) -> SIDPulseTable {
        .triangle(
            from: pulseWidth,
            minimum: max(SIDInstrument.pulseWidthRange.lowerBound, pulseWidth - 1_024),
            maximum: min(SIDInstrument.pulseWidthRange.upperBound, pulseWidth + 1_024),
            speed: 32
        )
    }
}
