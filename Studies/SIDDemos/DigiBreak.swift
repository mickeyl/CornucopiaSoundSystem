import Foundation

/// "Digi Break": the fourth voice. Kick, snare and hat are samples clocked
/// through the volume register while the chip's three voices play bass,
/// chords and lead. In the middle the drums move to a chip voice and the
/// sample voice sings a looped choir tone, held, cut with `ECx` and stopped
/// with a note off.
enum DigiBreak {
    static let title = "Digi Break"

    private enum I {
        static let bass = 0, lead = 1, minor = 2, major = 3, chipKick = 4, chipHat = 5
        static let kick = 6, snare = 7, hat = 8, choir = 9
    }

    private enum V {
        static let bass = 0, lead = 1, chords = 2
        static let samples = SIDVoiceLayout.sampleVoiceChannel
    }

    private enum P {
        static let kit = 0, groove = 1, voices = 2, fill = 3
    }

    private struct Chord {
        var bass: Int
        var stab: Int
        var instrument: Int
        /// Where the choir sings it: at or below its root note, the low A.
        var choir: Int
    }

    private static let chords = [
        Chord(bass: N.a(1), stab: N.a(3), instrument: I.minor, choir: N.a(2)),
        Chord(bass: N.f(1), stab: N.f(3), instrument: I.major, choir: N.f(2)),
        Chord(bass: N.g(1), stab: N.g(3), instrument: I.major, choir: N.g(2)),
        Chord(bass: N.e(1), stab: N.e(3), instrument: I.minor, choir: N.e(2)),
    ]

    private static let theme: [[(Int, Int)]] = [
        [(0, N.a(4)), (3, N.c(5)), (6, N.e(5)), (10, N.d(5)), (12, N.c(5)), (14, N.a(4))],
        [(0, N.a(4)), (3, N.c(5)), (6, N.f(5)), (10, N.e(5)), (12, N.c(5))],
        [(0, N.b(4)), (3, N.d(5)), (6, N.g(5)), (10, N.f(5)), (12, N.d(5)), (14, N.b(4))],
        [(0, N.e(5)), (4, N.d(5)), (6, N.b(4)), (8, N.g(4)), (12, N.b(4)), (14, N.e(5))],
    ]

    static func make() -> PaulincheSong {
        var ids = DemoIDs(prefix: "44494749-4252-4541-4B00")
        return PaulincheSong(
            title: "\(title) - Sample Voice",
            speed: 6,
            orders: [P.kit, P.groove, P.groove, P.voices, P.groove, P.fill].map { OrderEntry(patternID: $0) },
            patterns: [makeKit(), makeGroove(fill: false, id: P.groove), makeVoices(), makeGroove(fill: true, id: P.fill)],
            instruments: makeInstruments(&ids),
            soundTarget: .commodoreSID,
            sidSettings: SIDSongSettings(chipModel: .mos6581)
        )
    }

    /// The sampled kit on its own, then with the bass under it.
    private static func makeKit() -> Pattern {
        var pattern = Pattern(id: P.kit, name: "Kit", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        for (bar, chord) in chords.enumerated() {
            drums(&pattern, base: bar * 16, busy: bar % 2 == 1, fill: bar == 3)
            if bar >= 2 { bass(&pattern, base: bar * 16, root: chord.bass) }
        }
        return pattern
    }

    private static func makeGroove(fill: Bool, id: Int) -> Pattern {
        var pattern = Pattern(id: id, name: fill ? "Fill" : "Groove", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        for (bar, chord) in chords.enumerated() {
            let base = bar * 16
            drums(&pattern, base: base, busy: bar % 2 == 1, fill: bar == 3)
            bass(&pattern, base: base, root: chord.bass)
            for (row, midi) in theme[bar] { pattern.put(base + row, V.lead, midi, I.lead) }
            for row in [2, 6, 10, 14] { pattern.put(base + row, V.chords, chord.stab, chord.instrument) }
        }
        guard fill else { return pattern }
        // The last bar hands over to the choir: one held note under a roll,
        // cut where the song starts over.
        for row in 48..<64 { pattern.put(row, V.samples) }
        pattern.put(48, V.samples, N.e(2), I.choir)
        for row in [56, 58, 60, 61, 62, 63] { pattern.put(row, V.chords, N.c(3), I.chipKick) }
        pattern.put(63, V.samples, effect: FX.noteOff)
        return pattern
    }

    /// The drums on a chip voice, the sample voice singing: every chord held
    /// for half a bar, then answered by two notes that `EC3` cuts short.
    private static func makeVoices() -> Pattern {
        var pattern = Pattern(id: P.voices, name: "Voices", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        for (bar, chord) in chords.enumerated() {
            let base = bar * 16
            bass(&pattern, base: base, root: chord.bass)
            pattern.put(base, V.samples, chord.choir, I.choir)
            pattern.put(base + 8, V.samples, chord.choir + 2, I.choir, effect: FX.cut(3))
            pattern.put(base + 10, V.samples, chord.choir, I.choir, effect: FX.cut(3))
            pattern.put(base + 12, V.samples, chord.choir - 5, I.choir)
            pattern.put(base + 15, V.samples, effect: FX.noteOff)
            for row in stride(from: 0, to: 16, by: 4) { pattern.put(base + row, V.chords, N.c(3), I.chipKick) }
            for row in stride(from: 2, to: 16, by: 4) { pattern.put(base + row, V.chords, N.c(3), I.chipHat) }
            for (row, midi) in theme[bar] where row % 6 == 0 { pattern.put(base + row, V.lead, midi, I.lead) }
        }
        return pattern
    }

    private static func drums(_ pattern: inout Pattern, base: Int, busy: Bool, fill: Bool) {
        let root = N.c(4)
        pattern.put(base, V.samples, root, I.kick)
        pattern.put(base + 4, V.samples, root, I.snare)
        pattern.put(base + 8, V.samples, root, I.kick)
        pattern.put(base + 12, V.samples, root, I.snare)
        for row in [2, 6, 14] { pattern.put(base + row, V.samples, root, I.hat) }
        // A kick a fourth down, as only a sample can be retuned.
        pattern.put(base + 10, V.samples, busy ? root - 5 : root, busy ? I.kick : I.hat)
        if fill {
            pattern.put(base + 13, V.samples, root + 2, I.snare)
            pattern.put(base + 14, V.samples, root, I.snare)
            pattern.put(base + 15, V.samples, root - 3, I.snare)
        }
    }

    private static func bass(_ pattern: inout Pattern, base: Int, root: Int) {
        for (row, offset) in [(0, 0), (3, 0), (6, 12), (8, 0), (11, 7), (14, 12)] {
            pattern.put(base + row, V.bass, root + offset, I.bass)
        }
    }

    private static func makeInstruments(_ ids: inout DemoIDs) -> [Instrument] {
        func chord(_ name: String, _ color: InstrumentColor, third: Int) -> SIDInstrument {
            SIDInstrument(
                id: ids.next(), name: name, color: color,
                adsr: SIDADSR(attack: 0, decay: 7, sustain: 4, release: 5),
                baseWaveform: .pulse,
                pulseWidth: 900,
                sequence: SIDStepSequence(
                    steps: [0, third, 7, 12].map { SIDStepSequence.Step(pitch: .relative(semitones: $0)) },
                    loopStart: 0
                )
            )
        }
        let chip: [SIDInstrument] = [
            SIDInstrument(
                id: ids.next(), name: "Filter Bass", color: .blue,
                adsr: SIDADSR(attack: 0, decay: 7, sustain: 8, release: 4),
                baseWaveform: .pulse,
                pulseWidth: 1500,
                filterRouted: true,
                filterProgram: SIDFilterProgram(
                    start: SIDFilterSetting(cutoff: 1100, resonance: 9, mode: .lowPass),
                    sweep: SIDFilterProgram.Sweep(target: 320, speed: 60)
                )
            ),
            SIDInstrument(
                id: ids.next(), name: "Saw Lead", color: .cyan,
                adsr: SIDADSR(attack: 1, decay: 9, sustain: 10, release: 8),
                baseWaveform: .sawtooth,
                vibrato: SIDVibrato(delayCalls: 12, halfPeriodCalls: 6, step: 12)
            ),
            chord("Minor Chord", .violet, third: 3),
            chord("Major Chord", .lime, third: 4),
            SIDDemoDrums.kick(&ids),
            SIDDemoDrums.hat(&ids),
        ]
        return chip.map(Instrument.sid) + [
            SIDDemoSamples.kick(&ids),
            SIDDemoSamples.snare(&ids),
            SIDDemoSamples.hat(&ids),
            SIDDemoSamples.choir(&ids),
        ].map(Instrument.sample)
    }
}
