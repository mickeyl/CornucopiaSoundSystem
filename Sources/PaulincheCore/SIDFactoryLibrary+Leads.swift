extension SIDFactoryLibrary {
    static var leads: [SIDInstrument] {
        [
            SIDInstrument(
                name: "Wide Pulse Lead",
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 11, release: 9),
                baseWaveform: .pulse,
                pulseWidth: 1200,
                pulseWidthProgram: SIDPulseWidthProgram(minimum: 600, maximum: 2400, speed: 40),
                vibrato: SIDVibrato(delayCalls: 16, halfPeriodCalls: 6, step: 14)
            ),
            SIDInstrument(
                name: "Saw Lead",
                adsr: SIDADSR(attack: 1, decay: 9, sustain: 10, release: 8),
                baseWaveform: .sawtooth,
                vibrato: SIDVibrato(delayCalls: 12, halfPeriodCalls: 6, step: 12)
            ),
            SIDInstrument(
                name: "Triangle Flute",
                adsr: SIDADSR(attack: 3, decay: 8, sustain: 12, release: 8),
                baseWaveform: .triangle,
                vibrato: SIDVibrato(delayCalls: 20, halfPeriodCalls: 8, step: 8)
            ),
            // One call an octave up gives the attack its chirp.
            SIDInstrument(
                name: "Octave Blip Lead",
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 9, release: 8),
                baseWaveform: .pulse,
                pulseWidth: 1700,
                vibrato: SIDVibrato(delayCalls: 18, halfPeriodCalls: 6, step: 10),
                sequence: .relative([12, 0])
            ),
            SIDInstrument(
                name: "Thin Reed",
                adsr: SIDADSR(attack: 2, decay: 8, sustain: 11, release: 7),
                baseWaveform: .pulse,
                pulseWidth: 300,
                vibrato: SIDVibrato(delayCalls: 18, halfPeriodCalls: 6, step: 10)
            ),
            SIDInstrument(
                name: "Band-Pass Lead",
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 10, release: 8),
                baseWaveform: .sawtooth,
                vibrato: SIDVibrato(delayCalls: 14, halfPeriodCalls: 6, step: 12),
                filterRouted: true,
                filterProgram: SIDFilterProgram(
                    start: SIDFilterSetting(cutoff: 900, resonance: 12, mode: .bandPass),
                    sweep: SIDFilterProgram.Sweep(target: 1500, speed: 24)
                )
            ),
            // A square that stays a square: only odd harmonics. Triangle and
            // pulse combined would be the other hollow sound, but a 6581
            // plays that some 10 dB below its neighbours.
            SIDInstrument(
                name: "Hollow Lead",
                adsr: SIDADSR(attack: 1, decay: 9, sustain: 12, release: 8),
                baseWaveform: .pulse,
                pulseWidth: 2048,
                vibrato: SIDVibrato(delayCalls: 16, halfPeriodCalls: 8, step: 8)
            ),
        ]
    }
}
