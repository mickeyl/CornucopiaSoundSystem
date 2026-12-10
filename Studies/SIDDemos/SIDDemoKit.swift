import Foundation

/// Shared pieces of the SID demo generators: note numbers, the drum kit every
/// demo plays on its third voice, and the effect commands by name.
enum N {
    static func midi(_ pitchClass: Int, _ octave: Int) -> Int { (octave + 1) * 12 + pitchClass }
    static func c(_ octave: Int) -> Int { midi(0, octave) }
    static func d(_ octave: Int) -> Int { midi(2, octave) }
    static func e(_ octave: Int) -> Int { midi(4, octave) }
    static func f(_ octave: Int) -> Int { midi(5, octave) }
    static func fs(_ octave: Int) -> Int { midi(6, octave) }
    static func g(_ octave: Int) -> Int { midi(7, octave) }
    static func a(_ octave: Int) -> Int { midi(9, octave) }
    static func bb(_ octave: Int) -> Int { midi(10, octave) }
    static func b(_ octave: Int) -> Int { midi(11, octave) }
}

enum FX {
    static func arpeggio(_ first: Int, _ second: Int) -> EffectCommand {
        EffectCommand(code: "0", argument: UInt8(first << 4 | second))
    }
    static func slideUp(_ rate: UInt8) -> EffectCommand { EffectCommand(code: "1", argument: rate) }
    static func slideDown(_ rate: UInt8) -> EffectCommand { EffectCommand(code: "2", argument: rate) }
    static func portamento(_ rate: UInt8 = 0) -> EffectCommand { EffectCommand(code: "3", argument: rate) }
    static func vibrato(_ speed: Int = 0, _ depth: Int = 0) -> EffectCommand {
        EffectCommand(code: "4", argument: UInt8(speed << 4 | depth))
    }
    static func jump(toOrder order: Int) -> EffectCommand { EffectCommand(code: "B", argument: UInt8(order)) }
    static func cut(_ call: Int) -> EffectCommand { EffectCommand(code: "E", argument: UInt8(0xC0 | call)) }
    static func delay(_ call: Int) -> EffectCommand { EffectCommand(code: "E", argument: UInt8(0xD0 | call)) }
    static func speed(_ calls: Int) -> EffectCommand { EffectCommand(code: "F", argument: UInt8(calls)) }
    static let noteOff = EffectCommand(code: EffectCommand.nativeNoteOffCode)
    static let legato = EffectCommand.legato()
}

extension Pattern {
    /// Song-flow effects go on the sample voice, which the demos of the
    /// chip's three voices leave without notes.
    mutating func flow(_ row: Int, _ effect: EffectCommand) {
        put(row, SIDVoiceLayout.sampleVoiceChannel, effect: effect)
    }
}

/// Drums as SID instruments: a few calls of noise and fixed pitches each, so
/// they sound the same on whatever note the pattern gives them.
enum SIDDemoDrums {
    private static func fixed(_ waveform: SIDWaveformMask, _ midiNote: Int, gate: Bool = true) -> SIDStepSequence.Step {
        SIDStepSequence.Step(waveform: waveform, gate: gate, pitch: .absolute(midiNote: midiNote))
    }

    static func kick(_ ids: inout DemoIDs) -> SIDInstrument {
        SIDInstrument(
            id: ids.next(), name: "Kick", color: .red,
            adsr: SIDADSR(attack: 0, decay: 8, sustain: 0, release: 6),
            sequence: SIDStepSequence(steps: [
                fixed(.noise, 96), fixed(.triangle, 55), fixed(.triangle, 48), fixed(.triangle, 43),
                fixed(.triangle, 38), fixed(.triangle, 34), fixed(.triangle, 31, gate: false),
            ])
        )
    }

    static func snare(_ ids: inout DemoIDs) -> SIDInstrument {
        SIDInstrument(
            id: ids.next(), name: "Snare", color: .orange,
            adsr: SIDADSR(attack: 0, decay: 7, sustain: 0, release: 7),
            sequence: SIDStepSequence(steps: [
                fixed(.noise, 100), fixed(.triangle, 62), fixed(.triangle, 57), fixed(.noise, 98),
                fixed(.noise, 94), fixed(.noise, 90, gate: false),
            ])
        )
    }

    static func hat(_ ids: inout DemoIDs) -> SIDInstrument {
        SIDInstrument(
            id: ids.next(), name: "Hat", color: .amber,
            adsr: SIDADSR(attack: 0, decay: 3, sustain: 0, release: 3),
            sequence: SIDStepSequence(steps: [fixed(.noise, 104), fixed(.noise, 104, gate: false)])
        )
    }

    /// Follows its note, unlike the others: a short fall from a fourth above.
    static func tom(_ ids: inout DemoIDs) -> SIDInstrument {
        SIDInstrument(
            id: ids.next(), name: "Tom", color: .pink,
            adsr: SIDADSR(attack: 0, decay: 8, sustain: 0, release: 7),
            sequence: SIDStepSequence(steps: [
                SIDStepSequence.Step(waveform: .noise, pitch: .absolute(midiNote: 92)),
                SIDStepSequence.Step(waveform: .triangle, pitch: .relative(semitones: 5)),
                SIDStepSequence.Step(waveform: .triangle, pitch: .relative(semitones: 2)),
                SIDStepSequence.Step(waveform: .triangle),
                SIDStepSequence.Step(waveform: .triangle, pitch: .relative(semitones: -2)),
                SIDStepSequence.Step(waveform: .triangle, gate: false, pitch: .relative(semitones: -4)),
            ])
        )
    }
}
