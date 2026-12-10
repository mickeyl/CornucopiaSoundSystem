extension SIDFactoryLibrary {
    /// One voice that plays a chord by stepping through its notes.
    static var chords: [SIDInstrument] {
        func chord(_ name: String, _ semitones: [Int], callsPerStep: Int = 1, waveform: SIDWaveformMask = .pulse) -> SIDInstrument {
            SIDInstrument(
                name: name,
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 8, release: 7),
                baseWaveform: waveform,
                pulseWidth: 1400,
                sequence: .relative(semitones, loopStart: 0, callsPerStep: callsPerStep)
            )
        }
        return [
            chord("Major Chord", [0, 4, 7, 12]),
            chord("Minor Chord", [0, 3, 7, 12]),
            chord("Sus4 Chord", [0, 5, 7, 12]),
            chord("Major 7th Arp", [0, 4, 7, 11], callsPerStep: 2),
            chord("Minor 7th Arp", [0, 3, 7, 10], callsPerStep: 2),
            chord("Power Chord", [0, 7, 12], waveform: .sawtooth),
            chord("Octave Arp", [0, 12], callsPerStep: 3, waveform: .sawtooth),
        ]
    }
}
