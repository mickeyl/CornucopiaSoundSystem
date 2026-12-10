extension SIDFactoryLibrary {
    /// Drums name fixed pitches, so they sound the same on every note, except
    /// the tom, which falls from the note it is played on.
    static var drums: [SIDInstrument] {
        [
            SIDInstrument(
                name: "Deep Kick",
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 0, release: 8),
                baseWaveform: .triangle,
                sequence: SIDStepSequence(steps: [
                    .fixed(60, .pulse), .fixed(52, .pulse), .fixed(46), .fixed(41), .fixed(36), .fixed(31),
                    .fixed(28, gate: false),
                ])
            ),
            SIDInstrument(
                name: "Hard Kick",
                adsr: SIDADSR(attack: 0, decay: 7, sustain: 0, release: 7),
                baseWaveform: .pulse,
                pulseWidth: 2048,
                sequence: SIDStepSequence(steps: [
                    .fixed(92, .noise), .fixed(53), .fixed(46), .fixed(40),
                    .fixed(36, .triangle, gate: false),
                ])
            ),
            SIDInstrument(
                name: "Tight Snare",
                adsr: SIDADSR(attack: 0, decay: 5, sustain: 0, release: 5),
                baseWaveform: .noise,
                sequence: SIDStepSequence(steps: [
                    .fixed(92), .fixed(59, .pulse), .fixed(91), .fixed(89, gate: false),
                ])
            ),
            SIDInstrument(
                name: "Fat Snare",
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 0, release: 8),
                baseWaveform: .noise,
                sequence: SIDStepSequence(steps: [
                    .fixed(90), .fixed(62, .triangle), .fixed(88), .fixed(55, .triangle), .fixed(86), .fixed(84),
                    .fixed(82, gate: false),
                ])
            ),
            SIDInstrument(
                name: "Closed Hat",
                adsr: SIDADSR(attack: 0, decay: 3, sustain: 0, release: 3),
                baseWaveform: .noise,
                sequence: SIDStepSequence(steps: [.fixed(94)])
            ),
            SIDInstrument(
                name: "Open Hat",
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 0, release: 8),
                baseWaveform: .noise,
                sequence: SIDStepSequence(steps: [.fixed(94)])
            ),
            SIDInstrument(
                name: "Tom",
                adsr: SIDADSR(attack: 0, decay: 7, sustain: 0, release: 7),
                baseWaveform: .triangle,
                sequence: SIDStepSequence(
                    steps: [.fixed(88, .noise), .offset(0), .offset(-2), .offset(-4), .offset(-6), .offset(-8)],
                    callsPerStep: 2
                )
            ),
            // Three bursts: the gate opens again before the release has run out.
            SIDInstrument(
                name: "Clap",
                adsr: SIDADSR(attack: 0, decay: 5, sustain: 0, release: 2),
                baseWaveform: .noise,
                sequence: SIDStepSequence(steps: [
                    .fixed(88), .fixed(88, gate: false), .fixed(86), .fixed(86, gate: false), .fixed(88),
                ])
            ),
            SIDInstrument(
                name: "Cowbell",
                adsr: SIDADSR(attack: 0, decay: 5, sustain: 0, release: 5),
                baseWaveform: .pulse,
                pulseWidth: 1000,
                sequence: SIDStepSequence(steps: [.fixed(80), .fixed(75)], loopStart: 0)
            ),
            SIDInstrument(
                name: "Rimshot",
                adsr: SIDADSR(attack: 0, decay: 2, sustain: 0, release: 2),
                baseWaveform: .pulse,
                pulseWidth: 700,
                sequence: SIDStepSequence(steps: [.fixed(94, .noise), .fixed(76), .fixed(76, gate: false)])
            ),
            // The test bit holds the oscillator at zero for the first call
            // while the envelope opens, so every hit starts at the same
            // phase and sounds the same.
            SIDInstrument(
                name: "Phase Kick",
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 0, release: 8),
                baseWaveform: .triangle,
                sequence: SIDStepSequence(steps: [
                    SIDStepSequence.Step(test: true, pitch: .absolute(midiNote: 55)),
                    .fixed(55), .fixed(48), .fixed(43), .fixed(38), .fixed(33),
                    .fixed(30, gate: false),
                ])
            ),
        ]
    }
}
