import PaulincheCore
import SwiftUI

/// The step table of a SID instrument: what the voice's control register and
/// pitch do call by call after a trigger.
struct SIDStepSequenceCard: View {
    var instrument: SIDInstrument
    var edit: SIDInstrumentEdit

    private var sequence: SIDStepSequence { instrument.sequence }

    var body: some View {
        EditorCard(title: SIDStrings.text("Step Sequence")) {
            Grid(alignment: .leading, horizontalSpacing: Design.Spacing.md, verticalSpacing: Design.Spacing.xs) {
                GridRow {
                    header(SIDStrings.text("Step"))
                    header(SIDStrings.text("Waveform"))
                    header(SIDStrings.text("Gate"))
                    header(SIDStrings.text("Ring"))
                    header(SIDStrings.text("Sync"))
                    header(SIDStrings.text("Test"))
                    header(SIDStrings.text("Pitch"))
                    Color.clear.frame(width: 1, height: 1)
                }

                ForEach(Array(sequence.steps.enumerated()), id: \.offset) { index, step in
                    SIDStepSequenceRow(
                        index: index,
                        step: step,
                        baseWaveform: instrument.baseWaveform,
                        isLoopStart: sequence.loopStart == index,
                        canRemove: sequence.steps.count > 1,
                        edit: edit
                    )
                }
            }

            HStack(spacing: Design.Spacing.md) {
                Button(SIDStrings.text("Add Step"), systemImage: "plus") {
                    edit { instrument in
                        guard let last = instrument.sequence.steps.last else { return }
                        instrument.sequence.steps.append(last)
                    }
                }
                .controlSize(.small)
                .disabled(sequence.steps.count >= SIDStepSequence.stepCountRange.upperBound)

                Text(lengthText)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }

            Divider()

            HStack(alignment: .top, spacing: Design.Spacing.xl) {
                IntegerParameterRow(
                    title: SIDStrings.text("Step Length"),
                    value: sequence.callsPerStep,
                    range: SIDStepSequence.callsPerStepRange,
                    unit: SIDStrings.text("calls")
                ) { value in
                    edit { $0.sequence.callsPerStep = value }
                }
                .frame(maxWidth: 260)

                ParameterControlRow(title: SIDStrings.text("After the Last Step")) {
                    Picker(SIDStrings.text("After the Last Step"), selection: Binding(
                        get: { sequence.loopStart },
                        set: { loopStart in edit { $0.sequence.loopStart = loopStart } }
                    )) {
                        Text(SIDStrings.text("Hold the last step")).tag(Int?.none)
                        ForEach(sequence.steps.indices, id: \.self) { index in
                            Text(SIDStrings.text("Loop from step \(index + 1)")).tag(Int?.some(index))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                }
            }

            Text(SIDStrings.text("Gate applies while the note is held; a released note always plays with the gate off. Ring and sync take the voice before this one as their source: channel 3 for channel 1, 1 for 2, 2 for 3. A fixed pitch ignores the tracker note, as drum steps need. Test holds the oscillator at zero and wakes a noise generator that has gone silent, so the step after it starts from a known phase."))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
    }

    private var lengthText: String {
        let unit = sequence.steps.count == 1 ? SIDStrings.text("step") : SIDStrings.text("steps")
        let steps = AppUnitFormatter.integer(sequence.steps.count, unit: unit)
        let duration = SIDCallTime.text(calls: Double(sequence.steps.count * sequence.callsPerStep))
        return SIDStrings.text("\(steps), \(duration) in one pass")
    }
}
