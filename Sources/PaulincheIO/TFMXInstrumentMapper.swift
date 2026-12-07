import Foundation
import PaulincheCore

/// Turns the sounds TFMX macros make into Cornucopia instruments, from what
/// Paula actually played for every note of the song.
///
/// A note's sample is the stream of bytes Paula read for it, re-timed to the
/// period the note mostly plays at: one byte per that many colour clocks.
/// For a plain sample at a steady pitch that is the sample and its loop,
/// byte for byte, and every note of the macro shares it. A macro that
/// switches samples, sweeps its loop through a table of waveforms or bends
/// the pitch has that baked in, for the pitch it was played at. The stream
/// ends on the loop Paula holds once the macro stops changing it.
///
/// A note whose macro starts no sample but changes the pitch or volume of
/// the one playing on continues that sample: it starts it at the frame
/// Paula had reached. Notes playing the same stream share its data; their
/// volume curves, which differ with velocity and key-up timing, become
/// envelope variants.
enum TFMXInstrumentMapper {
    struct Plan {
        var instrument: Int
        /// The cell's period, at which the stream plays as Paula played it.
        var period: Int
        var volume: Int
        /// The frame the note starts the sample at (a 9xx command).
        var offset: Int?
    }

    struct Result {
        var instruments: [Instrument]
        /// By note index.
        var plans: [Int: Plan]
        var report: [String]
    }

    /// What Paula reads for a note, one byte per `period` colour clocks:
    /// the frames, and the loop it holds at the end (to the last frame).
    struct Stream: Hashable {
        var bytes: [Int8]
        var loopStart: Int?
        /// Frames per byte at the note's main period: more than one when
        /// Paula plays parts of the note faster (see `scale(period:fastest:)`).
        var scale = 1
    }

    /// A stretch of a stream that reads one block at one rate, for finding
    /// the frame Paula has reached when a later note continues it.
    struct Segment {
        var frame: Int
        var lc: UInt32
        var bytes: UInt32
        /// Paula's position in the block at `frame`, and bytes per frame.
        var position: Double
        var step: Double
        var count: Int
        /// The loop the stream ends on: any position in the block maps.
        var loops: Bool
    }

    static let rootSampleRate = TFMXPaula.clock / 214
    /// Envelope variants per stream.
    static let maxVariants = 8
    /// Curve groups weighed against each other for the variants; the rest
    /// join the nearest of them first.
    private static let maxGroups = 64
    /// Volume steps two curves may differ by and share an envelope.
    static let curveTolerance = 1
    /// The longest stream: about 9 s at the highest note.
    static let maxFrames = 1 << 18
    /// Pitch changes smaller than this many cents are not rendered.
    static let pitchTolerance = 12.0
    private static let minimumPeriod = 113

    private struct Sounding {
        var note: Int
        var macro: Int
        var stream: Int
        var period: Int
        var peak: Int
        /// The volume on every tick from the start, scaled to a peak of 64.
        var curve: [Int]
        var offset: Int?
        /// The frames of the stream the note reaches, with some to spare.
        var reach: Int
    }

    /// The frames a note playing `seconds` at `period` reaches: 2 % and two
    /// ticks more, for the converted song's timing.
    private static func reach(seconds: Double, period: Int, scale: Int = 1, from offset: Int = 0) -> Int {
        offset + Int(((seconds * 1.02 + 0.04) * TFMXPaula.clock * Double(scale) / Double(max(period, minimumPeriod))).rounded(.up))
    }

    /// How far above its main pitch a note may play, as a rate, before its
    /// stream gets more frames per byte: one byte a frame cannot carry what
    /// Paula plays faster (a sweep down from high up, an arpeggio over a
    /// lower main note), which would fold back into the stream's band. Two
    /// semitones: what a vibrato folds back is the top of the band, faint.
    static let aliasTolerance = 1.12
    /// The most frames per byte.
    static let maxScale = 8

    /// Frames per byte for a note at `period` whose fastest sounding
    /// period is `fastest`: as many as keep Paula's fastest rate within
    /// `aliasTolerance` of the stream's. A whole number, so that the bytes
    /// at the main period still last whole frames.
    static func scale(period: Int, fastest: Int) -> Int {
        let ratio = Double(period) / Double(max(fastest, minimumPeriod))
        return min(maxScale, max(1, Int((ratio / aliasTolerance).rounded(.up))))
    }

    // swiftlint:disable:next function_body_length
    static func map(trace: TFMXSongTrace, notes: [TFMXNoteInstance]) throws -> Result {
        let memory = trace.memory
        var streams: [Stream] = []
        var streamIndex: [Stream: Int] = [:]
        var streamMacro: [Int] = []
        /// Frames of each stream its notes play; nil: all of it.
        var streamNeeded: [Int?] = []
        var soundings: [Sounding] = []
        /// The stream each voice plays on, with its segments and scale.
        var playing: [Int: (stream: Int, segments: [Segment], scale: Int)] = [:]
        var continued = 0, rendered = 0, flattened = 0, repeated = 0, scaled = 0

        func intern(_ stream: Stream, macro: Int, needed: Int?) -> Int {
            if let index = streamIndex[stream] {
                if let old = streamNeeded[index] { streamNeeded[index] = needed.map { max(old, $0) } }
                return index
            }
            streams.append(stream)
            streamMacro.append(macro)
            streamNeeded.append(needed)
            streamIndex[stream] = streams.count - 1
            return streams.count - 1
        }

        // Streams keep the converted song's time, whose whole-number tempo
        // runs a little off TFMX's: their envelopes stay in step.
        let seconds = trace.ticks.map { 2.5 / Double(TFMXSongBuilder.beatsPerMinute(tickSeconds: $0.seconds)) }
        for (index, note) in notes.enumerated() {
            try Task.checkCancellation()
            let states = trace.states[note.voice]
            let start = note.start, end = note.stop, release = note.release
            guard start < end, states[start].dma else { continue }
            let volumes = (start..<end).map { states[$0].dma ? states[$0].volume : 0 }
            let peak = volumes.max() ?? 0
            guard peak > 0 else { continue }
            let curve = volumes.map { ($0 * 64 + peak / 2) / peak }
            let duration = seconds[start..<end].reduce(0, +)
            var counts: [Int: Int] = [:]
            for tick in start..<release where states[tick].dma && states[tick].volume > 0 {
                counts[max(states[tick].period, minimumPeriod), default: 0] += 1
            }
            if counts.isEmpty, states[start].dma { counts[max(states[start].period, minimumPeriod)] = 1 }
            guard let period = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { continue }

            // A note that starts no sample continues the one playing, at
            // one pitch; one that bends it gets a stream of its own from
            // where Paula is.
            let bends = (start..<release).contains { states[$0].dma && step(states[$0].period, at: period) != 1 }
            if note.onset == nil, !bends, let running = playing[note.voice],
               let (frame, step) = frame(of: states[start], in: running.segments)
            {
                // The running stream's frames hold `scale` per byte at its
                // own main period, and its sample plays that much faster.
                let cellPeriod = Int((Double(period) * step * Double(running.scale)).rounded())
                soundings.append(Sounding(note: index, macro: note.macro, stream: running.stream, period: cellPeriod, peak: peak,
                                          curve: curve, offset: frame,
                                          reach: reach(seconds: duration, period: cellPeriod, scale: running.scale, from: frame)))
                continued += 1
                continue
            }
            let fastest = (start..<release).filter { states[$0].dma && states[$0].volume > 0 }
                .map { max(states[$0].period, minimumPeriod) }.min() ?? period
            var scale = bends ? Self.scale(period: period, fastest: fastest) : 1
            func baked(scale: Int) -> Rendering {
                render(states: states, seconds: seconds, blocks: trace.blocks[note.voice],
                       start: start, end: release, period: period, memory: memory, scale: scale)
            }
            var rendering = baked(scale: scale)
            if scale > 1, rendering.capped || rendering.repeats {
                // More frames per byte do not fit: one per byte bakes more of
                // the note before it repeats, if it can be baked at all.
                let plain = baked(scale: 1)
                if !plain.capped || rendering.capped { (rendering, scale) = (plain, 1) }
            }
            if rendering.capped {
                // Too long to bake the pitch changes in, with no stretch to
                // repeat: the note keeps its main pitch.
                rendering = render(states: states, seconds: seconds, blocks: trace.blocks[note.voice],
                                   start: start, end: release, period: period, memory: memory, ignoresPitch: true)
                scale = 1
                flattened += 1
            } else if rendering.repeats {
                repeated += 1
            }
            if scale > 1 { scaled += 1 }
            var stream = rendering.stream
            stream.scale = scale
            guard stream.bytes.contains(where: { $0 != 0 }) else { continue }
            let number = intern(stream, macro: note.macro, needed: rendering.needed)
            playing[note.voice] = (number, rendering.segments, scale)
            // The stream is silent where DMA was off between sounds: there
            // the envelope keeps its level, which notes then share more
            // often. After the last sound it falls to zero, as the stream
            // may stand for a longer one of the macro that goes on.
            var held = curve
            if let lastSound = (start..<min(rendering.through, end)).last(where: { states[$0].dma }) {
                for tick in stride(from: start + 1, to: lastSound, by: 1) where !states[tick].dma {
                    held[tick - start] = held[tick - start - 1]
                }
            }
            soundings.append(Sounding(note: index, macro: note.macro, stream: number, period: period, peak: peak,
                                      curve: held, offset: nil, reach: reach(seconds: duration, period: period, scale: scale)))
            rendered += 1
        }

        // A stream cut short by the next note plays as a longer one of the
        // same macro that starts with the same frames; one a later note
        // continues (9xx) keeps its own end.
        let continuedStreams = Set(soundings.filter { $0.offset != nil }.map(\.stream))
        var replacement = Array(streams.indices)
        for numbers in Dictionary(grouping: streams.indices, by: { streamMacro[$0] }).values {
            let ordered = numbers.sorted { (streams[$0].bytes.count, -$0) > (streams[$1].bytes.count, -$1) }
            for (position, number) in ordered.enumerated() {
                try Task.checkCancellation()
                guard let needed = streamNeeded[number], !continuedStreams.contains(number) else { continue }
                let bytes = streams[number].bytes
                let count = min(needed, bytes.count)
                if let longer = ordered[..<position].first(where: {
                    replacement[$0] == $0 && streams[$0].scale == streams[number].scale && streams[$0].bytes.count >= count
                        && streams[$0].bytes[..<count] == bytes[..<count]
                }) {
                    replacement[number] = longer
                }
            }
        }
        for index in soundings.indices { soundings[index].stream = replacement[soundings[index].stream] }

        // One sample per stream; envelope variants within it.
        var instruments: [Instrument] = []
        var plans: [Int: Plan] = [:]
        var report: [String] = []
        var ids = HippelDeterministicIDs()
        var approximated = 0
        let byStream = Dictionary(grouping: soundings, by: \.stream)
        let streamsOfMacro = Dictionary(grouping: byStream.keys, by: { streamMacro[$0] })
        for macro in streamsOfMacro.keys.sorted() {
            let numbers = streamsOfMacro[macro]!.sorted { byStream[$0]!.count > byStream[$1]!.count || (byStream[$0]!.count == byStream[$1]!.count && $0 < $1) }
            var noteCount = 0, variantCount = 0, frameCount = 0
            for (streamNumber, number) in numbers.enumerated() {
                try Task.checkCancellation()
                let members = byStream[number]!
                let variants = envelopeVariants(members)
                approximated += variants.reduce(0) { sum, variant in
                    sum + variant.members.filter { !compatible(variant.curve, $0.curve) }.count
                }
                let stream = streams[number]
                let frames = stream.bytes.map { Float($0) / 128 }
                for (variantNumber, variant) in variants.enumerated() {
                    var name = String(format: "Macro %02X", macro)
                    if numbers.count > 1 { name += " s\(streamNumber + 1)" }
                    if variants.count > 1 { name += " v\(variantNumber + 1)" }
                    // A variant whose notes end before the loop (or the end)
                    // keeps only what they reach.
                    let reach = variant.members.map(\.reach).max() ?? frames.count
                    let kept = reach < (stream.loopStart ?? frames.count) ? Array(frames.prefix(reach)) : frames
                    let loop = kept.count < frames.count ? nil : stream.loopStart.map { SampleLoop(startFrame: $0, endFrame: frames.count) }
                    let instrument = SampleInstrument(
                        id: ids.next(), name: name, color: color(macro),
                        metadata: SampleMetadata(frameCount: kept.count, sampleRate: rootSampleRate * Double(stream.scale), channelCount: 1),
                        frames: kept,
                        source: SampleSource(kind: .importedModule, detail: String(format: "TFMX macro %02X", macro)),
                        rootNote: Note(.c, octave: 4), loop: loop,
                        volumeEnvelope: HippelInstrumentMapper.volumeEnvelope(variant.curve))
                    instruments.append(.sample(instrument))
                    for member in variant.members {
                        plans[member.note] = Plan(instrument: instruments.count - 1, period: member.period, volume: member.peak,
                                                  offset: member.offset)
                    }
                    frameCount += kept.count
                }
                noteCount += members.count
                variantCount += variants.count
            }
            report.append(String(format: "Macro %02X: %d notes, ", macro, noteCount)
                + (numbers.count == 1 ? "1 sample" : "\(numbers.count) samples") + " of \(frameCount) bytes"
                + (variantCount > numbers.count ? ", \(variantCount) envelope variants" : ""))
        }
        if approximated > 0 {
            report.insert("\(approximated) notes play the nearest of \(maxVariants) volume envelopes their sample has room for",
                          at: 0)
        }
        if scaled > 0 {
            report.insert("\(scaled) notes that play well above their main pitch get more frames per byte", at: 0)
        }
        if flattened > 0 {
            report.insert("\(flattened) notes too long to bake their pitch changes into a sample keep their main pitch", at: 0)
        }
        if repeated > 0 {
            report.insert("\(repeated) notes too long to bake whole repeat a stretch of their pitch changes", at: 0)
        }
        if continued > 0 {
            report.insert("\(continued) notes change the pitch or volume of the sample playing on: they start it where Paula was (9xx)",
                          at: 0)
        }
        return Result(instruments: instruments, plans: plans, report: report)
    }

    // MARK: - Streams

    private static func bytes(of len: UInt16) -> UInt32 { (len == 0 ? 0x10000 : UInt32(len)) * 2 }

    /// The frame of `segments`' stream Paula is at, and its bytes per frame.
    static func frame(of state: TFMXSongTrace.VoiceState, in segments: [Segment]) -> (Int, Double)? {
        for segment in segments.reversed() where segment.lc == state.blockLC && segment.bytes == state.blockBytes {
            if segment.loops {
                return (segment.frame + Int(state.position / segment.step), segment.step)
            }
            let offset = (state.position - segment.position) / segment.step
            if offset >= -0.5, offset < Double(segment.count) {
                return (segment.frame + max(0, Int(offset.rounded(.down))), segment.step)
            }
        }
        return nil
    }

    /// The bytes per frame for a period, with pitch changes too small to
    /// hear (drift, the shallowest vibratos) left out so that notes share.
    private static func step(_ period: Int, at main: Int) -> Double {
        let ratio = Double(main) / Double(max(period, minimumPeriod))
        return abs(1200 * log2(ratio)) < pitchTolerance ? 1 : ratio
    }

    /// Paula reading one voice's bytes, one frame per `period` colour clocks.
    private struct Reader {
        let memory: TFMXMemoryHistory
        /// What SID macros have written over the samples in the tick read.
        var patches: [TFMXMemoryHistory.Patch] = []
        var lc: UInt32
        var len: UInt32
        var position: Double
        var step = 1.0
        var frames: [Int8] = []
        var segments: [Segment] = []
        /// The block playing: the frame it began at, and whether it was read
        /// whole, from its start, at one rate within the steady stretch.
        var blockFrame = 0
        var blockWhole: Bool
        var blockSteady = false

        init(memory: TFMXMemoryHistory, lc: UInt32, len: UInt32, position: Double) {
            self.memory = memory
            (self.lc, self.len, self.position) = (lc, len, position)
            blockWhole = position == 0
            open()
        }

        var byte: Int8 {
            let address = Int(lc) + Int(position)
            for patch in patches where patch.range.contains(address) {
                return Int8(bitPattern: patch.bytes[address - patch.range.lowerBound])
            }
            return address < memory.base.count ? Int8(bitPattern: memory.base[address]) : 0
        }

        /// Reads memory as it stands in `tick`.
        mutating func at(_ tick: Int) {
            if !memory.isStatic { patches = memory.patches(at: tick) }
        }

        mutating func open(loops: Bool = false) {
            if let last = segments.last, last.frame == frames.count { segments.removeLast() }
            segments.append(Segment(frame: frames.count, lc: lc, bytes: len, position: position, step: step, count: 0, loops: loops))
        }

        mutating func close() {
            if let last = segments.indices.last { segments[last].count = frames.count - segments[last].frame }
        }

        /// A block Paula started, or where it really is.
        mutating func jump(lc: UInt32, len: UInt32, position: Double) {
            close()
            (self.lc, self.len, self.position) = (lc, len, position)
            (blockFrame, blockWhole, blockSteady) = (frames.count, position == 0, false)
            open()
        }

        mutating func setStep(_ value: Double) {
            guard value != step else { return }
            close()
            step = value
            open()
            blockSteady = false
        }

        /// DMA off: Paula holds its place.
        mutating func silence(_ count: Int) {
            close()
            frames += repeatElement(0, count: count)
            open()
            blockWhole = false
        }

        /// Reads `count` frames, reloading `next` at each block end, unless
        /// `stops` says to stop there: then it returns true.
        mutating func read(_ count: Int, next: (UInt32, UInt32), steady: Bool, stops: Bool = false) -> Bool {
            for _ in 0..<count {
                frames.append(byte)
                position += step
                while position >= Double(len) {
                    position -= Double(len)
                    if stops { return true }
                    close()
                    (lc, len) = next
                    (blockFrame, blockWhole, blockSteady) = (frames.count, true, steady)
                    open()
                }
            }
            return false
        }

        /// Ends with one pass of the loop block, or none if it is silent.
        mutating func finish(loop: (lc: UInt32, len: UInt32), silent: Bool) -> Stream? {
            close()
            if silent { return trimmed(frames) }
            // The block just read was a whole steady pass of the loop, in
            // as many frames as it takes at this rate.
            if blockWhole, blockSteady, lc == loop.lc, len == loop.len, blockFrame < frames.count,
               abs(Double(frames.count - blockFrame) * step / Double(len) - 1) <= loopRateTolerance
            {
                if let index = segments.lastIndex(where: { $0.frame <= blockFrame }) { segments[index].loops = true }
                return Stream(bytes: frames, loopStart: blockFrame)
            }
            let loopFrames = loopPasses(bytes: loop.len, step: step).frames
            guard frames.count + loopFrames <= maxFrames else { return nil }
            (lc, len, position) = (loop.lc, loop.len, 0)
            let loopStart = frames.count
            open(loops: true)
            for _ in 0..<loopFrames {
                frames.append(byte)
                position += step
                if position >= Double(len) { position -= Double(len) }
            }
            close()
            return Stream(bytes: frames, loopStart: loopStart)
        }
    }

    /// How far the rate of a looped block may be off, as a ratio: about a
    /// cent. A block read at other than a byte a frame rarely fills whole
    /// frames: its loop takes as many passes as it needs, up to `maxPasses`.
    static let loopRateTolerance = 6e-4
    static let maxPasses = 64

    /// The fewest passes over a block of `bytes`, read `step` bytes a frame,
    /// that fill whole frames within `loopRateTolerance`, or else the
    /// passes up to `maxPasses` that come closest; and their frames.
    static func loopPasses(bytes: UInt32, step: Double) -> (passes: Int, frames: Int) {
        var best = (passes: 1, frames: 1, error: Double.infinity)
        for passes in 1...maxPasses {
            let exact = Double(passes) * Double(bytes) / step
            let frames = max(1, Int(exact.rounded()))
            let error = abs(Double(frames) / exact - 1)
            if error < best.error { best = (passes, frames, error) }
            if error <= loopRateTolerance { break }
        }
        return (best.passes, best.frames)
    }

    struct Rendering {
        var stream: Stream
        var segments: [Segment]
        /// Frames the note itself plays; nil when the stream ends on a loop
        /// that does not depend on how long the note lasts.
        var needed: Int?
        /// The stream got too long before it settled.
        var capped = false
        /// It got too long, and loops back over a stretch of what it
        /// rendered instead.
        var repeats = false
        /// The stream follows the registers to this tick (exclusive), DMA
        /// off as silence; it goes on as they stood before.
        var through: Int
    }

    /// Ticks at a note's end the search for a steady or repeating stretch may
    /// leave out: some replayers stop the macro on the tick the next note
    /// arrives.
    static let maxTail = 2

    /// Repeating stretches longer than this many ticks are not looked for.
    static let maxCycle = 128
    /// Passes of a repeating stretch rendered in search of a seamless loop.
    static let maxCycles = 64
    /// A loop of whole cycles that restart the sample or fall silent (a
    /// rhythm) may be this much longer or shorter than they are (whole
    /// frames rarely fit them exactly) before more cycles are tried: a held
    /// note's rhythm would otherwise drift against the song.
    static let maxLoopDrift = 1e-4
    /// Frames rendered in search of a loop that drifts less than the first.
    static let loopSearchFrames = 1 << 14
    /// Ticks a stream too long to bake whole must go on, after looping back,
    /// as the note goes on where the stream stops: then the seam is not
    /// heard. A loop is at least a quarter of the ticks rendered.
    static let seamTicks = 8

    /// Paula's bytes from `start` to `end`, one per `period` colour clocks.
    /// Once the registers hold still, the stream ends with one pass of the
    /// loop they hold (none if it is silent); once they repeat (a vibrato,
    /// a sweep back and forth), with whole cycles of them, looped where
    /// Paula's position comes round best. Either way it no longer depends on
    /// how long the note lasts. Otherwise it goes on as the registers stand
    /// at `end`, and only its first `needed` frames are the note's own. A
    /// stream that gets too long first (a sweep that never settles) loops
    /// back over a stretch of itself the note goes on like, if it has one.
    // swiftlint:disable:next function_body_length cyclomatic_complexity function_parameter_count
    static func render(states: [TFMXSongTrace.VoiceState], seconds: [Double], blocks: [TFMXSongTrace.Block],
                       start: Int, end: Int, period: Int, memory: TFMXMemoryHistory, ignoresPitch: Bool = false,
                       cycles: Bool = true, scale: Int = 1) -> Rendering
    {
        struct Key: Hashable {
            var dma: Bool
            var step: Double
            var lc: UInt32
            var len: UInt16
            var restart: Bool
            var wait: Double
            /// What the memory the voice reads holds.
            var memory: [Int32]
        }
        let restarts = Set(blocks.lazy.filter { $0.started && $0.tick > start && $0.tick < end }.map(\.tick))
        func stepAt(_ tick: Int) -> Double { (ignoresPitch ? 1 : step(states[tick].period, at: period)) / Double(scale) }
        /// Frames a second.
        let rate = TFMXPaula.clock * Double(scale) / Double(period)
        let keys = (start..<end).map { tick in
            let state = states[tick]
            // With DMA off Paula reads nothing: the registers do not matter.
            guard state.dma else {
                return Key(dma: false, step: 0, lc: 0, len: 0, restart: restarts.contains(tick), wait: 0, memory: [])
            }
            let reads = [Int(state.blockLC)..<Int(state.blockLC) + Int(state.blockBytes),
                         Int(state.lc)..<Int(state.lc) + Int(bytes(of: state.len))]
            return Key(dma: state.dma, step: stepAt(tick), lc: state.lc, len: state.len, restart: restarts.contains(tick),
                       wait: state.wait, memory: memory.signature(reads, at: tick))
        }
        func key(_ tick: Int) -> Key { keys[tick - start] }

        // From `from` to `through` the registers hold still (`cycle` 1) or
        // repeat every `cycle` ticks; `through` leaves out a tick or two at
        // the end when that makes the stretch much longer.
        func stretch(to end: Int) -> (from: Int, cycle: Int) {
            var from = end - 1
            while from > start, !key(from).restart, key(from - 1) == key(end - 1) { from -= 1 }
            var cycle = 1
            if cycles, from > start {
                for length in 2...maxCycle where end - start >= 2 * length {
                    var first = end - length
                    while first > start, key(first - 1) == key(first - 1 + length), seconds[first - 1] == seconds[first - 1 + length] {
                        first -= 1
                    }
                    if end - first >= 2 * length, first < from { (from, cycle) = (first, length) }
                }
            }
            return (from, cycle)
        }
        var (from, cycle) = stretch(to: end)
        var through = end
        for tail in 1...maxTail where end - tail - start >= 4 {
            let candidate = stretch(to: end - tail)
            if candidate.from + 1 < from, end - tail - candidate.from >= max(4, 2 * candidate.cycle) {
                (from, cycle, through) = (candidate.from, candidate.cycle, end - tail)
            }
        }
        let last = key(through - 1)
        let loop = (lc: last.lc, len: bytes(of: last.len))
        let silentLoop = !last.dma || (0..<Int(loop.len)).allSatisfy { memory.byte(at: Int(loop.lc) + $0, tick: through - 1) == 0 }

        var reader = Reader(memory: memory, lc: states[start].blockLC, len: states[start].blockBytes,
                            position: states[start].position)
        var carry = 0.0
        func frameCount(_ tick: Int) -> Int {
            carry += seconds[tick] * rate
            let count = Int(carry)
            carry -= Double(count)
            return count
        }
        /// Where each tick rendered one by one starts in the stream.
        var tickFrames: [Int] = []
        func capped() -> Rendering {
            if !ignoresPitch, let repeated = repeatedStretch() { return repeated }
            return Rendering(stream: trimmed(reader.frames), segments: reader.segments, needed: reader.frames.count, capped: true,
                             through: start)
        }
        /// A stream too long to bake whole loops back from the start of a
        /// late tick to an earlier one from which the registers, and the
        /// block Paula reads, go on as they do from the late one for
        /// `seamTicks`: the longest such loop of at least a quarter of the
        /// ticks rendered. Its end moves to where Paula reads what it read
        /// at its start, if that is near.
        func repeatedStretch() -> Rendering? {
            struct Tick: Hashable {
                var key: Key
                var block: UInt32
                var bytes: UInt32
            }
            var numbers: [Tick: Int] = [:]
            let ids = (start..<end).map { tick -> Int in
                let value = Tick(key: key(tick), block: states[tick].blockLC, bytes: states[tick].blockBytes)
                if let number = numbers[value] { return number }
                numbers[value] = numbers.count
                return numbers.count - 1
            }
            let count = tickFrames.count
            let shortest = max(1, count / 4)
            var best: (start: Int, end: Int)?
            for late in stride(from: count - 1, through: shortest, by: -1) where late + seamTicks <= ids.count {
                if let best, late <= best.end - best.start { break }
                for early in 0...(late - shortest) {
                    if let best, late - early <= best.end - best.start { break }
                    if (0..<seamTicks).allSatisfy({ ids[early + $0] == ids[late + $0] }) {
                        best = (early, late)
                        break
                    }
                }
            }
            guard let best else { return nil }
            reader.close()
            let loopStart = tickFrames[best.start]
            let limit = max(1, Int(seconds[start + best.end] * rate / 16))
            let loopEnd = seamFrame(from: loopStart, near: tickFrames[best.end], within: limit, in: reader.segments)
                .flatMap { $0 <= reader.frames.count ? $0 : nil } ?? tickFrames[best.end]
            guard loopEnd > loopStart, reader.frames[loopStart..<loopEnd].contains(where: { $0 != 0 }) else { return nil }
            let segments = reader.segments.filter { $0.frame < loopEnd }.map { segment in
                var segment = segment
                segment.count = min(segment.count, loopEnd - segment.frame)
                return segment
            }
            return Rendering(stream: Stream(bytes: Array(reader.frames.prefix(loopEnd)), loopStart: loopStart), segments: segments,
                             needed: nil, repeats: true, through: end)
        }
        /// The frames of a tick before Paula starts reading: silence.
        func wait(_ state: TFMXSongTrace.VoiceState, _ count: Int) -> Int {
            guard state.dma, state.wait > 0 else { return 0 }
            let quiet = min(count, Int((Double(count) * state.wait).rounded()))
            if quiet > 0 { reader.silence(quiet) }
            return quiet
        }

        for tick in start..<(cycle == 1 ? through : from) {
            let state = states[tick]
            tickFrames.append(reader.frames.count)
            reader.at(tick)
            let count = frameCount(tick)
            let quiet = wait(state, count)
            if key(tick).restart || reader.lc != state.blockLC || reader.len != state.blockBytes {
                reader.jump(lc: state.blockLC, len: state.blockBytes, position: state.position)
            }
            guard state.dma else {
                reader.silence(count)
                continue
            }
            reader.setStep(stepAt(tick))
            let steady = cycle == 1 && tick >= from
            if !steady { reader.blockSteady = false }
            let next = (state.lc, bytes(of: state.len))
            if reader.read(count - quiet, next: next, steady: steady, stops: steady && next == loop) {
                guard let stream = reader.finish(loop: loop, silent: silentLoop) else { return capped() }
                return Rendering(stream: stream, segments: reader.segments, needed: nil, through: through)
            }
            if reader.frames.count >= maxFrames { return capped() }
        }

        guard cycle > 1 else {
            // On as the registers stand at the end, to the loop's next start.
            reader.close()
            let needed = reader.frames.count
            guard last.dma else {
                return Rendering(stream: trimmed(reader.frames), segments: reader.segments, needed: needed, through: through)
            }
            reader.at(through - 1)
            reader.setStep(stepAt(through - 1))
            reader.open()
            while reader.frames.count < maxFrames {
                if reader.read(1, next: loop, steady: true, stops: true) { break }
            }
            reader.blockSteady = reader.blockSteady && reader.lc == loop.lc && reader.len == loop.len
            guard reader.frames.count < maxFrames, let stream = reader.finish(loop: loop, silent: silentLoop) else { return capped() }
            return Rendering(stream: stream, segments: reader.segments, needed: needed, through: through)
        }

        // Whole cycles, until one ends where the stream can loop back to an
        // earlier cycle start: a sixteenth of a tick either side of the
        // cycle's end, which leaves the macro's timing as it was, Paula
        // reads that start's block at the position it had there. A rhythm
        // takes the seam whose length fits its cycles best.
        var starts: [Int] = []
        var seam: (start: Int, end: Int)?
        var seamDrift = Double.infinity
        let cycleFrames = (from..<from + cycle).reduce(0.0) { $0 + seconds[$1] * rate }
        let rhythm = (from..<from + cycle).contains { key($0).restart || !key($0).dma }
        let allowedDrift = rhythm ? maxLoopDrift : .infinity
        let limit = max(1, Int(seconds[from] * rate / 16))
        rounds: for round in 0...maxCycles {
            if round >= 2 {
                // The cycle after the one ending now is rendered too.
                reader.close()
                let end = starts[round - 1]
                for (index, start) in starts[..<(round - 1)].enumerated() {
                    let candidate: (start: Int, end: Int)
                    // Silence loops back to silence.
                    if reading(at: start, in: reader.segments) == nil, reading(at: end, in: reader.segments) == nil {
                        candidate = (start, end)
                    } else if let frame = seamFrame(from: start, near: end, within: limit, in: reader.segments) {
                        candidate = (start, frame)
                    } else {
                        continue
                    }
                    let exact = Double(round - 1 - index) * cycleFrames
                    let drift = abs(Double(candidate.end - candidate.start) - exact) / max(exact, 1)
                    if drift < seamDrift { (seam, seamDrift) = (candidate, drift) }
                    if drift <= allowedDrift { break rounds }
                }
                if seam != nil, reader.frames.count >= loopSearchFrames { break rounds }
            }
            starts.append(reader.frames.count)
            if round == maxCycles || reader.frames.count >= maxFrames { break }
            for offset in 0..<cycle {
                let tick = from + round * cycle + offset
                let source = tick < through ? tick : from + (tick - from) % cycle
                let state = states[source]
                reader.at(source)
                let count = frameCount(source)
                let quiet = wait(state, count)
                if key(source).restart || (tick < through && (reader.lc != state.blockLC || reader.len != state.blockBytes)) {
                    reader.jump(lc: state.blockLC, len: state.blockBytes, position: state.position)
                }
                guard state.dma else {
                    reader.silence(count)
                    continue
                }
                reader.setStep(stepAt(source))
                _ = reader.read(count - quiet, next: (state.lc, bytes(of: state.len)), steady: false)
            }
        }
        reader.close()
        // Without a seam, the cycle starts where Paula's positions come closest.
        if seam == nil {
            var error = Double.infinity
            for (index, end) in starts.enumerated() {
                guard let late = reading(at: end, in: reader.segments) else { continue }
                for start in starts[..<index] {
                    guard let early = reading(at: start, in: reader.segments), early.lc == late.lc, early.len == late.len,
                          abs(early.position - late.position) < error else { continue }
                    (error, seam) = (abs(early.position - late.position), (start, end))
                }
            }
        }
        // Without one, the stream follows the registers to the end.
        guard let seam, seam.end > seam.start else {
            return render(states: states, seconds: seconds, blocks: blocks, start: start, end: end, period: period, memory: memory,
                          ignoresPitch: ignoresPitch, cycles: false, scale: scale)
        }
        let (loopStart, loopEnd) = seam
        let segments = reader.segments.filter { $0.frame < loopEnd }.map { segment in
            var segment = segment
            segment.count = min(segment.count, loopEnd - segment.frame)
            return segment
        }
        let frames = Array(reader.frames.prefix(loopEnd))
        if frames[loopStart...].allSatisfy({ $0 == 0 }) {
            return Rendering(stream: trimmed(Array(frames.prefix(loopStart))), segments: segments, needed: nil, through: through)
        }
        return Rendering(stream: Stream(bytes: frames, loopStart: loopStart), segments: segments, needed: nil, through: through)
    }

    /// The index of the last segment starting at or before `frame`, if any.
    private static func segmentIndex(at frame: Int, in segments: [Segment]) -> Int? {
        var low = 0, high = segments.count
        while low < high {
            let middle = (low + high) / 2
            if segments[middle].frame <= frame { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? low - 1 : nil
    }

    /// The block Paula reads at `frame`, and its position in it.
    private static func reading(at frame: Int, in segments: [Segment]) -> (lc: UInt32, len: UInt32, position: Double)? {
        guard let index = segmentIndex(at: frame, in: segments) else { return nil }
        let segment = segments[index]
        guard frame < segment.frame + segment.count else { return nil }
        return (segment.lc, segment.bytes, segment.position + Double(frame - segment.frame) * segment.step)
    }

    /// The frame within `limit` of `frame` at which Paula reads what it read
    /// at `start`: a stream ending there loops back to `start` seamlessly.
    private static func seamFrame(from start: Int, near frame: Int, within limit: Int, in segments: [Segment]) -> Int? {
        guard let early = reading(at: start, in: segments) else { return nil }
        var best: Int?
        var index = segmentIndex(at: frame - limit, in: segments) ?? 0
        while index < segments.count, segments[index].frame <= frame + limit {
            let segment = segments[index]
            index += 1
            guard segment.lc == early.lc, segment.bytes == early.len, segment.count > 0 else { continue }
            let offset = ((early.position - segment.position) / segment.step).rounded()
            guard offset >= 0, offset < Double(segment.count) else { continue }
            let candidate = segment.frame + Int(offset)
            guard candidate > start, abs(candidate - frame) <= limit else { continue }
            if best.map({ abs(candidate - frame) < abs($0 - frame) }) ?? true { best = candidate }
        }
        return best
    }

    /// Without the silence at the end.
    fileprivate static func trimmed(_ frames: [Int8]) -> Stream {
        let end = (frames.lastIndex { $0 != 0 } ?? -1) + 1
        return Stream(bytes: Array(frames.prefix(max(1, end))), loopStart: nil)
    }

    // MARK: - Envelopes

    /// Two curves agree for as long as both last.
    private static func compatible(_ a: [Int], _ b: [Int]) -> Bool {
        zip(a, b).allSatisfy { abs($0 - $1) <= curveTolerance }
    }

    /// Notes of one stream, grouped by volume curve: notes whose curves
    /// agree share an envelope variant. Past `maxVariants`, the group whose
    /// notes a neighbour's curve changes least (volume steps over all their
    /// ticks) joins it, again and again, so the curves most of the music
    /// plays stay exact. A group takes the longer curve of the two: every
    /// note still has its envelope to its end.
    private static func envelopeVariants(_ members: [Sounding]) -> [(curve: [Int], members: [Sounding])] {
        struct Group {
            var curve: [Int]
            /// How many of the notes reach each tick of the curve.
            var notes: [Int]
            var members: [Sounding]
        }
        var groups: [Group] = []
        for member in members.sorted(by: { ($0.curve.count, $1.note) > ($1.curve.count, $0.note) }) {
            if let match = groups.indices.first(where: { compatible(groups[$0].curve, member.curve) }) {
                groups[match].members.append(member)
                for tick in member.curve.indices { groups[match].notes[tick] += 1 }
            } else {
                groups.append(Group(curve: member.curve, notes: Array(repeating: 1, count: member.curve.count), members: [member]))
            }
        }
        guard groups.count > maxVariants else { return groups.map { ($0.curve, $0.members) } }

        /// What the notes of `group` lose on `target`'s curve; past its end
        /// they keep their own.
        func cost(_ group: Group, onto target: Group) -> Int {
            var sum = 0
            for tick in 0..<min(group.curve.count, target.curve.count) {
                sum += group.notes[tick] * abs(group.curve[tick] - target.curve[tick])
            }
            return sum
        }
        func merge(_ group: Group, into target: inout Group) {
            if group.curve.count > target.curve.count {
                target.curve += group.curve[target.curve.count...]
                target.notes += Array(repeating: 0, count: group.curve.count - target.notes.count)
            }
            for tick in group.notes.indices { target.notes[tick] += group.notes[tick] }
            target.members += group.members
        }

        // Many groups: the ones with the most note ticks take in the rest.
        if groups.count > maxGroups {
            let weights = groups.map { $0.notes.reduce(0, +) }
            let kept = groups.indices.sorted { (weights[$0], -$0) > (weights[$1], -$1) }.prefix(maxGroups).sorted()
            for index in groups.indices where !kept.contains(index) {
                let target = kept.min { (cost(groups[index], onto: groups[$0]), $0) < (cost(groups[index], onto: groups[$1]), $1) }!
                merge(groups[index], into: &groups[target])
            }
            groups = kept.map { groups[$0] }
        }
        var costs = groups.map { group in groups.map { cost(group, onto: $0) } }
        while groups.count > maxVariants {
            var best: (cost: Int, from: Int, into: Int)?
            for from in groups.indices {
                for into in groups.indices where into != from && (best == nil || costs[from][into] < best!.cost) {
                    best = (costs[from][into], from, into)
                }
            }
            let (_, from, into) = best!
            merge(groups[from], into: &groups[into])
            for other in groups.indices {
                costs[into][other] = cost(groups[into], onto: groups[other])
                costs[other][into] = cost(groups[other], onto: groups[into])
            }
            groups.remove(at: from)
            costs.remove(at: from)
            for row in costs.indices { costs[row].remove(at: from) }
        }
        return groups.map { ($0.curve, $0.members) }
    }

    private static func color(_ macro: Int) -> InstrumentColor {
        let order = InstrumentColor.automaticAssignmentOrder
        return order[macro % order.count]
    }
}
