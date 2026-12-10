import Foundation

/// "Pulse Runner": what the three voices of a SID do in a classic up-tempo
/// tune. A pulse lead whose width sweeps and whose vibrato sets in late, a
/// sawtooth bass that claims the filter and closes it on every note, and a
/// third voice that is drum kit and chord player in turn.
enum PulseRunner {
    static let title = "Pulse Runner"

    private enum I {
        static let lead = 0, bass = 1, kick = 2, snare = 3, hat = 4, minor = 5, major = 6
    }

    private enum V {
        static let lead = 0, bass = 1, rhythm = 2
    }

    private struct Chord {
        var bass: Int
        var stab: Int
        var instrument: Int
    }

    private static let verse = [
        Chord(bass: N.a(1), stab: N.a(3), instrument: I.minor),
        Chord(bass: N.f(1), stab: N.f(3), instrument: I.major),
        Chord(bass: N.c(2), stab: N.c(4), instrument: I.major),
        Chord(bass: N.g(1), stab: N.g(3), instrument: I.major),
    ]
    private static let bridge = [
        Chord(bass: N.d(2), stab: N.d(4), instrument: I.minor),
        Chord(bass: N.e(2), stab: N.e(4), instrument: I.minor),
        Chord(bass: N.f(2), stab: N.f(4), instrument: I.major),
        Chord(bass: N.g(2), stab: N.g(4), instrument: I.major),
    ]

    private static let theme: [[(Int, Int)]] = [
        [(0, N.e(5)), (4, N.c(5)), (6, N.e(5)), (8, N.a(5)), (12, N.g(5)), (14, N.e(5))],
        [(0, N.f(5)), (4, N.a(5)), (8, N.g(5)), (10, N.f(5)), (12, N.e(5)), (14, N.c(5))],
        [(0, N.e(5)), (4, N.g(5)), (8, N.c(6)), (12, N.b(5)), (14, N.g(5))],
        [(0, N.d(5)), (4, N.g(5)), (6, N.b(5)), (8, N.a(5)), (10, N.g(5)), (12, N.d(5)), (14, N.b(4))],
    ]
    private static let themeRun: [(Int, Int)] = [
        (0, N.d(5)), (4, N.g(5)), (6, N.b(5)), (8, N.g(5)), (9, N.a(5)), (10, N.b(5)), (11, N.d(6)),
        (12, N.e(6)), (13, N.d(6)), (14, N.b(5)), (15, N.d(6)),
    ]
    private static let bridgeLine: [[(Int, Int)]] = [
        [(0, N.a(5)), (8, N.f(5)), (12, N.d(5))],
        [(0, N.g(5)), (8, N.b(5)), (12, N.g(5))],
        [(0, N.a(5)), (4, N.c(6)), (10, N.a(5)), (12, N.f(5))],
        [(0, N.b(5)), (6, N.d(6)), (8, N.g(5)), (10, N.b(5)), (12, N.d(6)), (14, N.e(6))],
    ]

    static func make() -> PaulincheSong {
        var ids = DemoIDs(prefix: "50554C53-4552-554E-4E00")
        let instruments = makeInstruments(&ids)

        var intro = Pattern(id: 0, name: "Engine", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        var first = Pattern(id: 1, name: "Theme", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        var second = Pattern(id: 2, name: "Theme Run", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        var third = Pattern(id: 3, name: "Bridge", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        for (bar, chord) in verse.enumerated() {
            let base = bar * 16
            for index in [0, 1, 2] {
                var pattern = [intro, first, second][index]
                bass(&pattern, base: base, root: chord.bass, busy: index == 2)
                rhythm(&pattern, base: base, chord: chord, bar: bar, fill: bar == 3, stabs: index > 0)
                switch index {
                    case 1: lead(&pattern, base: base, theme[bar])
                    case 2: lead(&pattern, base: base, bar == 3 ? themeRun : theme[bar])
                    default: break
                }
                switch index {
                    case 0: intro = pattern
                    case 1: first = pattern
                    default: second = pattern
                }
            }
        }
        for (bar, chord) in bridge.enumerated() {
            let base = bar * 16
            // The bridge holds its bass notes, so the filter sweep is heard
            // to its end.
            third.put(base, V.bass, chord.bass, I.bass)
            third.put(base + 12, V.bass, chord.bass + 12, I.bass)
            lead(&third, base: base, bridgeLine[bar])
            third.put(base, V.rhythm, N.c(3), I.kick)
            for row in [2, 6, 10] { third.put(base + row, V.rhythm, chord.stab, chord.instrument) }
            third.put(base + 4, V.rhythm, N.c(3), I.hat)
            third.put(base + 8, V.rhythm, N.c(3), I.hat)
            third.put(base + 12, V.rhythm, N.c(3), bar == 3 ? I.snare : I.hat)
            if bar == 3 { third.put(base + 14, V.rhythm, N.c(3), I.snare) }
        }
        // The intro is the theme's rhythm section with a pick-up into it.
        intro.put(60, V.lead, N.b(4), I.lead)
        intro.put(62, V.lead, N.d(5), I.lead)

        let patterns = [intro, first, second, third]
        return PaulincheSong(
            title: "\(title) - Classic SID Voices",
            speed: 6,
            orders: [0, 1, 2, 3, 1, 2].map { OrderEntry(patternID: $0) },
            patterns: patterns,
            instruments: instruments.map(Instrument.sid),
            soundTarget: .commodoreSID,
            sidSettings: SIDSongSettings(chipModel: .mos6581)
        )
    }

    private static func lead(_ pattern: inout Pattern, base: Int, _ notes: [(Int, Int)]) {
        for (row, midi) in notes { pattern.put(base + row, V.lead, midi, I.lead) }
    }

    /// Octave eighths, the bass of a thousand C64 tunes. Every note claims
    /// the filter anew and sweeps it shut.
    private static func bass(_ pattern: inout Pattern, base: Int, root: Int, busy: Bool) {
        for step in 0..<8 {
            var midi = root + (step % 2 == 1 ? 12 : 0)
            if step == 6 { midi = root + 7 }
            if busy, step == 3 { midi = root + 10 }
            pattern.put(base + step * 2, V.bass, midi, I.bass)
        }
    }

    private static func rhythm(_ pattern: inout Pattern, base: Int, chord: Chord, bar: Int, fill: Bool, stabs: Bool) {
        pattern.put(base, V.rhythm, N.c(3), I.kick)
        pattern.put(base + 4, V.rhythm, N.c(3), I.snare)
        pattern.put(base + 8, V.rhythm, N.c(3), I.kick)
        pattern.put(base + 12, V.rhythm, N.c(3), I.snare)
        for row in [2, 6, 10, 14] {
            if stabs {
                pattern.put(base + row, V.rhythm, chord.stab, chord.instrument)
            } else {
                pattern.put(base + row, V.rhythm, N.c(3), I.hat)
            }
        }
        if bar % 2 == 1 { pattern.put(base + 10, V.rhythm, N.c(3), I.kick) }
        if fill {
            pattern.put(base + 13, V.rhythm, N.c(3), I.snare)
            pattern.put(base + 14, V.rhythm, N.c(3), I.snare)
            pattern.put(base + 15, V.rhythm, N.c(3), I.snare)
        }
    }

    private static func makeInstruments(_ ids: inout DemoIDs) -> [SIDInstrument] {
        func chord(_ name: String, _ color: InstrumentColor, third: Int) -> SIDInstrument {
            SIDInstrument(
                id: ids.next(), name: name, color: color,
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 5, release: 6),
                baseWaveform: .pulse,
                pulseWidth: 1100,
                sequence: SIDStepSequence(
                    steps: [0, third, 7, 12].map { SIDStepSequence.Step(pitch: .relative(semitones: $0)) },
                    loopStart: 0
                )
            )
        }
        return [
            SIDInstrument(
                id: ids.next(), name: "PWM Lead", color: .cyan,
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 11, release: 9),
                baseWaveform: .pulse,
                pulseWidth: 2048,
                pulseWidthProgram: SIDPulseWidthProgram(minimum: 700, maximum: 3300, speed: 44),
                vibrato: SIDVibrato(delayCalls: 14, halfPeriodCalls: 6, step: 14)
            ),
            SIDInstrument(
                id: ids.next(), name: "Sweep Bass", color: .blue,
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 9, release: 4),
                baseWaveform: .sawtooth,
                filterRouted: true,
                filterProgram: SIDFilterProgram(
                    start: SIDFilterSetting(cutoff: 1250, resonance: 11, mode: .lowPass),
                    sweep: SIDFilterProgram.Sweep(target: 280, speed: 70)
                )
            ),
            SIDDemoDrums.kick(&ids),
            SIDDemoDrums.snare(&ids),
            SIDDemoDrums.hat(&ids),
            chord("Minor Chord", .violet, third: 3),
            chord("Major Chord", .lime, third: 4),
        ]
    }
}
