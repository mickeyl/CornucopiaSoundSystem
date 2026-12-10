extension SIDFactoryLibrary {
    static var basses: [SIDInstrument] {
        [
            SIDInstrument(
                name: "Filter Bass",
                adsr: SIDADSR(attack: 0, decay: 7, sustain: 8, release: 4),
                baseWaveform: .pulse,
                pulseWidth: 1500,
                filterRouted: true,
                filterProgram: .sweep(from: SIDFilterSetting(cutoff: 1100, resonance: 9, mode: .lowPass), to: 320, speed: 60)
            ),
            SIDInstrument(
                name: "Resonant Saw Bass",
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 9, release: 5),
                baseWaveform: .sawtooth,
                filterRouted: true,
                filterProgram: .sweep(from: SIDFilterSetting(cutoff: 1400, resonance: 14, mode: .lowPass), to: 300, speed: 80)
            ),
            SIDInstrument(
                name: "Opening Bass",
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 11, release: 5),
                baseWaveform: .sawtooth,
                filterRouted: true,
                filterProgram: .sweep(from: SIDFilterSetting(cutoff: 300, resonance: 10, mode: .lowPass), to: 1400, speed: 40)
            ),
            SIDInstrument(
                name: "Pulse Bass",
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 8, release: 5),
                baseWaveform: .pulse,
                pulseWidth: 1024,
                pulseTable: .triangle(from: 1024, minimum: 800, maximum: 1800, speed: 24)
            ),
            SIDInstrument(
                name: "Sub Triangle",
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 12, release: 6),
                baseWaveform: .triangle
            ),
            SIDInstrument(
                name: "Pluck Bass",
                adsr: SIDADSR(attack: 0, decay: 6, sustain: 3, release: 4),
                baseWaveform: .pulse,
                pulseWidth: 600,
                sequence: .relative([12, 0])
            ),
            // A call of noise in front of the tone is the slap.
            SIDInstrument(
                name: "Slap Bass",
                adsr: SIDADSR(attack: 0, decay: 7, sustain: 6, release: 4),
                baseWaveform: .pulse,
                pulseWidth: 900,
                sequence: SIDStepSequence(steps: [.fixed(90, .noise), .offset(0)])
            ),
            SIDInstrument(
                name: "Wobble Bass",
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 12, release: 5),
                baseWaveform: .sawtooth,
                filterRouted: true,
                filterProgram: SIDFilterProgram(
                    start: SIDFilterSetting(cutoff: 260, resonance: 12, mode: .lowPass),
                    table: SIDFilterTable(
                        segments: [.move(delta: 70, calls: 12), .move(delta: -70, calls: 12)],
                        loopStart: 0,
                        continuesAcrossNotes: true
                    )
                )
            ),
        ]
    }
}
