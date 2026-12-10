extension SIDFactoryLibrary {
    static var keys: [SIDInstrument] {
        [
            SIDInstrument(
                name: "Pulse Pluck",
                adsr: SIDADSR(attack: 0, decay: 6, sustain: 0, release: 6),
                baseWaveform: .pulse,
                pulseWidth: 1800,
                pulseTable: .triangle(from: 1800, minimum: 1000, maximum: 2600, speed: 80)
            ),
            SIDInstrument(
                name: "Glass Bell",
                adsr: SIDADSR(attack: 0, decay: 10, sustain: 0, release: 10),
                baseWaveform: .triangle,
                sequence: .relative([19, 12, 0])
            ),
            SIDInstrument(
                name: "Clavinet",
                adsr: SIDADSR(attack: 0, decay: 5, sustain: 2, release: 3),
                baseWaveform: .pulse,
                pulseWidth: 400,
                sequence: SIDStepSequence(steps: [.offset(0, .sawtooth), .offset(0)])
            ),
            SIDInstrument(
                name: "Harpsichord",
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 0, release: 7),
                baseWaveform: .pulse,
                pulseWidth: 250,
                sequence: SIDStepSequence(steps: [.offset(12, .sawtooth), .offset(0, .sawtooth), .offset(0)])
            ),
            SIDInstrument(
                name: "Marimba",
                adsr: SIDADSR(attack: 0, decay: 5, sustain: 0, release: 5),
                baseWaveform: .triangle,
                sequence: SIDStepSequence(steps: [.offset(12, .pulse), .offset(0)])
            ),
            // Alternating octaves on every call read as two drawbars.
            SIDInstrument(
                name: "Octave Organ",
                adsr: SIDADSR(attack: 0, decay: 0, sustain: 15, release: 2),
                baseWaveform: .pulse,
                pulseWidth: 2048,
                sequence: .relative([0, 12], loopStart: 0)
            ),
            // The filter changes its kind while the note decays.
            SIDInstrument(
                name: "Vowel Keys",
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 4, release: 7),
                baseWaveform: .pulse,
                pulseWidth: 1400,
                filterRouted: true,
                filterProgram: SIDFilterProgram(
                    start: SIDFilterSetting(cutoff: 1500, resonance: 10, mode: .lowPass),
                    table: SIDFilterTable(segments: [
                        .move(delta: -110, calls: 6),
                        .set(SIDFilterSetting(cutoff: 900, resonance: 13, mode: .bandPass)),
                        .move(delta: -35, calls: 10),
                    ])
                )
            ),
        ]
    }
}
