extension SIDFactoryLibrary {
    static var pads: [SIDInstrument] {
        [
            SIDInstrument(
                name: "PWM Strings",
                adsr: SIDADSR(attack: 8, decay: 10, sustain: 12, release: 10),
                baseWaveform: .pulse,
                pulseWidth: 2048,
                pulseTable: .triangle(from: 2048, minimum: 700, maximum: 3400, speed: 12),
                vibrato: SIDVibrato(delayCalls: 30, halfPeriodCalls: 8, step: 6)
            ),
            SIDInstrument(
                name: "Slow Saw Pad",
                adsr: SIDADSR(attack: 9, decay: 10, sustain: 11, release: 10),
                baseWaveform: .sawtooth,
                filterRouted: true,
                filterProgram: .sweep(from: SIDFilterSetting(cutoff: 500, resonance: 4, mode: .lowPass), to: 1300, speed: 6)
            ),
            SIDInstrument(
                name: "Triangle Choir",
                adsr: SIDADSR(attack: 9, decay: 9, sustain: 13, release: 10),
                baseWaveform: .triangle,
                vibrato: SIDVibrato(halfPeriodCalls: 10, step: 5)
            ),
            SIDInstrument(
                name: "Thin Glass Pad",
                adsr: SIDADSR(attack: 7, decay: 11, sustain: 10, release: 11),
                baseWaveform: .pulse,
                pulseWidth: 3600,
                pulseTable: .triangle(from: 3600, minimum: 3000, maximum: 3900, speed: 6),
                filterRouted: true,
                filterProgram: SIDFilterProgram(start: SIDFilterSetting(cutoff: 600, resonance: 6, mode: .highPass))
            ),
            SIDInstrument(
                name: "Fifth Pad",
                adsr: SIDADSR(attack: 8, decay: 10, sustain: 11, release: 10),
                baseWaveform: .pulse,
                pulseWidth: 2048,
                pulseTable: .triangle(from: 2048, minimum: 1200, maximum: 2900, speed: 10),
                sequence: .relative([0, 7], loopStart: 0)
            ),
            // Opens over about four seconds however many notes that takes,
            // then stays open.
            SIDInstrument(
                name: "Long Opening Pad",
                adsr: SIDADSR(attack: 7, decay: 10, sustain: 12, release: 10),
                baseWaveform: .sawtooth,
                filterRouted: true,
                filterProgram: SIDFilterProgram(
                    start: SIDFilterSetting(cutoff: 180, resonance: 7, mode: .lowPass),
                    table: SIDFilterTable(segments: [.move(delta: 8, calls: 200)], continuesAcrossNotes: true)
                )
            ),
        ]
    }
}
