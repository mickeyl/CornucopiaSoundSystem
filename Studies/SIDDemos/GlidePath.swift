import Foundation

/// "Glide Path": one theme, played four ways, to show what the effect column
/// does on a SID voice. First plain, then glided with portamento and
/// vibrato, then tied, cut and delayed, and at last bent with slides.
enum GlidePath {
    static let title = "Glide Path"

    private enum I {
        static let lead = 0, pluck = 1, echo = 2, bass = 3, kick = 4, snare = 5, hat = 6
    }

    private enum V {
        static let lead = 0, pluck = 1, low = 2
    }

    private struct Chord {
        var pluck: Int
        var third: Int
        var bass: Int
    }

    private static let chords = [
        Chord(pluck: N.d(4), third: 3, bass: N.d(2)),
        Chord(pluck: N.bb(3), third: 4, bass: N.bb(1)),
        Chord(pluck: N.f(4), third: 4, bass: N.f(2)),
        Chord(pluck: N.c(4), third: 4, bass: N.c(2)),
    ]

    private enum Lead {
        case hit(Int)
        case glide(Int, UInt8)
        case keepGliding
        case tie(Int)
        case cut(Int, call: Int)
        case late(Int, call: Int)
        case shake(speed: Int, depth: Int)
        case keepShaking
        case fall(UInt8)
    }

    private static let theme: [[(Int, Int)]] = [
        [(0, N.d(5)), (4, N.f(5)), (6, N.a(5)), (8, N.g(5)), (12, N.f(5)), (14, N.e(5))],
        [(0, N.d(5)), (4, N.f(5)), (6, N.bb(5)), (8, N.a(5)), (12, N.f(5))],
        [(0, N.c(5)), (4, N.f(5)), (6, N.a(5)), (8, N.c(6)), (12, N.a(5)), (14, N.g(5))],
        [(0, N.e(5)), (4, N.g(5)), (8, N.e(5)), (10, N.d(5)), (12, N.c(5)), (14, N.e(5))],
    ]

    /// A run of eight tied sixteenths, two short notes and a long one.
    private static let tiedRuns: [(run: [Int], short: [Int], long: Int)] = [
        ([N.d(5), N.e(5), N.f(5), N.g(5), N.a(5), N.g(5), N.f(5), N.e(5)], [N.d(5), N.f(5)], N.a(5)),
        ([N.bb(4), N.c(5), N.d(5), N.f(5), N.g(5), N.f(5), N.d(5), N.c(5)], [N.d(5), N.f(5)], N.bb(5)),
        ([N.a(4), N.c(5), N.f(5), N.g(5), N.a(5), N.g(5), N.f(5), N.c(5)], [N.f(5), N.a(5)], N.c(6)),
        ([N.g(4), N.c(5), N.d(5), N.e(5), N.g(5), N.e(5), N.d(5), N.c(5)], [N.e(5), N.g(5)], N.c(6)),
    ]

    private static let longLine: [(first: Int, second: Int)] = [
        (N.a(5), N.d(5)), (N.f(5), N.bb(5)), (N.a(5), N.c(6)), (N.g(5), N.e(5)),
    ]

    static func make() -> PaulincheSong {
        var ids = DemoIDs(prefix: "474C4944-4550-4154-4800")
        let instruments = makeInstruments(&ids)

        var plain = Pattern(id: 0, name: "Plain", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        var glided = Pattern(id: 1, name: "Glided", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        var tied = Pattern(id: 2, name: "Tied and Cut", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)
        var bent = Pattern(id: 3, name: "Bent", rowCount: 64, channelCount: SIDVoiceLayout.channelCount)

        for (bar, chord) in chords.enumerated() {
            let base = bar * 16

            for (row, midi) in theme[bar] { plain.put(base + row, V.lead, midi, I.lead) }
            brokenChord(&plain, base: base, chord: chord)
            low(&plain, base: base, chord: chord, bends: false)

            lead(&glided, base: base, glidedBar(bar))
            arpeggios(&glided, base: base, chord: chord)
            low(&glided, base: base, chord: chord, bends: false)

            lead(&tied, base: base, tiedBar(bar))
            arpeggios(&tied, base: base, chord: chord)
            low(&tied, base: base, chord: chord, bends: true)

            lead(&bent, base: base, bentBar(bar))
            shimmer(&bent, base: base, chord: chord)
            longBass(&bent, base: base, chord: chord)
        }

        return PaulincheSong(
            title: "\(title) - Pattern Effects",
            speed: 6,
            groove: [7, 5],
            orders: [0, 1, 2, 3, 1, 2].map { OrderEntry(patternID: $0) },
            patterns: [plain, glided, tied, bent],
            instruments: instruments.map(Instrument.sid),
            soundTarget: .commodoreSID,
            sidSettings: SIDSongSettings(chipModel: .csg8580)
        )
    }

    // MARK: Lead

    /// The theme with one trigger every two bars; every other note is
    /// reached by portamento, and whatever is held long enough gets vibrato.
    private static func glidedBar(_ bar: Int) -> [(Int, Lead)] {
        let notes = theme[bar]
        var events: [(Int, Lead)] = []
        for (index, (row, midi)) in notes.enumerated() {
            // 20 sixteenths per call cover a fifth within a row of seven calls.
            events.append((row, index == 0 && bar % 2 == 0 ? .hit(midi) : .glide(midi, 0x14)))
            let next = index + 1 < notes.count ? notes[index + 1].0 : 16
            for held in (row + 1)..<next {
                events.append((held, held == row + 1 ? .shake(speed: 6, depth: 3) : .keepShaking))
            }
        }
        return events
    }

    private static func tiedBar(_ bar: Int) -> [(Int, Lead)] {
        let phrase = tiedRuns[bar]
        var events: [(Int, Lead)] = phrase.run.enumerated().map { ($0.offset, $0.offset == 0 ? .hit($0.element) : .tie($0.element)) }
        if bar == 3 {
            events += [(8, .late(phrase.short[0], call: 3)), (10, .late(phrase.short[1], call: 3)),
                       (12, .hit(phrase.long)), (14, .fall(0x10)), (15, .fall(0x10))]
        } else {
            events += [(8, .cut(phrase.short[0], call: 3)), (10, .cut(phrase.short[1], call: 3)),
                       (12, .hit(phrase.long)), (13, .shake(speed: 7, depth: 2)), (14, .keepShaking), (15, .keepShaking)]
        }
        return events
    }

    /// Two long notes a bar: a wide vibrato on the first, a slow portamento
    /// into the second. The last bar ends in a dive.
    private static func bentBar(_ bar: Int) -> [(Int, Lead)] {
        let line = longLine[bar]
        var events: [(Int, Lead)] = [(0, bar == 0 ? .hit(line.first) : .glide(line.first, 0x0C))]
        if bar > 0 { events += (1...2).map { ($0, .keepGliding) } }
        events.append((3, .shake(speed: 5, depth: 4)))
        events += (4...7).map { ($0, .keepShaking) }
        events.append((8, .glide(line.second, 0x0C)))
        events += (9...10).map { ($0, .keepGliding) }
        if bar == 3 {
            events += (12...15).map { ($0, .fall(0x18)) }
        } else {
            events.append((11, .shake(speed: 8, depth: 2)))
            events += (12...15).map { ($0, .keepShaking) }
        }
        return events
    }

    private static func lead(_ pattern: inout Pattern, base: Int, _ events: [(Int, Lead)]) {
        for (row, event) in events {
            let at = base + row
            switch event {
                case let .hit(midi): pattern.put(at, V.lead, midi, I.lead)
                case let .glide(midi, rate): pattern.put(at, V.lead, midi, effect: FX.portamento(rate))
                case .keepGliding: pattern.put(at, V.lead, effect: FX.portamento())
                case let .tie(midi): pattern.put(at, V.lead, midi, effect: FX.legato)
                case let .cut(midi, call): pattern.put(at, V.lead, midi, I.lead, effect: .noteCut(tick: UInt8(call)))
                case let .late(midi, call): pattern.put(at, V.lead, midi, I.lead, effect: FX.delay(call))
                case let .shake(speed, depth): pattern.put(at, V.lead, effect: FX.vibrato(speed, depth))
                case .keepShaking: pattern.put(at, V.lead, effect: FX.vibrato())
                case let .fall(rate): pattern.put(at, V.lead, effect: FX.slideDown(rate))
            }
        }
    }

    // MARK: Chords

    private static let pluckRows = [0, 3, 6, 8, 11, 14]

    /// The chord spelled out note by note, as a tune without arpeggio would.
    private static func brokenChord(_ pattern: inout Pattern, base: Int, chord: Chord) {
        let offsets = [0, 7, 12, chord.third, 7, 12]
        for (row, offset) in zip(pluckRows, offsets) {
            pattern.put(base + row, V.pluck, chord.pluck + offset, I.pluck)
        }
    }

    /// The same rhythm with the whole chord on every pluck: `0xy` cycles
    /// root, third and fifth call by call. An echo answers late, off the grid.
    private static func arpeggios(_ pattern: inout Pattern, base: Int, chord: Chord) {
        let chordEffect = FX.arpeggio(chord.third, 7)
        for (index, row) in pluckRows.enumerated() {
            pattern.put(base + row, V.pluck, chord.pluck + (index % 3 == 2 ? 12 : 0), I.pluck, effect: chordEffect)
            pattern.put(base + row + 1, V.pluck, effect: chordEffect)
        }
        pattern.put(base + 5, V.pluck, chord.pluck + 19, I.echo, effect: FX.delay(2))
        pattern.put(base + 13, V.pluck, chord.pluck + 24, I.echo, effect: FX.delay(2))
    }

    private static func shimmer(_ pattern: inout Pattern, base: Int, chord: Chord) {
        let chordEffect = FX.arpeggio(chord.third, 7)
        for start in [0, 8] {
            pattern.put(base + start, V.pluck, chord.pluck + 12, I.pluck, effect: chordEffect)
            for row in 1...3 { pattern.put(base + start + row, V.pluck, effect: chordEffect) }
            pattern.put(base + start + 4, V.pluck, chord.pluck + 19, I.echo, effect: FX.delay(3))
            pattern.put(base + start + 6, V.pluck, chord.pluck + 24, I.echo, effect: FX.delay(3))
        }
    }

    // MARK: Bass and drums

    /// Bass and drums share the third voice. With `bends`, the bass scoops
    /// up a fifth and dives at the end of the bar.
    private static func low(_ pattern: inout Pattern, base: Int, chord: Chord, bends: Bool) {
        pattern.put(base, V.low, N.c(3), I.kick)
        pattern.put(base + 2, V.low, chord.bass, I.bass)
        pattern.put(base + 3, V.low, N.c(3), I.hat)
        pattern.put(base + 4, V.low, N.c(3), I.snare)
        pattern.put(base + 6, V.low, chord.bass, I.bass)
        pattern.put(base + 7, V.low, chord.bass + 12, I.bass)
        pattern.put(base + 8, V.low, N.c(3), I.kick)
        pattern.put(base + 10, V.low, chord.bass, I.bass)
        pattern.put(base + 12, V.low, N.c(3), I.snare)
        guard bends else {
            pattern.put(base + 14, V.low, chord.bass + 7, I.bass)
            pattern.put(base + 15, V.low, N.c(3), I.hat)
            return
        }
        // Row 11 has four moving calls: 4 * 28 sixteenths are the fifth.
        pattern.put(base + 11, V.low, chord.bass + 7, effect: FX.portamento(0x1C))
        pattern.put(base + 14, V.low, chord.bass + 12, I.bass)
        pattern.put(base + 15, V.low, effect: FX.slideDown(0x20))
    }

    private static func longBass(_ pattern: inout Pattern, base: Int, chord: Chord) {
        pattern.put(base, V.low, N.c(3), I.kick)
        pattern.put(base + 2, V.low, chord.bass, I.bass)
        pattern.put(base + 8, V.low, N.c(3), I.kick)
        pattern.put(base + 10, V.low, chord.bass + 12, I.bass)
        // Twenty moving calls in rows 12 to 15 carry the octave back down.
        pattern.put(base + 12, V.low, chord.bass, effect: FX.portamento(0x0A))
        for row in 13...15 { pattern.put(base + row, V.low, effect: FX.portamento()) }
    }

    private static func makeInstruments(_ ids: inout DemoIDs) -> [SIDInstrument] {
        [
            SIDInstrument(
                id: ids.next(), name: "Glide Lead", color: .cyan,
                adsr: SIDADSR(attack: 1, decay: 9, sustain: 11, release: 9),
                baseWaveform: .pulse,
                pulseWidth: 1600,
                pulseWidthProgram: SIDPulseWidthProgram(minimum: 1000, maximum: 2600, speed: 24)
            ),
            SIDInstrument(
                id: ids.next(), name: "Pluck", color: .lime,
                adsr: SIDADSR(attack: 0, decay: 8, sustain: 0, release: 8),
                baseWaveform: .pulse,
                pulseWidth: 900
            ),
            SIDInstrument(
                id: ids.next(), name: "Echo Pluck", color: .mint,
                adsr: SIDADSR(attack: 0, decay: 6, sustain: 0, release: 6),
                baseWaveform: .pulse,
                pulseWidth: 380
            ),
            SIDInstrument(
                id: ids.next(), name: "Slide Bass", color: .blue,
                adsr: SIDADSR(attack: 0, decay: 9, sustain: 10, release: 5),
                baseWaveform: .sawtooth,
                filterRouted: true,
                filterProgram: SIDFilterProgram(
                    start: SIDFilterSetting(cutoff: 700, resonance: 9, mode: .lowPass),
                    sweep: SIDFilterProgram.Sweep(target: 180, speed: 45)
                )
            ),
            SIDDemoDrums.kick(&ids),
            SIDDemoDrums.snare(&ids),
            SIDDemoDrums.hat(&ids),
        ]
    }
}
