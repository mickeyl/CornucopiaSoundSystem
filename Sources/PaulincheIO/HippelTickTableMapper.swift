import Foundation
import PaulincheCore

/// Hippel's synth sounds are programs that step through looped waveforms: the
/// frequency sequence picks a waveform and a transpose on every tick, the
/// volume sequence sets the volume, and vibrato moves the period. Rendering
/// such a program into one sample ties its timing to the pitch it was rendered
/// at. Here the waveforms become the frames of a wavetable and the program a
/// tick table: the frame, the period relative to the note and the volume on
/// every 50 Hz tick, which the Mac and the Amiga player replay at any pitch.
/// Sample playback before the waveforms becomes the PCM attack, rendered for
/// the note that triggers it.
///
/// A table follows the cell's period, so a program whose table depends on
/// the note (absolute pitches, vibrato in periods, an attack) gets one
/// instrument per trigger note, up to `maxVariants`; notes beyond that borrow
/// the variant made for the nearest note.
enum HippelTickTableMapper {
    typealias Window = HippelPaulaVoice.Region

    /// An instrument for some of the program's trigger notes.
    struct Variant {
        var instrument: WavetableInstrument
        var key: Key
        /// Trigger notes (note plus track transpose) the variant was made for
        /// or matches within a fraction of a semitone.
        var notes: [Int]
        /// Trigger notes that use the variant made for another note.
        var borrowers: [Int]
    }

    /// What decides how a variant sounds, for sharing identical ones.
    struct Key: Hashable {
        var frames: [Float]
        var frameSize: Int
        var cents: Int
        var entries: [Int]
        var loopStart: Int
        var attack: [Float]
        var attackRate: Double
    }

    struct Mapping {
        var variants: [Variant]
        var summary: String
    }

    enum Outcome {
        case mapped(Mapping)
        case unsupported(String)
    }

    /// Longest stretch of sample playback rendered as the attack.
    static let maxAttackTicks = 32
    /// Largest frame: the common length of the program's windows.
    static let maxFrameSize = 512
    /// Frames shorter than this repeat their window, which keeps the 8.8
    /// period scale near unity, where it is finest.
    private static let preferredFrameSize = 64
    static let maxVariants = 8
    /// Notes share a table when every period scale is within this many 8.8
    /// steps (0.4 % each).
    private static let sharingTolerance = 2
    private static let placeholderID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    // MARK: - Ticks

    private enum TickSound: Equatable {
        /// Silent; the window that plays next, when one is queued.
        case silent(Window?)
        /// A sample region that plays once.
        case pcm
        case window(Window)
    }

    /// One trigger note of the program.
    private struct NoteTrace {
        var note: Int
        var trace: HippelProgramTrace
        var sounds: [TickSound]
        var attackTicks: Int
    }

    /// What Paula plays on each tick, from the program's calls: a tick that
    /// spends a quarter of its time in a region that plays once is sample
    /// playback; otherwise it shows the window Paula repeats from the next
    /// loop wrap on, which is when a tick table's frame takes over too.
    private static func sounds(_ trace: HippelProgramTrace, audibleTicks: Int, tickRate: Double) -> [TickSound] {
        var paula = HippelPaulaVoice()
        var result: [TickSound] = []
        result.reserveCapacity(audibleTicks)
        for tick in trace.ticks.prefix(audibleTicks) {
            paula.apply(tick.paula)
            let upcoming = paula.upcomingWindow
            let share = paula.advance(period: tick.period, tickRate: tickRate)
            let total = max(share.total, 1e-9)
            if share.oneShot > total / 4 {
                result.append(.pcm)
            } else if share.silent > total / 2 || upcoming == nil {
                result.append(.silent(upcoming))
            } else {
                result.append(.window(upcoming!))
            }
        }
        return result
    }

    // MARK: - Mapping

    /// `notes` counts how often each trigger note starts the program.
    static func map(_ program: HippelProgramKey, module: HippelModule, horizon: Int, pitch: HippelProgramPlan.Pitch,
                    notes: [Int: Int]) -> Outcome {
        let ordered = notes.isEmpty
            ? [HippelInstrumentMapper.traceNote]
            : notes.sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }.map(\.key)
        var traces: [NoteTrace] = []
        for note in ordered {
            let trace = HippelVoiceTracer.trace(module, program: program, note: note, tickCount: horizon)
            let audible = (trace.ticks.lastIndex { $0.volume > 0 } ?? -1) + 1
            guard audible > 0 else { continue }
            let sounds = sounds(trace, audibleTicks: audible, tickRate: module.tickRate)
            let attackTicks = (sounds.lastIndex(of: .pcm) ?? -1) + 1
            guard attackTicks <= maxAttackTicks else {
                return .unsupported("plays samples for \(attackTicks) ticks before its waveforms")
            }
            guard sounds[attackTicks...].contains(where: { if case .window = $0 { true } else { false } }) else {
                return .unsupported("loops no waveform after its sample")
            }
            traces.append(NoteTrace(note: note, trace: trace, sounds: sounds, attackTicks: attackTicks))
        }
        guard !traces.isEmpty else { return .unsupported("silent") }

        // One bank for all notes: every window any of them plays.
        var windows: [Window] = []
        var frameOf: [Window: Int] = [:]
        for traced in traces {
            for sound in traced.sounds[traced.attackTicks...] {
                let window: Window? = switch sound {
                    case let .window(window), let .silent(window?): window
                    default: nil
                }
                guard let window, frameOf[window] == nil else { continue }
                frameOf[window] = windows.count
                windows.append(window)
            }
        }
        guard windows.count <= WavetableWindowBank.maxFrameCount else {
            return .unsupported("loops \(windows.count) different windows")
        }
        let commonLength = windows.map(\.length).reduce(1) { lcm($0, $1) }
        guard commonLength <= maxFrameSize else {
            return .unsupported("its window lengths \(Set(windows.map(\.length)).sorted()) need \(commonLength)-byte frames")
        }
        var frameSize = max(16, commonLength)
        while frameSize < preferredFrameSize { frameSize *= 2 }
        let tuning = tuning(frameSize: frameSize)
        let bank = makeBank(windows, frameSize: frameSize, module: module)

        // A table per note, relative to the period its cells carry.
        var tables: [NoteTable] = []
        for traced in traces {
            let cellPeriod = period(cellIndex(pitch, note: traced.note), module: module)
            guard let entries = entries(traced, frameOf: frameOf, cellPeriod: cellPeriod, semitones: tuning.semitones)
            else { return .unsupported("its pitch moves beyond the tick table's four octaves") }
            tables.append(NoteTable(note: traced.note, cellPeriod: cellPeriod, attackTicks: traced.attackTicks, entries: entries))
        }

        // Group the notes: a note joins the first variant it matches, in
        // order of use; up to `maxVariants`, the rest borrow the nearest.
        var groups: [(representative: Int, notes: [Int], borrowers: [Int])] = []
        for (index, table) in tables.enumerated() {
            if let group = groups.indices.first(where: { matches(tables[groups[$0].representative], table) }) {
                groups[group].notes.append(table.note)
            } else if groups.count < maxVariants {
                groups.append((index, [table.note], []))
            } else {
                let nearest = groups.indices.min {
                    abs(log2(Double(tables[groups[$0].representative].cellPeriod) / Double(table.cellPeriod)))
                        < abs(log2(Double(tables[groups[$1].representative].cellPeriod) / Double(table.cellPeriod)))
                }!
                groups[nearest].borrowers.append(table.note)
            }
        }

        var variants: [Variant] = []
        for group in groups {
            let table = tables[group.representative]
            let traced = traces[group.representative]
            let compressed = compress(table.entries)
            let attack = table.attackTicks > 0
                ? renderAttack(traced.trace, ticks: table.attackTicks, module: module, cellPeriod: table.cellPeriod,
                               cents: tuning.cents)
                : nil
            let instrument = WavetableInstrument(
                id: placeholderID, name: "", waveform: .custom, frameCount: windows.count, frameSize: frameSize,
                synthProgram: WavetableSynthProgram(tickTable: compressed), attack: attack,
                octaveOffset: 0, fineTuneCents: tuning.cents, windowBank: bank)
            let key = Key(
                frames: instrument.frames, frameSize: frameSize, cents: tuning.cents,
                entries: compressed.entries.flatMap { [$0.frame, $0.periodScale, $0.volume] },
                loopStart: compressed.loopStart ?? -1, attack: attack?.frames ?? [],
                attackRate: attack?.metadata.sampleRate ?? 0)
            variants.append(Variant(instrument: instrument, key: key, notes: group.notes, borrowers: group.borrowers))
        }

        let lengths = Set(windows.map(\.length)).sorted()
        var parts = ["\(windows.count) waveform\(windows.count == 1 ? "" : "s") of "
            + lengths.map(String.init).joined(separator: "/") + " bytes"
            + (frameSize == commonLength ? "" : " in \(frameSize)-byte frames")]
        if let first = variants.first?.instrument.synthProgram.tickTable {
            parts.append("\(first.entries.count)-tick table"
                + (first.loopStart.map { $0 == first.entries.count - 1 ? "" : " looping from tick \($0 + 1)" } ?? ""))
        }
        let attackTicks = Set(tables.map(\.attackTicks)).sorted()
        if attackTicks != [0] {
            parts.append(attackTicks.map(String.init).joined(separator: "/") + "-tick attack from "
                + startedSamples(traces[0].trace, ticks: tables[0].attackTicks, module: module))
        }
        if variants.count > 1 {
            parts.append("\(variants.count) note variants")
        }
        let borrowed = variants.reduce(0) { $0 + $1.borrowers.count }
        if borrowed > 0 {
            parts.append("\(borrowed) rarer note\(borrowed == 1 ? "" : "s") use the nearest variant")
        }
        return .mapped(Mapping(variants: variants, summary: parts.joined(separator: ", ")))
    }

    /// The table one trigger note plays.
    private struct NoteTable {
        var note: Int
        var cellPeriod: Int
        var attackTicks: Int
        var entries: [WavetableTickTable.Entry]
    }

    /// Whether `other` plays within tolerance of `table`: the same frames
    /// and volumes and nearly the same period scales, and no attack, which
    /// is rendered for one note.
    private static func matches(_ table: NoteTable, _ other: NoteTable) -> Bool {
        guard table.attackTicks == 0, other.attackTicks == 0, table.entries.count == other.entries.count else { return false }
        return zip(table.entries, other.entries).allSatisfy {
            $0.frame == $1.frame && $0.volume == $1.volume
                && ($0.volume == 0 || abs($0.periodScale - $1.periodScale) <= sharingTolerance)
        }
    }

    /// The entries from the attack's end to the last audible tick, or nil
    /// when a period scale leaves the table's range.
    private static func entries(_ traced: NoteTrace, frameOf: [Window: Int], cellPeriod: Int,
                                semitones: Int) -> [WavetableTickTable.Entry]?
    {
        let factor = 256 * pow(2, -Double(semitones) / 12) / Double(max(1, cellPeriod))
        let body = traced.sounds[traced.attackTicks...]
        // A silent tick shows the window that plays next, else the last one.
        var frames = [Int?](repeating: nil, count: body.count)
        var upcoming: Int?
        for (offset, sound) in body.enumerated().reversed() {
            switch sound {
                case let .window(window), let .silent(window?):
                    upcoming = frameOf[window]
                default:
                    break
            }
            frames[offset] = upcoming
        }
        var previous = frames.lazy.compactMap { $0 }.first ?? 0
        var result: [WavetableTickTable.Entry] = []
        result.reserveCapacity(body.count)
        for (offset, sound) in body.enumerated() {
            let tick = traced.trace.ticks[traced.attackTicks + offset]
            let frame = frames[offset] ?? previous
            previous = frame
            let audible: Bool = if case .window = sound { true } else { false }
            let scale = Int((Double(tick.period) * factor).rounded())
            if audible, !(16...4096).contains(scale) { return nil }
            result.append(.init(frame: frame, periodScale: scale, volume: audible ? min(64, max(0, tick.volume)) : 0))
        }
        // A table holds its last entry: one that falls silent before its
        // longest note ends holds silence.
        if traced.sounds.count < traced.trace.ticks.count, let last = result.last, last.volume > 0 {
            result.append(.init(frame: last.frame, periodScale: last.periodScale, volume: 0))
        }
        return result
    }

    /// The shortest table that replays `entries`: a loop from the first tick
    /// after which they repeat, or the last entry held.
    static func compress(_ entries: [WavetableTickTable.Entry]) -> WavetableTickTable {
        let count = entries.count
        guard count > 1 else { return WavetableTickTable(entries: entries) }
        var best = (start: count - 1, period: 1)
        // The last entry held: the start of the final run.
        while best.start > 0, entries[best.start - 1] == entries[count - 1] { best.start -= 1 }
        var period = 2
        while period < best.start + best.period, period < count {
            var start = count - period
            while start > 0, entries[start - 1] == entries[start - 1 + period] { start -= 1 }
            if start + period < best.start + best.period { best = (start, period) }
            period += 1
        }
        let kept = Array(entries.prefix(best.start + best.period))
        return WavetableTickTable(entries: kept, loopStart: best.period == 1 ? nil : best.start)
    }

    // MARK: - Bank

    /// The waveforms as frames, each window repeated to fill one frame. One
    /// sample's windows of frame length stay a window bank over that
    /// sample; others are laid out one after the other.
    private static func makeBank(_ windows: [Window], frameSize: Int, module: HippelModule) -> WavetableWindowBank {
        let names = orderedUnique(windows.map(\.sample)).map { HippelInstrumentMapper.sampleName(module, $0) }
        if let first = windows.first, windows.allSatisfy({ $0.sample == first.sample && $0.length == frameSize }),
           module.samples.indices.contains(first.sample)
        {
            let data = module.samples[first.sample].data
            if windows.allSatisfy({ $0.start + frameSize <= data.count }) {
                return WavetableWindowBank(sourceName: names.joined(separator: "+"), source: data.map { Float($0) / 128 },
                                           frameOffsets: windows.map(\.start), windowLength: frameSize)
            }
        }
        var source: [Float] = []
        source.reserveCapacity(windows.count * frameSize)
        for window in windows {
            let data = module.samples.indices.contains(window.sample) ? module.samples[window.sample].data : []
            let cycle = (0..<window.length).map { index -> Float in
                let position = window.start + index
                return data.indices.contains(position) ? Float(data[position]) / 128 : 0
            }
            for index in 0..<frameSize { source.append(cycle[index % cycle.count]) }
        }
        return WavetableWindowBank(sourceName: names.joined(separator: "+"), source: source,
                                   frameOffsets: windows.indices.map { $0 * frameSize }, windowLength: frameSize)
    }

    /// Whole semitones and cents a frame of `frameSize` bytes needs so that
    /// a cell's period plays it at the rate Paula plays the window at.
    static func tuning(frameSize: Int) -> (semitones: Int, cents: Int) {
        let middleC = 440 * pow(2, -9.0 / 12)
        let total = 12 * log2(HippelModule.paulaClock / (214 * middleC * Double(frameSize)))
        let whole = Int(total.rounded())
        return (whole, Int(((total - Double(whole)) * 100).rounded()))
    }

    // MARK: - Attack

    /// The first `ticks` ticks of sample playback, as Paula plays them, for
    /// the note the trace was made for. The cell carrying that note plays it
    /// at the rendered rate. It ends a few frames short of the last tick, so
    /// the Amiga player, which rounds the attack up to whole ticks, starts
    /// the table on the tick the program reaches its waveforms.
    private static func renderAttack(_ trace: HippelProgramTrace, ticks: Int, module: HippelModule, cellPeriod: Int,
                                     cents: Int) -> WavetableAttack
    {
        let slice = trace.ticks.prefix(ticks)
        let fastest = slice.map { HippelModule.paulaClock / Double(max(1, $0.period)) }.max() ?? HippelInstrumentMapper.rootSampleRate
        let rate = min(28_867, max(8_000, fastest.rounded()))
        var paula = HippelPaulaVoice()
        var frames: [Float] = []
        var carry = 0.0
        for tick in slice {
            paula.apply(tick.paula)
            carry += rate / module.tickRate
            let count = Int(carry)
            carry -= Double(count)
            paula.render(frameCount: count, period: tick.period, volume: tick.volume, rate: rate,
                         samples: module.samples, into: &frames)
        }
        frames = Array(frames.prefix(max(2, frames.count - 4)))
        let samples = startedSampleNumbers(trace, ticks: ticks)
        // The instrument's cents tune the frames; the root's opposite cents
        // keep them off the attack, which plays at `rate` for the cell period.
        return WavetableAttack(
            id: placeholderID, name: samples.map { HippelInstrumentMapper.sampleName(module, $0) }.joined(separator: "+"),
            metadata: SampleMetadata(frameCount: frames.count, sampleRate: rate * Double(cellPeriod) / 214, channelCount: 1),
            frames: frames,
            source: SampleSource(kind: .importedModule, sourceID: samples.first.map { "\($0)" },
                                 detail: "Hippel samples \(samples.map { "\($0)" }.joined(separator: ", ")), \(ticks) ticks"),
            rootNote: Note(.c, octave: 4), fineTuneCents: -cents, level: 1, crossfadeCycles: 0)
    }

    private static func startedSampleNumbers(_ trace: HippelProgramTrace, ticks: Int) -> [Int] {
        var seen: [Int] = []
        for tick in trace.ticks.prefix(ticks) {
            for event in tick.paula {
                switch event {
                    case let .play(sample, _, _), let .queue(sample, _, _):
                        if !seen.contains(sample) { seen.append(sample) }
                    case .loop, .mute:
                        break
                }
            }
        }
        return seen
    }

    private static func startedSamples(_ trace: HippelProgramTrace, ticks: Int, module: HippelModule) -> String {
        let names = startedSampleNumbers(trace, ticks: ticks).map { HippelInstrumentMapper.sampleName(module, $0) }
        return names.isEmpty ? "silence" : names.joined(separator: "+")
    }

    // MARK: - Helpers

    static func cellIndex(_ pitch: HippelProgramPlan.Pitch, note: Int) -> Int {
        switch pitch {
            case let .relative(offset): (offset + note) & 0x7f
            case let .fixed(index): index & 0x7f
        }
    }

    private static func period(_ index: Int, module: HippelModule) -> Int {
        let periods = module.variant.periods
        return periods[min(max(0, index), periods.count - 1)]
    }

    private static func lcm(_ a: Int, _ b: Int) -> Int {
        var x = a, y = b
        while y != 0 { (x, y) = (y, x % y) }
        return a / max(1, x) * b
    }

    private static func orderedUnique(_ values: [Int]) -> [Int] {
        var seen = Set<Int>()
        return values.filter { seen.insert($0).inserted }
    }
}
