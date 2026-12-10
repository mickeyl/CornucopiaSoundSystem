import PaulincheCore
import SwiftUI

/// One step of a SID instrument's sequence as a row of the step table.
struct SIDStepSequenceRow: View {
    var index: Int
    var step: SIDStepSequence.Step
    var baseWaveform: SIDWaveformMask
    var isLoopStart: Bool
    var canRemove: Bool
    var edit: SIDInstrumentEdit

    private enum PitchKind: Hashable {
        case relative
        case absolute
    }

    var body: some View {
        GridRow {
            HStack(spacing: 2) {
                Text(String(format: "%02d", index + 1))
                    .font(Design.Typography.valueCompact)
                    .foregroundStyle(.secondary)
                Image(systemName: "repeat")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                    .opacity(isLoopStart ? 1 : 0)
                    .help(SIDStrings.text("The sequence loops back to this step."))
                    .accessibilityHidden(!isLoopStart)
            }

            HStack(spacing: Design.Spacing.xs) {
                Toggle(SIDStrings.text("Base"), isOn: Binding(
                    get: { step.waveform == nil },
                    set: { usesBase in mutate { $0.waveform = usesBase ? nil : baseWaveform } }
                ))
                .toggleStyle(.button)
                .controlSize(.small)
                .help(SIDStrings.text("Play the oscillator's waveform on this step."))

                SIDWaveformPicker(selection: step.waveform ?? baseWaveform) { waveform in
                    mutate { $0.waveform = waveform }
                }
                .opacity(step.waveform == nil ? 0.5 : 1)
            }

            flag(SIDStrings.text("Gate"), isOn: step.gate) { $0.gate = $1 }
            flag(SIDStrings.text("Ring"), isOn: step.ring) { $0.ring = $1 }
            flag(SIDStrings.text("Sync"), isOn: step.sync) { $0.sync = $1 }
            flag(SIDStrings.text("Test"), isOn: step.test) { $0.test = $1 }

            HStack(spacing: Design.Spacing.xs) {
                Picker(SIDStrings.text("Pitch"), selection: Binding(
                    get: { pitchKind },
                    set: { kind in mutate { $0.pitch = Self.converted($0.pitch, to: kind) } }
                )) {
                    Text(SIDStrings.text("Note +")).tag(PitchKind.relative)
                    Text(SIDStrings.text("Fixed")).tag(PitchKind.absolute)
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()

                Stepper(
                    value: Binding(get: { pitchValue }, set: { value in mutate { $0.pitch = pitch(value) } }),
                    in: pitchRange
                ) {
                    Text(pitchText)
                        .font(Design.Typography.valueCompact)
                        .frame(width: 34, alignment: .trailing)
                }
                .controlSize(.small)
            }

            Button {
                edit { instrument in
                    guard instrument.sequence.steps.count > 1 else { return }
                    instrument.sequence.steps.remove(at: index)
                    // Keeps the loop on the step it pointed at when an earlier one goes.
                    if let loopStart = instrument.sequence.loopStart, loopStart > index {
                        instrument.sequence.loopStart = loopStart - 1
                    }
                }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .disabled(!canRemove)
            .help(SIDStrings.text("Remove this step"))
            .accessibilityLabel(SIDStrings.text("Remove this step"))
        }
    }

    private func flag(
        _ title: String,
        isOn: Bool,
        set: @escaping (inout SIDStepSequence.Step, Bool) -> Void
    ) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: { value in mutate { set(&$0, value) } }))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel(title)
    }

    private func mutate(_ change: (inout SIDStepSequence.Step) -> Void) {
        edit { instrument in
            guard instrument.sequence.steps.indices.contains(index) else { return }
            change(&instrument.sequence.steps[index])
        }
    }

    private var pitchKind: PitchKind {
        switch step.pitch {
            case .relative: .relative
            case .absolute: .absolute
        }
    }

    private var pitchValue: Int {
        switch step.pitch {
            case let .relative(semitones): semitones
            case let .absolute(midiNote): midiNote
        }
    }

    private var pitchRange: ClosedRange<Int> {
        switch step.pitch {
            case .relative: SIDStepSequence.Step.relativeSemitoneRange
            case .absolute: SIDStepSequence.Step.absoluteMIDINoteRange
        }
    }

    private var pitchText: String {
        switch step.pitch {
            case let .relative(semitones):
                semitones > 0 ? "+\(semitones)" : "\(semitones)"
            case let .absolute(midiNote):
                Note(midiNote: midiNote)?.trackerName ?? "\(midiNote)"
        }
    }

    private func pitch(_ value: Int) -> SIDStepSequence.Step.Pitch {
        switch step.pitch {
            case .relative: .relative(semitones: value)
            case .absolute: .absolute(midiNote: value)
        }
    }

    /// Switching the kind starts from a neutral value: a fixed step from
    /// middle C, a relative one from the tracker note itself.
    private static func converted(_ pitch: SIDStepSequence.Step.Pitch, to kind: PitchKind) -> SIDStepSequence.Step.Pitch {
        switch (pitch, kind) {
            case (.relative, .relative), (.absolute, .absolute): pitch
            case (.relative, .absolute): .absolute(midiNote: Note(.c, octave: 4).midiNote)
            case (.absolute, .relative): .relative(semitones: 0)
        }
    }
}
