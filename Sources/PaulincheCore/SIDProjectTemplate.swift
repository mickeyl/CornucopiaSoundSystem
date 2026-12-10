/// What a new SID project starts with: the four channels and a handful of
/// chip instruments that show what an instrument program can do. It is
/// enough to write a tune at once; the factory library is a separate matter.
public enum SIDProjectTemplate {
    public static func song() -> PaulincheSong {
        PaulincheSong(
            instruments: starterInstruments().map(Instrument.sid),
            soundTarget: .commodoreSID
        )
    }

    public static func starterInstruments() -> [SIDInstrument] {
        [pulseLead, sawBass, majorArpeggio, kick, snare, hat]
    }

    private static var pulseLead: SIDInstrument {
        SIDInstrument(
            name: "Pulse Lead",
            adsr: SIDADSR(attack: 0, decay: 9, sustain: 10, release: 9),
            baseWaveform: .pulse,
            pulseWidth: 2048,
            pulseWidthProgram: SIDPulseWidthProgram(minimum: 1024, maximum: 3072, speed: 32),
            vibrato: SIDVibrato(delayCalls: 14, halfPeriodCalls: 6, step: 12)
        )
    }

    private static var sawBass: SIDInstrument {
        SIDInstrument(
            name: "Saw Bass",
            adsr: SIDADSR(attack: 0, decay: 8, sustain: 9, release: 5),
            baseWaveform: .sawtooth,
            filterRouted: true,
            filterProgram: SIDFilterProgram(
                start: SIDFilterSetting(cutoff: 1100, resonance: 9, mode: .lowPass),
                sweep: SIDFilterProgram.Sweep(target: 260, speed: 48)
            )
        )
    }

    private static var majorArpeggio: SIDInstrument {
        SIDInstrument(
            name: "Major Arp",
            adsr: SIDADSR(attack: 0, decay: 8, sustain: 8, release: 8),
            baseWaveform: .pulse,
            pulseWidth: 1536,
            sequence: SIDStepSequence(
                steps: [0, 4, 7].map { SIDStepSequence.Step(pitch: .relative(semitones: $0)) },
                loopStart: 0,
                callsPerStep: 2
            )
        )
    }

    /// A noise click, then a pulse falling through fixed notes.
    private static var kick: SIDInstrument {
        SIDInstrument(
            name: "Kick",
            adsr: SIDADSR(attack: 0, decay: 8, sustain: 0, release: 8),
            baseWaveform: .pulse,
            pulseWidth: 2048,
            sequence: SIDStepSequence(steps: [
                SIDStepSequence.Step(waveform: .noise, pitch: .absolute(midiNote: 96)),
                SIDStepSequence.Step(pitch: .absolute(midiNote: 50)),
                SIDStepSequence.Step(pitch: .absolute(midiNote: 45)),
                SIDStepSequence.Step(pitch: .absolute(midiNote: 41)),
                SIDStepSequence.Step(pitch: .absolute(midiNote: 38)),
                SIDStepSequence.Step(waveform: .triangle, gate: false, pitch: .absolute(midiNote: 36)),
            ])
        )
    }

    private static var snare: SIDInstrument {
        SIDInstrument(
            name: "Snare",
            adsr: SIDADSR(attack: 0, decay: 6, sustain: 0, release: 6),
            baseWaveform: .noise,
            sequence: SIDStepSequence(steps: [
                SIDStepSequence.Step(pitch: .absolute(midiNote: 100)),
                SIDStepSequence.Step(waveform: .pulse, pitch: .absolute(midiNote: 57)),
                SIDStepSequence.Step(pitch: .absolute(midiNote: 99)),
                SIDStepSequence.Step(gate: false, pitch: .absolute(midiNote: 97)),
            ])
        )
    }

    private static var hat: SIDInstrument {
        SIDInstrument(
            name: "Hat",
            adsr: SIDADSR(attack: 0, decay: 3, sustain: 0, release: 3),
            baseWaveform: .noise,
            sequence: SIDStepSequence(steps: [SIDStepSequence.Step(pitch: .absolute(midiNote: 104))])
        )
    }
}
