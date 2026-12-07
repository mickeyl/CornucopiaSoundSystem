import Foundation
import PaulincheCore

/// A trigger note (plus track transpose) and the ticks it sounds for.
struct HippelNoteSpan: Hashable, Sendable {
    var note: Int
    var ticks: Int
}

/// Lays a Hippel timeline out as Cornucopia patterns: one pattern per song
/// position, every note with its exact Paula period, and pattern effects for
/// what an instrument cannot carry by itself (arpeggio, vibrato, portamento,
/// legato and the COSO volume fades).
enum HippelSongBuilder {
    struct Result {
        var song: PaulincheSong
        var report: [String]
    }

    /// The longest stretch of a program the instrument mapper looks at.
    static let horizonLimit = 1_500

    /// The note whose tracker period is closest to `period`.
    static func note(forPeriod period: Int) -> Note? {
        guard period > 0 else { return nil }
        let midi = 60 + Int((12 * log2(214 / Double(period))).rounded())
        return Note(midiNote: min(127, max(0, midi)))
    }

    /// Ticks from the song start to the start of each row; the last entry is
    /// the length of the song.
    static func rowTicks(_ timeline: HippelTimeline) -> [Int] {
        var ticks: [Int] = []
        ticks.reserveCapacity(timeline.rowCount + 1)
        var length = timeline.ticksPerRow
        var total = 0
        for row in 0..<timeline.rowCount {
            if let change = timeline.speedChanges[row] { length = change }
            ticks.append(total)
            total += length
        }
        ticks.append(total)
        return ticks
    }

    /// How long each program's notes sound, in ticks, by trigger note (plus
    /// track transpose), and how many notes last that long: from a trigger to
    /// the next trigger on the channel. Legato notes keep the program running.
    /// The last note of a channel runs into the song's repeat. The longest is
    /// the program's horizon.
    static func noteSpans(_ timeline: HippelTimeline, rowTicks: [Int]) -> [HippelProgramKey: [HippelNoteSpan: Int]] {
        var result: [HippelProgramKey: [HippelNoteSpan: Int]] = [:]
        let total = rowTicks[timeline.rowCount]
        for channel in 0..<timeline.voiceCount {
            let triggers = timeline.events.filter { $0.channel == channel && !$0.isLegato }.sorted { $0.row < $1.row }
            for (index, event) in triggers.enumerated() {
                let start = rowTicks[event.row]
                let end = index + 1 < triggers.count
                    ? rowTicks[triggers[index + 1].row]
                    : total + rowTicks[triggers[0].row]
                let span = HippelNoteSpan(note: event.note + event.trackTranspose, ticks: min(horizonLimit, max(1, end - start)))
                result[event.program, default: [:]][span, default: 0] += 1
            }
        }
        return result
    }

    /// How often each note, with its track transpose, starts each program.
    static func triggerNotes(_ timeline: HippelTimeline) -> [HippelProgramKey: [Int: Int]] {
        var result: [HippelProgramKey: [Int: Int]] = [:]
        for event in timeline.events where !event.isLegato {
            result[event.program, default: [:]][event.note + event.trackTranspose, default: 0] += 1
        }
        return result
    }

    /// The song tempo for a player tick rate: 125 BPM ticks at 50 Hz.
    static func beatsPerMinute(tickRate: Double) -> Int {
        min(255, max(32, Int((tickRate * 2.5).rounded())))
    }

    /// Seconds from the song start to the end of the pass.
    static func duration(_ timeline: HippelTimeline, rowTicks: [Int]) -> Double {
        var rate = timeline.tickRate
        var seconds = 0.0
        for row in 0..<timeline.rowCount {
            if let change = timeline.tickRateChanges[row] { rate = change }
            seconds += Double(rowTicks[row + 1] - rowTicks[row]) / rate
        }
        return seconds
    }

    static func build(module: HippelModule, subSong: Int, timeline: HippelTimeline, title: String) throws -> Result {
        let ticks = rowTicks(timeline)
        let spans = noteSpans(timeline, rowTicks: ticks)
        let mapping = try HippelInstrumentMapper.map(module, horizons: spans.mapValues { $0.keys.map(\.ticks).max() ?? 1 },
                                                 ticksPerRow: timeline.ticksPerRow, triggerNotes: triggerNotes(timeline),
                                                 noteSpans: spans)
        let start = module.subSongs[subSong].startPosition
        var writer = HippelCellWriter(module: module, timeline: timeline, rowTicks: ticks, plans: mapping.plans)
        writer.continuations = HippelReferenceRenderer.continuations(module: module, timeline: timeline, rowTicks: ticks,
                                                                     startPosition: start)
        let channelCount = module.voiceCount
        for channel in 0..<channelCount {
            try Task.checkCancellation()
            let transpose = module.positions.indices.contains(start) ? Int(module.positions[start][channel].noteTranspose) : 0
            writer.write(channel: channel, initialTranspose: transpose)
        }
        writer.placeSpeedChanges()

        var patterns: [Pattern] = []
        var orders: [OrderEntry] = []
        var breaks = 0
        var displacedBreaks = 0
        for span in timeline.spans {
            var first = span.firstRow
            var remaining = span.rowCount
            var part = 0
            while remaining > 0 {
                let rowCount = min(remaining, PaulincheConstants.maxPatternRows)
                let length = min(PaulincheConstants.maxPatternRows,
                                 max(PaulincheConstants.minPatternRows,
                                     (rowCount + PaulincheConstants.patternRowStep - 1) / PaulincheConstants.patternRowStep
                                         * PaulincheConstants.patternRowStep))
                var rows = (first..<first + rowCount).map { PatternRow(cells: writer.grid[$0]) }
                if length > rowCount {
                    // A shorter position: break to the next order after its last row.
                    if !place(EffectCommand(code: "D", argument: 0), in: &rows[rowCount - 1].cells) {
                        displacedBreaks += 1
                    }
                    rows += Array(repeating: PatternRow(channelCount: channelCount), count: length - rowCount)
                    breaks += 1
                }
                let id: Int
                if let existing = patterns.first(where: { $0.rows == rows }) {
                    id = existing.id
                } else {
                    id = patterns.count
                    var pattern = Pattern(id: id, name: String(format: "Position %03d", span.position)
                        + (part > 0 ? " \(part + 1)" : ""), rowCount: length, channelCount: channelCount)
                    pattern.rows = rows
                    patterns.append(pattern)
                }
                orders.append(OrderEntry(patternID: id))
                first += rowCount
                remaining -= rowCount
                part += 1
            }
        }

        let song = PaulincheSong(
            title: title,
            channelCount: channelCount,
            tempo: beatsPerMinute(tickRate: timeline.tickRate),
            speed: timeline.ticksPerRow,
            playbackMode: .paulincheNative,
            orders: orders,
            patterns: patterns,
            instruments: mapping.instruments)

        let sub = module.subSongs[subSong]
        var report = [
            "\(module.format == .tfmx ? "TFMX" : "COSO") module, player: \(module.variant.summary)",
            "Sub-song \(subSong + 1) of \(module.subSongs.count): positions \(sub.startPosition)-\(sub.lastPosition - 1), "
                + "\(timeline.spans.count) positions played, speed \(timeline.ticksPerRow), \(timeline.rowCount) rows, "
                + String(format: "%.1f s", duration(timeline, rowTicks: ticks)),
            "\(patterns.count) patterns for \(orders.count) orders, \(mapping.instruments.count) instruments from "
                + "\(Set(timeline.events.map(\.program)).count) Hippel programs and \(module.samples.count) samples",
        ]
        if channelCount == HippelModule.sevenVoiceCount {
            report.append(String(format: "Seven voices: the player mixes voices 4 to 7 in software onto one Paula channel; "
                + "they become channels 4 to 7, and the player's %.2f Hz tick becomes %d BPM", timeline.tickRate,
                beatsPerMinute(tickRate: timeline.tickRate))
                + (timeline.tickRateChanges.isEmpty ? "" : ", with \(timeline.tickRateChanges.count) tempo changes"))
        }
        for (index, missing) in module.missingSampleBytes.sorted(by: { $0.key < $1.key }) {
            report.append("The file is cut short: sample \(index)'s last \(missing) of \(module.samples[index].data.count) bytes "
                + "are missing and play as silence")
        }
        if let drift = timeline.drift {
            report.append("The voices drift apart from position \(drift.position) on, by up to \(drift.rows) rows: "
                + "the patterns follow the first voice's positions, and a voice whose tracks end early starts the song again")
        }
        if breaks > 0 {
            report.append("\(breaks) positions shorter than a 16-row bar end with D00"
                + (displacedBreaks > 0 ? " (\(displacedBreaks) replace a channel effect)" : ""))
        }
        report += writer.notes()
        report += mapping.report
        return Result(song: song, report: report)
    }

    /// Puts a row-level effect in the first channel that has none; false
    /// when it had to replace a channel's effect, the one whose loss matters
    /// least: a vibrato or arpeggio going on under a held note loses a row,
    /// while a tie, sample offset, portamento or note cut would change how
    /// the note starts or ends.
    @discardableResult
    static func place(_ effect: EffectCommand, in cells: inout [PatternCell]) -> Bool {
        if let free = cells.indices.first(where: { cells[$0].effect == nil }) {
            cells[free].effect = effect
            return true
        }
        // The last channel among equals, as before.
        let victim = cells.indices.reversed().min { displacementCost(cells[$0]) < displacementCost(cells[$1]) } ?? cells.count - 1
        cells[victim].effect = effect
        return false
    }

    /// How much a cell's sound changes without its effect.
    private static func displacementCost(_ cell: PatternCell) -> Int {
        let held = cell.note == nil
        switch cell.effect?.code {
            case nil: return 0
            case "4": return held ? 1 : 3
            case "0": return held ? 2 : 4
            case "1", "2", "A": return 5
            case "C": return 6
            case "F", "D": return 8
            default: return 10
        }
    }
}

/// Fills the pattern grid channel by channel.
private struct HippelCellWriter {
    struct Sound {
        var note: Note
        var amigaPeriod: UInt16?
        /// The period the engine plays, in its own units.
        var cellPeriod: Double
        /// Engine periods per Hippel period, for slides.
        var scale: Double
        /// The Hippel period the note sits on.
        var realPeriod: Double
    }

    struct Porta {
        var speed: Int
        var originTick: Int
        var needsTarget = true
    }

    struct Voice {
        var instrument: Int
        /// For a rendered program, the trigger note it was rendered for.
        var renderNote: Int?
        var plan: HippelProgramPlan
        var triggerTick: Int
        var note: Int
        var transpose: Int
        var sound: Sound
        /// Where the engine's period stands at the start of the next row.
        var enginePeriod: Double
        var porta: Porta?
        /// The tick the playing instrument started on and its program's
        /// volumes, which its envelope plays: a tie keeps both.
        var startTick = 0
        var levels: [Int] = []
        /// The channel volume a tie last set.
        var tieVolume: UInt8?
    }

    let module: HippelModule
    let timeline: HippelTimeline
    let rowTicks: [Int]
    let plans: [HippelProgramKey: HippelProgramPlan]
    var grid: [[PatternCell]]
    /// Per channel, the note rows that carry the running sample on, with
    /// the sample and the byte Paula has reached.
    var continuations: [[Int: (sample: Int, position: Int)]] = []

    private var slidesOnTriggerRows = 0
    private var portaRows = 0
    private var arpeggioRows = 0
    private var swappedArpeggioRows = 0
    private var vibratoRows = 0
    private var droppedVibratoRows = 0
    private var droppedArpeggioRows = 0
    private var legatoNotes = 0
    private var cuts = 0
    private var displacedEffects = 0
    private var continuedNotes = 0
    private var displacedContinuations = 0
    private var tieVolumeRows = 0

    init(module: HippelModule, timeline: HippelTimeline, rowTicks: [Int], plans: [HippelProgramKey: HippelProgramPlan]) {
        self.module = module
        self.timeline = timeline
        self.rowTicks = rowTicks
        self.plans = plans
        grid = Array(repeating: Array(repeating: PatternCell(), count: timeline.voiceCount), count: timeline.rowCount)
    }

    // MARK: - Pitch

    private func period(_ index: Int) -> Int {
        let periods = module.variant.periods
        return periods[min(max(0, index), periods.count - 1)]
    }

    private func index(_ pitch: HippelProgramPlan.Pitch, note: Int, transpose: Int) -> Int {
        switch pitch {
            case let .relative(offset): (offset + note + transpose) & 0x7f
            case let .fixed(index): index & 0x7f
        }
    }

    private func sound(renderNote: Int?, pitch: HippelProgramPlan.Pitch, note: Int, transpose: Int) -> Sound? {
        let index = index(pitch, note: note, transpose: transpose)
        let real = Double(period(index))
        if let renderNote {
            // Rendered programs play at their own rate at C-4; note-relative
            // ones were rendered for a trigger note.
            let midi: Int = if case .fixed = pitch { 60 } else { 60 + index - self.index(pitch, note: renderNote, transpose: 0) }
            guard let note = Note(midiNote: min(127, max(0, midi))) else { return nil }
            let cell = Double(note.amigaPeriod)
            return Sound(note: note, amigaPeriod: nil, cellPeriod: cell, scale: midi == 60 ? 1 : cell / real, realPeriod: real)
        }
        guard let note = HippelSongBuilder.note(forPeriod: Int(real)) else { return nil }
        return Sound(note: note, amigaPeriod: UInt16(real), cellPeriod: real, scale: 1, realPeriod: real)
    }

    /// Hippel portamento (version 1 and 2 alike): the period moves by
    /// speed/32 per tick from the tick the note starts.
    private func slidPeriod(_ voice: Voice, atTick tick: Int) -> Double {
        guard let porta = voice.porta else { return voice.sound.cellPeriod }
        let real = voice.sound.realPeriod - Double(tick - porta.originTick + 1) * Double(porta.speed) / 32
        return min(8_192, max(28, real * voice.sound.scale))
    }

    // MARK: - Effects

    /// The tracker arpeggio restarts on every row, on its base note;
    /// Hippel's cycle runs on from the trigger. A row `offset` ticks into the
    /// note swaps x and y where that plays the notes the replay plays in the
    /// row more closely: at speed 2 the third note sounds on every other row
    /// instead of never.
    private func arpeggio(_ plan: HippelProgramPlan, offset: Int, length: Int) -> (effect: EffectCommand, swapped: Bool)? {
        guard let arpeggio = plan.arpeggio else { return nil }
        let (x, y) = (arpeggio.x, arpeggio.y)
        func score(_ a: Int, _ b: Int) -> Int {
            let steps = [0, x, y]
            let played = [0, a, b]
            var wanted: [Int: Int] = [:]
            var heard: [Int: Int] = [:]
            var matches = 0
            for tick in 0..<length {
                let step = steps[(offset + tick) % 3]
                wanted[step, default: 0] += 1
                heard[played[tick % 3], default: 0] += 1
                if step == played[tick % 3] { matches += 1 }
            }
            return (length + 1) * wanted.reduce(0) { $0 + min($1.value, heard[$1.key] ?? 0) } + matches
        }
        let swapped = x != y && score(y, x) > score(x, y)
        return (EffectCommand(code: "0", argument: UInt8(swapped ? y << 4 | x : x << 4 | y)), swapped)
    }

    /// The tracker vibrato closest to Hippel's triangle: the same cycle
    /// length and peak deviation. Versions 1 and 2 swing the period by the
    /// depth each way; version 1 doubles that for each step of 12 below
    /// period index 48. Version 3 swings it by depth/2 parts in 1024 of the
    /// period, in half the cycle.
    private func vibrato(_ voice: Voice, row: Int) -> EffectCommand? {
        let start = rowTicks[row] - voice.triggerTick
        let end = rowTicks[row + 1] - voice.triggerTick
        guard let vibrato = (start..<end).lazy.compactMap({ voice.plan.vibrato.indices.contains($0) ? voice.plan.vibrato[$0] : nil }).first
        else { return nil }
        var speed = vibrato.speed
        var updateTicks = 1.0
        if module.variant.vibratoVersion == 2, speed >= 128 {
            speed &= 0x7f
            updateTicks = 2
        }
        guard speed > 0, vibrato.depth > 0 else { return nil }
        var deviation = Double(vibrato.depth)
        var cycle = 4 * Double(vibrato.depth) / Double(speed) * updateTicks
        switch module.variant.vibratoVersion {
            case 1:
                var value = index(voice.plan.pitch, note: voice.note, transpose: voice.transpose) * 2 + 160
                while value < 256 {
                    deviation *= 2
                    value += 24
                }
            case 3:
                deviation = Double(vibrato.depth) / 2 * voice.sound.realPeriod / 1024
                cycle = 2 * Double(vibrato.depth) / Double(speed)
            default:
                break
        }
        deviation *= voice.sound.scale
        cycle = max(2, cycle)
        let rowLength = rowTicks[row + 1] - rowTicks[row]
        // The tracker advances the phase on all ticks but the first of a row.
        let x = 64 * Double(rowLength) / Double(max(1, rowLength - 1)) / cycle
        let y = deviation / 2
        return EffectCommand(code: "4", argument: UInt8(min(15, max(1, Int(x.rounded())))) << 4
            | UInt8(min(15, max(1, Int(y.rounded())))))
    }

    private func fadeVolume(_ fade: Int) -> UInt8? {
        fade >= 100 ? nil : UInt8(min(64, max(0, (64 * fade + 50) / 100)))
    }

    /// The channel volume that plays a tie's volume sequence on the running
    /// instrument for a row: the engine scales the instrument's own level,
    /// so it is the ratio of the two, loudness-weighted, with the fade.
    private func tieVolume(_ voice: Voice, row: Int, fade: Int) -> UInt8 {
        func level(_ volumes: [Int], _ offset: Int) -> Double {
            volumes.isEmpty ? 64 : Double(volumes[min(max(0, offset), volumes.count - 1)])
        }
        var wanted = 0.0
        var playing = 0.0
        for tick in rowTicks[row]..<rowTicks[row + 1] {
            wanted += pow(level(voice.plan.volumes, tick - voice.triggerTick), 2)
            playing += pow(level(voice.levels, tick - voice.startTick), 2)
        }
        guard playing > 0 else { return wanted > 0 ? 64 : 0 }
        let volume = 64 * (wanted / playing).squareRoot() * Double(min(100, fade)) / 100
        return UInt8(min(64, max(0, volume.rounded())))
    }

    private func isAudible(_ voice: Voice, atRow row: Int) -> Bool {
        !voice.plan.fallsSilent || rowTicks[row] - voice.triggerTick < voice.plan.audibleTicks
    }

    mutating func placeSpeedChanges() {
        for (row, speed) in timeline.speedChanges where grid.indices.contains(row) {
            if !HippelSongBuilder.place(EffectCommand(code: "F", argument: UInt8(min(31, max(1, speed)))), in: &grid[row]) {
                displacedEffects += 1
            }
        }
        for (row, rate) in timeline.tickRateChanges where grid.indices.contains(row) {
            let tempo = UInt8(HippelSongBuilder.beatsPerMinute(tickRate: rate))
            if !HippelSongBuilder.place(EffectCommand(code: "F", argument: tempo), in: &grid[row]) {
                displacedEffects += 1
            }
        }
    }

    // MARK: - Channels

    mutating func write(channel: Int, initialTranspose: Int) {
        let events = Dictionary(timeline.events.filter { $0.channel == channel }.map { ($0.row, $0) }, uniquingKeysWith: { first, _ in first })
        let transposes = Dictionary(timeline.transposeChanges.filter { $0.channel == channel }.map { ($0.row, $0.value) }, uniquingKeysWith: { _, last in last })
        let fades = Dictionary(timeline.fadeChanges.filter { $0.channel == channel }.map { ($0.row, $0.value) }, uniquingKeysWith: { _, last in last })
        var transpose = initialTranspose
        var fade = 100
        var running: Voice?
        boundaryRows = Set(events.keys).union(transposes.keys).sorted()
        let triggers = events.values.filter { !$0.isLegato }.map(\.row).sorted()
        triggerLengths = [:]
        for (index, row) in triggers.enumerated() {
            let end = index + 1 < triggers.count ? rowTicks[triggers[index + 1]] : rowTicks[timeline.rowCount] + rowTicks[triggers[0]]
            triggerLengths[row] = end - rowTicks[row]
        }

        for row in 0..<timeline.rowCount {
            let tick = rowTicks[row]
            let transposeChanged = transposes[row].map { $0 != transpose } ?? false
            if let value = transposes[row] { transpose = value }
            let fadeChanged = fades[row] != nil
            if let value = fades[row] { fade = value }
            var tieEnded = false
            if let voice = running, !isAudible(voice, atRow: row) {
                tieEnded = voice.plan.kind == .tie
                running = nil
            }

            var cell = PatternCell()
            if let event = events[row] {
                if event.isLegato {
                    legato(event, tick: tick, voice: &running, cell: &cell)
                } else {
                    trigger(event, tick: tick, fade: fade, voice: &running, cell: &cell, row: row)
                }
            } else if transposeChanged, var voice = running, case .relative = voice.plan.pitch {
                // A new position transposes a held note at once.
                if let sound = sound(renderNote: voice.renderNote, pitch: voice.plan.pitch, note: voice.note, transpose: transpose) {
                    voice.transpose = transpose
                    voice.sound = sound
                    // The slide carries on from the new base period.
                    let period = slidPeriod(voice, atTick: tick).rounded()
                    cell.note = HippelSongBuilder.note(forPeriod: Int(period)) ?? sound.note
                    cell.amigaPeriod = UInt16(period)
                    cell.effect = .legato()
                    voice.enginePeriod = period
                    voice.porta?.needsTarget = true
                    running = voice
                    legatoNotes += 1
                }
            } else if var voice = running {
                continuation(&voice, row: row, cell: &cell)
                running = voice
            }
            if var voice = running, voice.plan.kind == .tie {
                // The running sample plays at the tie's volume sequence.
                let volume = tieVolume(voice, row: row, fade: fade)
                if cell.note != nil || fadeChanged || volume != voice.tieVolume {
                    cell.volume = volume
                    voice.tieVolume = volume
                    tieVolumeRows += 1
                }
                running = voice
            } else if tieEnded, running == nil, cell.note == nil, cell.volume == nil {
                cell.volume = 0
            } else if fadeChanged, running != nil, cell.volume == nil {
                cell.volume = fadeVolume(fade) ?? 64
            }
            grid[row][channel] = cell
        }
    }

    private mutating func trigger(_ event: HippelNoteEvent, tick: Int, fade: Int, voice running: inout Voice?, cell: inout PatternCell, row: Int) {
        guard let plan = plans[event.program] else { return }
        switch plan.kind {
            case .rest:
                if running != nil {
                    cell.effect = .noteCut()
                    cuts += 1
                }
                running = nil
            case .tie:
                // The new program starts no sample: the running one carries
                // on at the new program's pitch.
                guard var voice = running,
                      let sound = sound(renderNote: voice.renderNote, pitch: plan.pitch, note: event.note, transpose: event.trackTranspose)
                else {
                    running = nil
                    return
                }
                voice.plan = plan
                voice.triggerTick = tick
                voice.note = event.note
                voice.transpose = event.trackTranspose
                voice.sound = sound
                voice.enginePeriod = sound.cellPeriod
                voice.porta = event.portamento.flatMap { $0 == 0 ? nil : Porta(speed: $0, originTick: tick) }
                voice.tieVolume = nil
                cell = PatternCell(note: sound.note, effect: .legato(), amigaPeriod: sound.amigaPeriod)
                running = voice
                legatoNotes += 1
            case .instrument:
                let renderNote = plan.renderNote(forNote: event.note + event.trackTranspose)
                guard let instrument = plan.instrument(forNote: event.note + event.trackTranspose, length: triggerLengths[row]),
                      let sound = sound(renderNote: renderNote, pitch: plan.pitch, note: event.note, transpose: event.trackTranspose)
                else { return }
                var voice = Voice(instrument: instrument, renderNote: renderNote, plan: plan, triggerTick: tick,
                                  note: event.note, transpose: event.trackTranspose, sound: sound,
                                  enginePeriod: sound.cellPeriod,
                                  porta: event.portamento.flatMap { $0 == 0 ? nil : Porta(speed: $0, originTick: tick) })
                voice.startTick = tick
                voice.levels = plan.volumes
                cell = PatternCell(note: sound.note, instrument: instrument, volume: fadeVolume(fade), amigaPeriod: sound.amigaPeriod)
                let rowLength = rowTicks[row + 1] - rowTicks[row]
                if voice.porta != nil, rowLength > 1 {
                    // A slide fast enough to show within the first row uses
                    // the plain tracker slide there; slower ones start with
                    // the next row.
                    let end = slidPeriod(voice, atTick: rowTicks[row + 1] - 1)
                    let step = ((end - sound.cellPeriod) / Double(rowLength - 1)).rounded()
                    if abs(step) >= 1 {
                        cell.effect = EffectCommand(code: step < 0 ? "1" : "2", argument: UInt8(min(255, abs(step))))
                        voice.enginePeriod = sound.cellPeriod + step * Double(rowLength - 1)
                        slidesOnTriggerRows += 1
                    }
                }
                // A note that carries the running sample on (E7' on the
                // sample already playing) starts where Paula has got to.
                if let verbatim = plan.verbatimSample, continuations.indices.contains(event.channel),
                   let carried = continuations[event.channel][row], carried.sample == verbatim.sample,
                   carried.position > verbatim.start
                {
                    if cell.effect == nil {
                        cell.effect = .sampleOffset(frame: carried.position)
                        continuedNotes += 1
                    } else {
                        displacedContinuations += 1
                    }
                }
                if cell.effect == nil {
                    cell.effect = arpeggio(plan, offset: 0, length: rowTicks[row + 1] - rowTicks[row])?.effect
                        ?? vibrato(voice, row: row)
                }
                running = voice
        }
    }

    private mutating func legato(_ event: HippelNoteEvent, tick: Int, voice running: inout Voice?, cell: inout PatternCell) {
        guard var voice = running,
              let sound = sound(renderNote: voice.renderNote, pitch: voice.plan.pitch, note: event.note, transpose: event.trackTranspose)
        else { return }
        let hadPorta = voice.porta != nil
        voice.note = event.note
        voice.transpose = event.trackTranspose
        voice.porta = event.portamento.flatMap { $0 == 0 ? nil : Porta(speed: $0, originTick: tick) }
        let moved = sound.cellPeriod != voice.sound.cellPeriod || hadPorta || voice.porta != nil
        voice.sound = sound
        voice.enginePeriod = sound.cellPeriod
        running = voice
        guard moved else { return }
        cell = PatternCell(note: sound.note, effect: .legato(), amigaPeriod: sound.amigaPeriod)
        legatoNotes += 1
    }

    private mutating func continuation(_ voice: inout Voice, row: Int, cell: inout PatternCell) {
        let rowLength = rowTicks[row + 1] - rowTicks[row]
        if var porta = voice.porta, rowLength > 1 {
            let desired = slidPeriod(voice, atTick: rowTicks[row + 1] - 1)
            if porta.needsTarget {
                // The target is where the slide ends: at the next note, or
                // once the program falls silent.
                let next = nextBoundaryRow(after: row)
                let endTick = min(rowTicks[next], voice.triggerTick + voice.plan.audibleTicks)
                let target = slidPeriod(voice, atTick: max(rowTicks[row], endTick - 1))
                cell.note = HippelSongBuilder.note(forPeriod: Int(target.rounded())) ?? voice.sound.note
                cell.amigaPeriod = UInt16(min(8_192, max(28, target.rounded())))
                porta.needsTarget = false
                voice.porta = porta
            }
            let rate = abs(desired - voice.enginePeriod) / Double(rowLength - 1)
            cell.effect = .preciseTonePortamento(rate: rate)
            voice.enginePeriod = desired
            portaRows += 1
            if voice.plan.arpeggio != nil { droppedArpeggioRows += 1 }
            return
        }
        if let arpeggio = arpeggio(voice.plan, offset: rowTicks[row] - voice.triggerTick, length: rowLength) {
            cell.effect = arpeggio.effect
            arpeggioRows += 1
            if arpeggio.swapped { swappedArpeggioRows += 1 }
            if vibrato(voice, row: row) != nil { droppedVibratoRows += 1 }
            return
        }
        if let effect = vibrato(voice, row: row) {
            cell.effect = effect
            vibratoRows += 1
        }
    }

    /// The next row on which the channel's note changes: a note or a
    /// position transpose.
    private func nextBoundaryRow(after row: Int) -> Int {
        var low = 0
        var high = boundaryRows.count
        while low < high {
            let middle = (low + high) / 2
            if boundaryRows[middle] <= row { low = middle + 1 } else { high = middle }
        }
        return low < boundaryRows.count ? boundaryRows[low] : timeline.rowCount
    }

    /// Sorted rows of the channel being written where its note changes.
    private var boundaryRows: [Int] = []
    /// Per trigger row of the channel being written, how many ticks the note
    /// lasts: to the next trigger, the last one into the song's repeat.
    private var triggerLengths: [Int: Int] = [:]

    func notes() -> [String] {
        var notes: [String] = []
        if legatoNotes > 0 { notes.append("\(legatoNotes) legato notes or held-note transposes use L00") }
        if portaRows > 0 || slidesOnTriggerRows > 0 {
            notes.append("portamento: \(portaRows) rows of Gxx glides at Hippel's exact rate"
                + (slidesOnTriggerRows > 0 ? ", \(slidesOnTriggerRows) fast slides start with 1xx/2xx on their first row" : ""))
        }
        if arpeggioRows > 0 {
            notes.append("\(arpeggioRows) rows carry a 0xy arpeggio from the frequency sequence"
                + (swappedArpeggioRows > 0 ? ", \(swappedArpeggioRows) with x and y swapped to follow its running cycle" : ""))
        }
        if vibratoRows > 0 { notes.append("\(vibratoRows) rows carry 4xy vibrato approximating Hippel's triangle vibrato") }
        if droppedVibratoRows > 0 { notes.append("vibrato dropped on \(droppedVibratoRows) rows that need the arpeggio") }
        if droppedArpeggioRows > 0 { notes.append("arpeggio dropped on \(droppedArpeggioRows) rows that need the portamento") }
        if continuedNotes > 0 || displacedContinuations > 0 {
            notes.append("\(continuedNotes) notes carry the running sample on (E7' on the sample already playing) "
                + "and start where it has got to with 9xx"
                + (displacedContinuations > 0 ? "; \(displacedContinuations) restart it because their row needs another effect" : ""))
        }
        if cuts > 0 { notes.append("\(cuts) notes of silent programs become EC0 note cuts") }
        if tieVolumeRows > 0 {
            notes.append("\(tieVolumeRows) row volumes play the volume sequences of programs that carry the running sample on")
        }
        if displacedEffects > 0 { notes.append("\(displacedEffects) row effects displaced a channel effect") }
        return notes
    }
}
