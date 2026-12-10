import Foundation

/// "Ring Station": the two ways one SID oscillator can modulate its
/// neighbour, and the commands that steer a song. Voice 1 plays bells whose
/// triangle is ring modulated by the bass on voice 0, then a sawtooth that is
/// hard synced to it while slides sweep its own pitch. The arrangement
/// repeats an order, slows down with `Fxx` and jumps back with `Bxx`.
enum RingStation {
    static let title = "Ring Station"

    private enum I {
        static let bass = 0, bell = 1, sync = 2, kick = 3, snare = 4, hat = 5, tom = 6
    }

    /// Ring and sync take the oscillator of the voice before: voice 1 is
    /// modulated by voice 0.
    private enum V {
        static let carrier = 0, modulated = 1, drums = 2
    }

    private enum P {
        static let intro = 0, station = 1, sync = 2, fill = 3
    }

    private static let roots = [N.e(2), N.c(2), N.d(2), N.e(2)]

    private static let bells: [[(Int, Int)]] = [
        [(0, N.b(5)), (3, N.e(6)), (6, N.d(6)), (10, N.b(5)), (12, N.g(5))],
        [(0, N.c(6)), (3, N.e(6)), (6, N.g(6)), (10, N.e(6)), (12, N.c(6))],
        [(0, N.d(6)), (3, N.fs(6)), (6, N.a(6)), (10, N.fs(6)), (12, N.d(6))],
        [(0, N.e(6)), (3, N.b(5)), (6, N.g(5)), (8, N.e(5)), (12, N.b(5)), (14, N.d(6))],
    ]

    static func make() -> PaulincheSong {
        var ids = DemoIDs(prefix: "52494E47-5354-4154-4E00")
        let instruments = makeInstruments(&ids)
        let patterns = [makeIntro(), makeStation(), makeSync(), makeFill()]
        return PaulincheSong(
            title: "\(title) - Ring Mod and Hard Sync",
            speed: 5,
            orders: [
                OrderEntry(patternID: P.intro),
                OrderEntry(patternID: P.station, repeatCount: 2),
                OrderEntry(patternID: P.sync),
                OrderEntry(patternID: P.station),
                OrderEntry(patternID: P.fill),
            ],
            patterns: patterns,
            instruments: instruments.map(Instrument.sid),
            soundTarget: .commodoreSID,
            sidSettings: SIDSongSettings(chipModel: .mos6581)
        )
    }

    private static func makeIntro() -> Pattern {
        var pattern = Pattern(id: P.intro, name: "Arrival", rowCount: 32, channelCount: SIDVoiceLayout.channelCount)
        pattern.put(0, V.carrier, N.e(2), I.bass)
        pattern.put(16, V.carrier, N.e(2), I.bass)
        pattern.put(24, V.carrier, N.d(2), I.bass)
        let line = [(0, N.b(5)), (6, N.e(6)), (12, N.d(6)), (16, N.b(5)), (19, N.e(6)), (22, N.g(6)),
                    (26, N.e(6)), (28, N.d(6)), (30, N.b(5))]
        for (row, midi) in line { pattern.put(row, V.modulated, midi, I.bell) }
        for row in stride(from: 16, to: 28, by: 2) { pattern.put(row, V.drums, N.c(3), I.hat) }
        for (row, midi) in [(28, N.a(3)), (29, N.fs(3)), (30, N.e(3)), (31, N.c(3))] {
            pattern.put(row, V.drums, midi, I.tom)
        }
        return pattern
    }

    /// The bass moves under the bells, and every bass note changes what the
    /// bells sound like: their overtones are sums and differences with it.
    private static func makeStation() -> Pattern {
        var pattern = Pattern(id: P.station, name: "Bells", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        // The fill before the jump back slows the song down.
        pattern.flow(0, FX.speed(5))
        for (bar, root) in roots.enumerated() {
            let base = bar * 16
            bass(&pattern, base: base, root: root)
            for (row, midi) in bells[bar] { pattern.put(base + row, V.modulated, midi, I.bell) }
            drums(&pattern, base: base, busy: bar % 2 == 1, fill: bar == 3)
        }
        return pattern
    }

    /// Voice 0 takes the tune. The sawtooth on voice 1 is restarted by it on
    /// every cycle, so it sounds at the tune's pitch while its own pitch,
    /// swept two octaves up and back by slides, shapes the tone.
    private static func makeSync() -> Pattern {
        var pattern = Pattern(id: P.sync, name: "Sync Sweep", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        let tune = [(0, N.e(3)), (16, N.g(3)), (28, N.a(3)), (32, N.b(3)), (44, N.a(3)), (48, N.g(3)), (56, N.fs(3))]
        for (row, midi) in tune { pattern.put(row, V.carrier, midi, I.bass) }
        // Four moving calls a row at three sixteenths: two octaves in 32 rows.
        pattern.put(0, V.modulated, N.e(4), I.sync, effect: FX.slideUp(3))
        for row in 1..<32 { pattern.put(row, V.modulated, effect: FX.slideUp(3)) }
        for row in 32..<64 { pattern.put(row, V.modulated, effect: FX.slideDown(3)) }
        for bar in 0..<4 {
            let base = bar * 16
            pattern.put(base, V.drums, N.c(3), I.kick)
            pattern.put(base + 8, V.drums, N.c(3), I.kick)
            for row in [2, 6, 10, 14] { pattern.put(base + row, V.drums, N.c(3), I.hat) }
            pattern.put(base + 4, V.drums, N.c(3), I.snare)
            if bar == 3 {
                for (row, midi) in [(12, N.a(3)), (13, N.fs(3)), (14, N.e(3)), (15, N.c(3))] {
                    pattern.put(base + row, V.drums, midi, I.tom)
                }
            } else {
                pattern.put(base + 12, V.drums, N.c(3), I.snare)
            }
        }
        return pattern
    }

    private static func makeFill() -> Pattern {
        var pattern = Pattern(id: P.fill, name: "Slow Down and Jump", rowCount: 32, channelCount: SIDVoiceLayout.channelCount)
        bass(&pattern, base: 0, root: N.e(2))
        bass(&pattern, base: 16, root: N.d(2))
        let run = [N.e(6), N.d(6), N.b(5), N.a(5), N.g(5), N.e(5), N.g(5), N.a(5),
                   N.b(5), N.d(6), N.e(6), N.g(6), N.e(6), N.d(6), N.b(5), N.e(6)]
        for (index, midi) in run.enumerated() { pattern.put(index * 2, V.modulated, midi, I.bell) }
        drums(&pattern, base: 0, busy: true, fill: false)
        pattern.put(16, V.drums, N.c(3), I.kick)
        pattern.put(20, V.drums, N.c(3), I.snare)
        let toms = [N.c(4), N.a(3), N.a(3), N.fs(3), N.fs(3), N.e(3), N.d(3), N.c(3)]
        for (index, midi) in toms.enumerated() { pattern.put(24 + index, V.drums, midi, I.tom) }
        pattern.flow(24, FX.speed(6))
        pattern.flow(28, FX.speed(8))
        pattern.flow(30, FX.speed(10))
        // The intro plays once; the song loops from the bells.
        pattern.flow(31, FX.jump(toOrder: 1))
        return pattern
    }

    private static func bass(_ pattern: inout Pattern, base: Int, root: Int) {
        for (row, offset) in [(0, 0), (3, 0), (6, 12), (8, 0), (11, 0), (14, 12)] {
            pattern.put(base + row, V.carrier, root + offset, I.bass)
        }
    }

    private static func drums(_ pattern: inout Pattern, base: Int, busy: Bool, fill: Bool) {
        pattern.put(base, V.drums, N.c(3), I.kick)
        pattern.put(base + 4, V.drums, N.c(3), I.snare)
        pattern.put(base + 8, V.drums, N.c(3), I.kick)
        for row in [2, 6, 14] { pattern.put(base + row, V.drums, N.c(3), I.hat) }
        if busy { pattern.put(base + 10, V.drums, N.c(3), I.kick) }
        guard fill else {
            pattern.put(base + 12, V.drums, N.c(3), I.snare)
            return
        }
        for (row, midi) in [(12, N.a(3)), (13, N.fs(3)), (14, N.e(3)), (15, N.c(3))] {
            pattern.put(base + row, V.drums, midi, I.tom)
        }
    }

    private static func makeInstruments(_ ids: inout DemoIDs) -> [SIDInstrument] {
        [
            SIDInstrument(
                id: ids.next(), name: "Triangle Bass", color: .blue,
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 12, release: 7),
                baseWaveform: .triangle
            ),
            SIDInstrument(
                id: ids.next(), name: "Ring Bell", color: .yellow,
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 0, release: 9),
                baseWaveform: .triangle,
                sequence: SIDStepSequence(steps: [
                    SIDStepSequence.Step(ring: true, pitch: .relative(semitones: 7)),
                    SIDStepSequence.Step(ring: true),
                ])
            ),
            SIDInstrument(
                id: ids.next(), name: "Sync Sweep", color: .magenta,
                adsr: SIDADSR(attack: 3, decay: 8, sustain: 13, release: 10),
                baseWaveform: .sawtooth,
                filterRouted: true,
                filterProgram: SIDFilterProgram(
                    start: SIDFilterSetting(cutoff: 500, resonance: 10, mode: .bandPass),
                    sweep: SIDFilterProgram.Sweep(target: 1600, speed: 4)
                ),
                sequence: SIDStepSequence(steps: [SIDStepSequence.Step(sync: true)])
            ),
            SIDDemoDrums.kick(&ids),
            SIDDemoDrums.snare(&ids),
            SIDDemoDrums.hat(&ids),
            SIDDemoDrums.tom(&ids),
        ]
    }
}
