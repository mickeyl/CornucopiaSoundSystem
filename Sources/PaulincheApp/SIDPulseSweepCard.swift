import PaulincheCore
import SwiftUI

struct SIDPulseSweepCard: View {
    var instrument: SIDInstrument
    var edit: SIDInstrumentEdit

    /// Shown while the block is off, so its rows have values to draw.
    private var shownProgram: SIDPulseWidthProgram {
        instrument.pulseWidthProgram ?? Self.seed(around: instrument.pulseWidth)
    }

    var body: some View {
        EditorCard(
            title: SIDStrings.text("Pulse Sweep"),
            isOn: Binding(
                get: { instrument.pulseWidthProgram != nil },
                set: { isOn in
                    edit { $0.pulseWidthProgram = isOn ? Self.seed(around: $0.pulseWidth) : nil }
                }
            )
        ) {
            SIDRegisterRow(
                title: SIDStrings.text("Lowest Width"),
                value: shownProgram.minimum,
                range: SIDInstrument.pulseWidthRange.lowerBound...instrument.pulseWidth
            ) { value in
                edit(continuous: true) { $0.pulseWidthProgram?.minimum = value }
            }

            SIDRegisterRow(
                title: SIDStrings.text("Highest Width"),
                value: shownProgram.maximum,
                range: instrument.pulseWidth...SIDInstrument.pulseWidthRange.upperBound
            ) { value in
                edit(continuous: true) { $0.pulseWidthProgram?.maximum = value }
            }

            SIDRegisterRow(
                title: SIDStrings.text("Speed"),
                value: shownProgram.speed,
                range: SIDPulseWidthProgram.speedRange,
                detail: cycleText
            ) { value in
                edit(continuous: true) { $0.pulseWidthProgram?.speed = value }
            }

            Text(SIDStrings.text("The width starts at the oscillator's pulse width, moves up first and turns around at each bound."))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var cycleText: String? {
        let span = shownProgram.maximum - shownProgram.minimum
        guard span > 0 else { return nil }
        let calls = (2 * Double(span) / Double(shownProgram.speed)).rounded(.up)
        return SIDStrings.text("\(SIDCallTime.text(calls: calls)) per cycle")
    }

    private static func seed(around pulseWidth: Int) -> SIDPulseWidthProgram {
        SIDPulseWidthProgram(minimum: pulseWidth - 1_024, maximum: pulseWidth + 1_024, speed: 24)
    }
}
