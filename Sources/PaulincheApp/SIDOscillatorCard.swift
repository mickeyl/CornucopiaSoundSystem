import PaulincheCore
import SwiftUI

struct SIDOscillatorCard: View {
    var instrument: SIDInstrument
    var edit: SIDInstrumentEdit

    var body: some View {
        EditorCard(title: SIDStrings.text("Oscillator")) {
            ParameterControlRow(title: SIDStrings.text("Waveform")) {
                SIDWaveformPicker(selection: instrument.baseWaveform, showsNames: true) { waveform in
                    edit { $0.baseWaveform = waveform }
                }
            }

            if let waveformWarning {
                Label(waveformWarning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SIDRegisterRow(
                title: SIDStrings.text("Pulse Width"),
                value: instrument.pulseWidth,
                range: SIDInstrument.pulseWidthRange,
                detail: AppUnitFormatter.decimal(
                    Double(instrument.pulseWidth) / Double(SIDInstrument.pulseWidthRange.upperBound + 1) * 100,
                    fractionDigits: 1,
                    unit: "%"
                )
            ) { value in
                edit(continuous: true) { $0.pulseWidth = value }
            }
            .disabled(!usesPulse)
            .opacity(usesPulse ? 1 : 0.35)

            if !usesPulse {
                Text(SIDStrings.text("Pulse width only matters while the pulse waveform plays."))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SIDRegisterRow(
                title: SIDStrings.text("Fine Tune"),
                value: instrument.fineTune,
                range: SIDInstrument.fineTuneRange,
                step: Self.fineTuneStep,
                detail: fineTuneText
            ) { value in
                edit(continuous: true) { $0.fineTune = value }
            }

            Text(SIDStrings.text("Tunes the instrument off the note. Two voices a few cents apart beat against each other."))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The frequency table has sixteen entries per semitone; a smaller
    /// move changes nothing a held note plays.
    private static var fineTuneStep: Int { 16 }

    private var fineTuneText: String {
        let cents = Double(abs(instrument.fineTune)) * 100 / Double(SIDFrequencyTable.unitsPerSemitone)
        let sign = instrument.fineTune > 0 ? "+" : instrument.fineTune < 0 ? "\u{2212}" : ""
        return sign + AppUnitFormatter.decimal(cents, fractionDigits: 0, unit: SIDStrings.text("cents"))
    }

    private var usesPulse: Bool {
        instrument.baseWaveform.contains(.pulse)
            || instrument.sequence.steps.contains { $0.waveform?.contains(.pulse) ?? false }
    }

    private var waveformWarning: String? {
        if instrument.baseWaveform.isEmpty {
            SIDStrings.text("Without a waveform, every step that names none stays silent.")
        } else if instrument.baseWaveform.combinesNoise {
            SIDStrings.text("Noise together with another waveform can silence the voice on a real chip.")
        } else {
            nil
        }
    }
}
