import PaulincheCore
import SwiftUI

struct SIDEnvelopeCard: View {
    var adsr: SIDADSR
    var edit: SIDInstrumentEdit

    var body: some View {
        EditorCard(title: SIDStrings.text("Envelope")) {
            SIDEnvelopeCurve(adsr: adsr)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                .frame(height: 44)
                .padding(.vertical, 2)
                .accessibilityHidden(true)

            SIDRegisterRow(
                title: SIDStrings.text("Attack"),
                value: adsr.attack,
                range: SIDADSR.range,
                detail: SIDCallTime.text(seconds: SIDADSR.nominalAttackSeconds(rate: adsr.attack))
            ) { value in
                edit(continuous: true) { $0.adsr.attack = value }
            }

            SIDRegisterRow(
                title: SIDStrings.text("Decay"),
                value: adsr.decay,
                range: SIDADSR.range,
                detail: SIDCallTime.text(seconds: SIDADSR.nominalDecayReleaseSeconds(rate: adsr.decay))
            ) { value in
                edit(continuous: true) { $0.adsr.decay = value }
            }

            SIDRegisterRow(
                title: SIDStrings.text("Sustain"),
                value: adsr.sustain,
                range: SIDADSR.range,
                detail: AppUnitFormatter.decimal(
                    Double(adsr.sustain) / Double(SIDADSR.range.upperBound) * 100,
                    fractionDigits: 0,
                    unit: "%"
                )
            ) { value in
                edit(continuous: true) { $0.adsr.sustain = value }
            }

            SIDRegisterRow(
                title: SIDStrings.text("Release"),
                value: adsr.release,
                range: SIDADSR.range,
                detail: SIDCallTime.text(seconds: SIDADSR.nominalDecayReleaseSeconds(rate: adsr.release))
            ) { value in
                edit(continuous: true) { $0.adsr.release = value }
            }
        }
    }
}
