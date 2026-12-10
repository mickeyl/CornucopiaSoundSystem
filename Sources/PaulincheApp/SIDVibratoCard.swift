import PaulincheCore
import SwiftUI

struct SIDVibratoCard: View {
    var vibrato: SIDVibrato?
    var edit: SIDInstrumentEdit

    private static var seed: SIDVibrato { SIDVibrato(delayCalls: 12, halfPeriodCalls: 4, step: 12) }

    private var shown: SIDVibrato { vibrato ?? Self.seed }

    var body: some View {
        EditorCard(
            title: SIDStrings.text("Vibrato"),
            isOn: Binding(
                get: { vibrato != nil },
                set: { isOn in edit { $0.vibrato = isOn ? Self.seed : nil } }
            )
        ) {
            SIDRegisterRow(
                title: SIDStrings.text("Delay"),
                value: shown.delayCalls,
                range: SIDVibrato.delayRange,
                detail: SIDCallTime.text(calls: Double(shown.delayCalls))
            ) { value in
                edit(continuous: true) { $0.vibrato?.delayCalls = value }
            }

            SIDRegisterRow(
                title: SIDStrings.text("Half Period"),
                value: shown.halfPeriodCalls,
                range: SIDVibrato.halfPeriodRange,
                step: 2,
                detail: AppUnitFormatter.decimal(
                    SIDCallTime.callsPerSecond / Double(2 * shown.halfPeriodCalls),
                    fractionDigits: 1,
                    unit: "Hz"
                )
            ) { value in
                edit(continuous: true) { $0.vibrato?.halfPeriodCalls = value }
            }

            SIDRegisterRow(
                title: SIDStrings.text("Step"),
                value: shown.step,
                range: SIDVibrato.stepRange,
                detail: depthText
            ) { value in
                edit(continuous: true) { $0.vibrato?.step = value }
            }

            Text(SIDStrings.text("Delay and half period count player calls. The pitch moves by the step on every call and turns around after each half period."))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var depthText: String {
        let peakUnits = Double(shown.step * shown.halfPeriodCalls) / 2
        let cents = peakUnits * 100 / Double(SIDFrequencyTable.unitsPerSemitone)
        return "±" + AppUnitFormatter.decimal(cents, fractionDigits: 0, unit: SIDStrings.text("cents"))
    }
}
