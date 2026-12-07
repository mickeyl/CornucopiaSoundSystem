import Foundation
import PaulincheCore

/// A note one voice plays: from the tick its pattern note arrives to the
/// next note on the same song channel.
struct TFMXNoteInstance: Sendable {
    var voice: Int
    var channel: Int
    /// The tick the pattern note was read in.
    var tick: Int
    /// The tick the next note on the channel is read in (exclusive).
    var end: Int
    var macro: Int
    var note: Int
    var velocity: Int
    var finetune: Int
    /// Ticks from `tick` to the macro's first sample start; nil when it
    /// starts none before the next note.
    var onset: Int?
    /// The tick the note's sound starts: its sample start, or for a macro
    /// that starts none, `lead` ticks after the note, where notes sound.
    var start = 0
    /// The tick the next note's macro first runs: the voice is this note's
    /// until then.
    var release = 0
    /// The tick the next note's sound starts on the channel.
    var stop = 0
}

/// Lays a TFMX song trace out as Cornucopia patterns: one pattern per song
/// position (trackstep line), one channel per voice, every note at the row
/// its pattern note is read in, with the period Paula plays.
enum TFMXSongBuilder {
    struct Result {
        var song: PaulincheSong
        var report: [String]
        /// The ticks between a row and the sample start it triggers: the
        /// converted song starts its notes this much earlier.
        var leadTicks: Int
        var leadSeconds: Double
    }

    /// The tracker note whose period is closest to `period`.
    static func note(forPeriod period: Int) -> Note {
        HippelSongBuilder.note(forPeriod: max(1, period)) ?? Note(.c, octave: 4)
    }

    /// The longest row a speed command sets.
    static let maxRowTicks = 31

    /// The song tempo for a tick rate: 125 BPM ticks at 50 Hz.
    static func beatsPerMinute(tickSeconds: Double) -> Int {
        min(255, max(32, Int((2.5 / max(tickSeconds, 1e-3)).rounded())))
    }

    /// The song channel of a voice: in 7-voice songs voices 4-7 follow the
    /// three hardware voices, and voice 3 (heard until the mixer starts)
    /// shares voice 4's channel.
    static func channel(of voice: Int, sevenVoices: Bool) -> Int {
        guard sevenVoices else { return voice & 3 }
        return voice < 3 ? voice : max(3, voice - 1)
    }

    /// The song's notes per channel, with where their sound starts and
    /// stops; `lead` is the usual tick count from a note to its sample start.
    static func instances(_ trace: TFMXSongTrace) -> (notes: [TFMXNoteInstance], lead: Int) {
        let seven = trace.sevenVoices
        var byChannel: [Int: [TFMXNoteInstance]] = [:]
        for event in trace.events {
            guard case let .note(note, macro, velocity, finetune, started) = event.kind, started else { continue }
            let channel = channel(of: event.voice, sevenVoices: seven)
            byChannel[channel, default: []].append(
                TFMXNoteInstance(voice: event.voice, channel: channel, tick: event.tick, end: trace.ticks.count, macro: macro,
                                 note: note, velocity: velocity, finetune: finetune, onset: nil))
        }
        var channels: [[TFMXNoteInstance]] = []
        var onsets: [Int: Int] = [:]
        for channel in byChannel.keys.sorted() {
            // A later note in the same tick replaces an earlier one.
            var kept: [TFMXNoteInstance] = []
            for note in byChannel[channel]! {
                if let last = kept.last, last.tick == note.tick { kept.removeLast() }
                kept.append(note)
            }
            for index in kept.indices {
                if index + 1 < kept.count { kept[index].end = kept[index + 1].tick }
                let instance = kept[index]
                let start = trace.blocks[instance.voice].first { $0.started && $0.tick >= instance.tick && $0.tick < instance.end }
                kept[index].onset = start.map { $0.tick - instance.tick }
                if let onset = kept[index].onset { onsets[onset, default: 0] += 1 }
            }
            channels.append(kept)
        }
        let lead = onsets.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key ?? 0
        var result: [TFMXNoteInstance] = []
        for var kept in channels {
            for index in kept.indices {
                let note = kept[index]
                // A macro that starts no sample changes the one playing a tick
                // earlier; on the row, the change starts with the right frame.
                kept[index].start = min(note.end - 1, note.tick + (note.onset ?? lead))
            }
            for index in kept.indices {
                kept[index].stop = index + 1 < kept.count ? kept[index + 1].start : trace.ticks.count
                let next = index + 1 < kept.count ? kept[index + 1].tick + max(0, lead - 1) : trace.ticks.count
                kept[index].release = min(kept[index].stop, max(kept[index].start + 1, next))
            }
            result += kept
        }
        return (result.sorted { ($0.tick, $0.channel) < ($1.tick, $1.channel) }, lead)
    }

    // swiftlint:disable:next function_body_length
    static func build(trace: TFMXSongTrace, title: String) throws -> Result {
        let seven = trace.sevenVoices
        let channelCount = seven ? 7 : 4
        let (notes, lead) = instances(trace)

        // Rows: every tick the tracks were read in. One longer than a speed
        // command can set becomes several.
        var rowTicks: [Int] = []
        let reads = trace.rowTicks.first == 0 ? trace.rowTicks : [0] + trace.rowTicks
        for (index, tick) in reads.enumerated() {
            rowTicks.append(tick)
            let length = index + 1 < reads.count ? reads[index + 1] - tick : 0
            let parts = (length + maxRowTicks - 1) / maxRowTicks
            if parts > 1 { rowTicks += (1..<parts).map { tick + length * $0 / parts } }
        }
        func rowIndex(of tick: Int) -> Int {
            var low = 0, high = rowTicks.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if rowTicks[middle] <= tick { low = middle } else { high = middle - 1 }
            }
            return low
        }
        let rowCount = rowTicks.count
        func rowLength(_ row: Int) -> Int {
            row + 1 < rowCount ? rowTicks[row + 1] - rowTicks[row] : (row > 0 ? rowTicks[row] - rowTicks[row - 1] : 6)
        }

        let mapping = try TFMXInstrumentMapper.map(trace: trace, notes: notes)
        var grid = Array(repeating: Array(repeating: PatternCell(), count: channelCount), count: rowCount)
        var displaced = 0, delayed = 0, early = 0, late = 0, silencing = 0
        for (index, note) in notes.enumerated() {
            guard let plan = mapping.plans[index] else {
                // A note that sounds nothing (velocity 0, a macro that only
                // turns the volume down or DMA off) silences the voice: the
                // note before it stops there rather than ringing on.
                let row = rowIndex(of: max(0, note.start - lead))
                if grid[row][note.channel].note == nil, grid[row][note.channel].volume == nil {
                    grid[row][note.channel].volume = 0
                    silencing += 1
                }
                continue
            }
            var cell = PatternCell()
            cell.note = Self.note(forPeriod: plan.period)
            cell.instrument = plan.instrument
            cell.amigaPeriod = UInt16(clamping: plan.period)
            cell.volume = UInt8(min(64, max(0, plan.volume)))
            if let offset = plan.offset { cell.effect = .sampleOffset(frame: offset) }
            // The converted song runs `lead` ticks ahead: a note sounds on
            // its row when its sound starts `lead` ticks after it.
            let tick = max(0, note.start - lead)
            var row = rowIndex(of: tick)
            let delay = tick - rowTicks[row]
            if delay > 0 {
                if delay <= 15, cell.effect == nil, grid[row][note.channel].note == nil {
                    cell.effect = EffectCommand(code: "E", argument: 0xD0 | UInt8(delay))
                    delayed += 1
                    if row < rowIndex(of: note.tick) { early += 1 }
                } else {
                    row = rowIndex(of: note.tick)
                    if tick < rowTicks[row] { late += 1 }
                }
            }
            if grid[row][note.channel].note != nil { displaced += 1 }
            grid[row][note.channel] = cell
        }

        // Speed and tempo where they change.
        let firstSpeed = rowLength(0)
        let firstTempo = beatsPerMinute(tickSeconds: trace.ticks.first?.seconds ?? 0.02)
        var speed = firstSpeed, tempo = firstTempo
        var displacedEffects = 0
        for row in 1..<max(1, rowCount) {
            let length = rowLength(row)
            if length != speed, length <= maxRowTicks {
                speed = length
                if !HippelSongBuilder.place(EffectCommand(code: "F", argument: UInt8(max(1, length))), in: &grid[row]) {
                    displacedEffects += 1
                }
            }
            let rate = beatsPerMinute(tickSeconds: trace.ticks[rowTicks[row]].seconds)
            if rate != tempo {
                tempo = rate
                if !HippelSongBuilder.place(EffectCommand(code: "F", argument: UInt8(rate)), in: &grid[row]) {
                    displacedEffects += 1
                }
            }
        }

        // Positions: a pattern for every trackstep line played.
        var starts: [Int] = [0]
        for row in 1..<max(1, rowCount) where trace.ticks[rowTicks[row]].lineLoads != trace.ticks[rowTicks[row - 1]].lineLoads {
            starts.append(row)
        }
        var patterns: [Pattern] = []
        var orders: [OrderEntry] = []
        var breaks = 0
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : rowCount
            var first = start
            var part = 0
            while first < end {
                let count = min(end - first, PaulincheConstants.maxPatternRows)
                let length = PaulincheConstants.clampedPatternRowCount(
                    (count + PaulincheConstants.patternRowStep - 1) / PaulincheConstants.patternRowStep * PaulincheConstants.patternRowStep)
                var rows = (first..<first + count).map { PatternRow(cells: grid[$0]) }
                if length > count {
                    if !HippelSongBuilder.place(EffectCommand(code: "D", argument: 0), in: &rows[count - 1].cells) { displacedEffects += 1 }
                    rows += Array(repeating: PatternRow(channelCount: channelCount), count: length - count)
                    breaks += 1
                }
                let id: Int
                if let existing = patterns.first(where: { $0.rows == rows }) {
                    id = existing.id
                } else {
                    id = patterns.count
                    let line = trace.ticks[rowTicks[first]].line
                    var pattern = Pattern(id: id, name: String(format: "Line %03d", line) + (part > 0 ? " \(part + 1)" : ""),
                                          rowCount: length, channelCount: channelCount)
                    pattern.rows = rows
                    patterns.append(pattern)
                }
                orders.append(OrderEntry(patternID: id))
                first += count
                part += 1
            }
        }

        let song = PaulincheSong(title: title, channelCount: channelCount, tempo: firstTempo, speed: max(1, min(31, firstSpeed)),
                                 playbackMode: .paulincheNative, orders: orders, patterns: patterns,
                                 instruments: mapping.instruments)
        let seconds = trace.ticks.reduce(0) { $0 + $1.seconds }
        var report = [
            "TFMX song, replayer: \(trace.variant.name)" + (seven ? ", 7 voices (voices 4-7 become channels 4-7)" : ""),
            String(format: "Sub-song %d of %d (slot %d): lines %d-%d, %d rows, %.1f s, ", trace.subSongIndex + 1,
                   trace.module.subSongs.count, trace.subSong.number, trace.subSong.start, trace.subSong.end, rowCount, seconds)
                + (trace.loops ? "loops" : "ends"),
            "\(patterns.count) patterns for \(orders.count) orders, \(mapping.instruments.count) instruments from "
                + "\(Set(notes.map(\.macro)).count) macros",
            "Notes sound \(lead) tick\(lead == 1 ? "" : "s") after their row in TFMX; here they start on it",
        ]
        // Tempos are whole BPM, and 125 BPM ticks at 50 Hz, a PAL Amiga's
        // vertical blank at 49.92 Hz.
        let converted = trace.ticks.reduce(0) { $0 + 2.5 / Double(beatsPerMinute(tickSeconds: $1.seconds)) }
        if converted > 0, abs(seconds / converted - 1) >= 0.0002 {
            report.append(String(format: "Whole-number tempos make it run %.2f %% %@", abs(seconds / converted - 1) * 100,
                                 seconds > converted ? "fast" : "slow"))
        }
        if breaks > 0 { report.append("\(breaks) positions shorter than a 16-row bar end with D00") }
        if delayed > 0 {
            report.append("\(delayed) notes sound later in their row than the rest (EDx)"
                + (early > 0 ? ", \(early) of them from the row before" : ""))
        }
        if late > 0 { report.append("\(late) notes start up to a tick late: their effect column holds a sample offset or another note") }
        if displaced > 0 { report.append("\(displaced) notes share a row with another on their channel; the later one is kept") }
        if silencing > 0 { report.append("\(silencing) notes sound nothing: volume 0 there stops the note before them") }
        if displacedEffects > 0 { report.append("\(displacedEffects) speed, tempo or break commands replace a channel effect") }
        report += mapping.report
        let leadSeconds = trace.ticks.prefix(lead).reduce(0) { $0 + $1.seconds }
        return Result(song: song, report: report, leadTicks: lead, leadSeconds: leadSeconds)
    }
}
