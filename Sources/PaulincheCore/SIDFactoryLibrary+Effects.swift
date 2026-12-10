extension SIDFactoryLibrary {
    static var effects: [SIDInstrument] {
        [
            SIDInstrument(
                name: "Laser Zap",
                adsr: SIDADSR(attack: 0, decay: 6, sustain: 0, release: 6),
                baseWaveform: .sawtooth,
                sequence: .relative([24, 19, 14, 9, 4, 0, -5, -10, -15, -20])
            ),
            SIDInstrument(
                name: "Riser",
                adsr: SIDADSR(attack: 4, decay: 9, sustain: 12, release: 6),
                baseWaveform: .sawtooth,
                sequence: .relative(Array(0...15), callsPerStep: 3)
            ),
            SIDInstrument(
                name: "Coin",
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 0, release: 9),
                baseWaveform: .pulse,
                pulseWidth: 2048,
                sequence: .relative([0, 5], callsPerStep: 4)
            ),
            SIDInstrument(
                name: "Alarm",
                adsr: SIDADSR(attack: 0, decay: 0, sustain: 15, release: 0),
                baseWaveform: .pulse,
                pulseWidth: 1024,
                sequence: .relative([0, 5], loopStart: 0, callsPerStep: 4)
            ),
            SIDInstrument(
                name: "Explosion",
                adsr: SIDADSR(attack: 0, decay: 11, sustain: 0, release: 11),
                baseWaveform: .noise,
                sequence: SIDStepSequence(
                    steps: [90, 84, 78, 72, 66, 60, 56, 52].map { .fixed($0) },
                    callsPerStep: 3
                )
            ),
            SIDInstrument(
                name: "Wind",
                adsr: SIDADSR(attack: 8, decay: 10, sustain: 10, release: 10),
                baseWaveform: .noise,
                filterRouted: true,
                filterProgram: .sweep(from: SIDFilterSetting(cutoff: 300, resonance: 13, mode: .bandPass), to: 1600, speed: 10)
            ),
            // Ring and sync take the oscillator of the voice before this one:
            // what sounds depends on the note that voice plays.
            SIDInstrument(
                name: "Ring Bell",
                adsr: SIDADSR(attack: 0, decay: 10, sustain: 0, release: 10),
                baseWaveform: .triangle,
                sequence: SIDStepSequence(steps: [SIDStepSequence.Step(ring: true)])
            ),
            SIDInstrument(
                name: "Sync Lead",
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 10, release: 8),
                baseWaveform: .sawtooth,
                vibrato: SIDVibrato(delayCalls: 10, halfPeriodCalls: 8, step: 20),
                sequence: SIDStepSequence(steps: [SIDStepSequence.Step(sync: true)])
            ),
            // Modulators make no sound of their own: without a waveform and
            // with the gate off only the oscillator runs. They go on the
            // voice before a ring or sync instrument and set what it works on.
            SIDInstrument(
                name: "Silent Modulator",
                adsr: SIDADSR(attack: 0, decay: 0, sustain: 0, release: 0),
                baseWaveform: [],
                sequence: SIDStepSequence(steps: [SIDStepSequence.Step(gate: false)])
            ),
            SIDInstrument(
                name: "Silent Modulator Fifth",
                adsr: SIDADSR(attack: 0, decay: 0, sustain: 0, release: 0),
                baseWaveform: [],
                sequence: SIDStepSequence(steps: [SIDStepSequence.Step(gate: false, pitch: .relative(semitones: 7))])
            ),
            SIDInstrument(
                name: "Silent Modulator Sweep",
                adsr: SIDADSR(attack: 0, decay: 0, sustain: 0, release: 0),
                baseWaveform: [],
                vibrato: SIDVibrato(delayCalls: 0, halfPeriodCalls: 48, step: 32),
                sequence: SIDStepSequence(steps: [SIDStepSequence.Step(gate: false)])
            ),
        ]
    }
}
