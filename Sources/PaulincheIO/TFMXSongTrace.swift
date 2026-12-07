import Foundation

/// One pass of a TFMX sub-song as the replayer plays it, tick by tick: what
/// each voice's Paula registers hold, the sample blocks Paula starts, and
/// the pattern events behind them. The converter works from this.
struct TFMXSongTrace {
    struct Tick: Sendable {
        /// Seconds the tick lasts.
        var seconds: Double
        /// The tracks were read in this tick: a row starts.
        var readsRows: Bool
        var line: Int
        /// Pattern lines loaded so far: a change starts a song position.
        var lineLoads: Int
        var sevenVoices: Bool
    }

    struct VoiceState: Equatable, Sendable {
        var period: Int
        /// As Paula plays it: 0-64.
        var volume: Int
        var dma: Bool
        var lc: UInt32
        var len: UInt16
        /// The block Paula plays as the tick's audio starts, and how many
        /// bytes of it it has played.
        var blockLC: UInt32
        var blockBytes: UInt32
        var position: Double
        /// The share of the tick that passes before Paula starts reading: in
        /// 7V the replayer's DMA starts come late in the tick.
        var wait: Double = 0
    }

    /// A block Paula started during a tick's audio (`started`: by DMA on;
    /// otherwise the loop reload at the end of the block before).
    struct Block: Equatable, Sendable {
        var tick: Int
        var lc: UInt32
        var bytes: UInt32
        var started: Bool
    }

    let module: TFMXModule
    let variant: TFMXVariant
    let subSong: TFMXModule.SubSong
    /// Its index among the song's playable sub-songs.
    let subSongIndex: Int
    var ticks: [Tick] = []
    /// `states[voice][tick]`: the registers after each tick, as its audio starts.
    var states: [[VoiceState]] = Array(repeating: [], count: 8)
    var blocks: [[Block]] = Array(repeating: [], count: 8)
    /// Pattern events, with `tick` the index of the tick they happened in.
    var events: [TFMXVoiceEvent] = []
    /// The sample memory Paula reads in each tick.
    var memory: TFMXMemoryHistory
    /// The pass ended by looping back, not by the song stopping.
    var loops = false
    var sevenVoices: Bool { ticks.contains { $0.sevenVoices } }

    init(module: TFMXModule, subSong: Int, maximumSeconds: Double = 1_200) throws {
        guard module.subSongs.indices.contains(subSong) else { throw TFMXImportError.noSubSong(subSong) }
        self.module = module
        variant = TFMXVariant.detect(module)
        self.subSong = module.subSongs[subSong]
        subSongIndex = subSong
        let paula = TFMXPaula(memory: module.smpl)
        let replayer = TFMXReplayer(module: module, behaviour: TFMXBehaviour(variant, module: module), paula: paula)
        replayer.events = []
        replayer.start(self.subSong)
        var time = 0.0
        var writes: [[TFMXMemoryHistory.Patch]] = []
        // 7V: voices 4-7 as the block mixed last tick plays them. The mixer
        // takes a voice's registers a tick after the replayer writes them,
        // a new note's at once, and its volume without the master volume.
        var heard: [VoiceState]?
        let silent = VoiceState(period: 428, volume: 0, dma: false, lc: 0, len: 1, blockLC: 0, blockBytes: 2, position: 0)
        while !replayer.ended, time < maximumSeconds {
            try Task.checkCancellation()
            paula.blockLog = []
            paula.writeLog = []
            paula.mixLog = []
            replayer.tick()
            if replayer.loops > 0 {
                loops = true
                break
            }
            let index = ticks.count
            let seconds = replayer.tickSeconds()
            let mixing = paula.sevenVoices
            for voice in 0..<8 {
                if mixing, voice >= 4 {
                    states[voice].append(heard?[voice - 4] ?? silent)
                    continue
                }
                let c = paula.channels[voice]
                states[voice].append(VoiceState(period: Int(c.per), volume: min(c.vol, 64), dma: c.dma, lc: c.lc, len: c.len,
                                                blockLC: c.blockLC, blockBytes: c.blockBytes, position: c.pos,
                                                wait: c.dma && c.delay > 0 ? min(1, c.delay / seconds) : 0))
            }
            writes.append((paula.writeLog ?? []).map { TFMXMemoryHistory.Patch(range: $0, bytes: Array(paula.memory[$0])) })
            paula.advance(seconds)
            time += seconds
            ticks.append(Tick(seconds: seconds, readsRows: replayer.readRows, line: replayer.line,
                              lineLoads: replayer.lineLoads, sevenVoices: replayer.sevenVoices))
            for block in paula.blockLog ?? [] where !(mixing && block.voice >= 4) {
                blocks[block.voice].append(Block(tick: index, lc: block.lc, bytes: block.bytes, started: block.started))
            }
            if let mix = paula.mixLog?.last {
                heard = mix.map {
                    VoiceState(period: $0.per, volume: $0.vol, dma: $0.on, lc: $0.nextLC, len: $0.nextLen, blockLC: $0.lc,
                               blockBytes: $0.bytes, position: $0.position)
                }
                for (offset, state) in mix.enumerated() where state.started {
                    blocks[4 + offset].append(Block(tick: index + 1, lc: state.lc, bytes: state.bytes, started: true))
                }
            } else {
                heard = nil
            }
            for var event in replayer.events ?? [] {
                event.tick = index
                events.append(event)
            }
            replayer.events = []
        }
        memory = TFMXMemoryHistory(base: module.smpl, writes: writes)
    }

    /// The tick index of every row start.
    var rowTicks: [Int] { ticks.indices.filter { ticks[$0].readsRows } }
}

/// The sample memory Paula reads in each tick: the module's samples, with
/// the stretches SID macros rewrite as they stand after the tick's macros.
struct TFMXMemoryHistory: Sendable {
    struct Patch: Sendable {
        var range: Range<Int>
        var bytes: [UInt8]
    }

    let base: [UInt8]
    /// The stretches some tick rewrites, apart from each other.
    private(set) var ranges: [Range<Int>] = []
    /// Each stretch's distinct contents; the first is the samples'.
    private(set) var contents: [[[UInt8]]] = []
    /// `versions[tick][stretch]`: an index into the stretch's contents.
    private(set) var versions: [[Int32]] = []

    /// `writes[tick]`: what the tick's macros wrote, in order.
    init(base: [UInt8], writes: [[Patch]] = []) {
        self.base = base
        for range in writes.joined().map(\.range).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = ranges.last, range.lowerBound < last.upperBound {
                ranges[ranges.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                ranges.append(range)
            }
        }
        guard !ranges.isEmpty else { return }
        var current = ranges.map { Array(base[$0]) }
        contents = current.map { [$0] }
        var known: [[[UInt8]: Int32]] = current.map { [$0: 0] }
        var version = Array(repeating: Int32(0), count: ranges.count)
        versions.reserveCapacity(writes.count)
        for patches in writes {
            var changed = Set<Int>()
            for patch in patches {
                guard let stretch = ranges.firstIndex(where: { $0.contains(patch.range.lowerBound) }) else { continue }
                let offset = patch.range.lowerBound - ranges[stretch].lowerBound
                current[stretch].replaceSubrange(offset..<offset + patch.bytes.count, with: patch.bytes)
                changed.insert(stretch)
            }
            for stretch in changed {
                if let index = known[stretch][current[stretch]] {
                    version[stretch] = index
                } else {
                    version[stretch] = Int32(contents[stretch].count)
                    known[stretch][current[stretch]] = version[stretch]
                    contents[stretch].append(current[stretch])
                }
            }
            versions.append(version)
        }
    }

    /// True if no tick rewrites memory.
    var isStatic: Bool { ranges.isEmpty }

    /// The stretches that differ from the samples in `tick`.
    func patches(at tick: Int) -> [Patch] {
        guard !ranges.isEmpty, versions.indices.contains(tick) else { return [] }
        return ranges.indices.compactMap { stretch in
            let version = Int(versions[tick][stretch])
            return version == 0 ? nil : Patch(range: ranges[stretch], bytes: contents[stretch][version])
        }
    }

    func byte(at address: Int, tick: Int) -> UInt8 {
        if !ranges.isEmpty, versions.indices.contains(tick),
           let stretch = ranges.firstIndex(where: { $0.contains(address) })
        {
            return contents[stretch][Int(versions[tick][stretch])][address - ranges[stretch].lowerBound]
        }
        return address < base.count ? base[address] : 0
    }

    /// What the stretches overlapping `reads` hold in `tick`: equal
    /// signatures read equal bytes there.
    func signature(_ reads: [Range<Int>], at tick: Int) -> [Int32] {
        guard !ranges.isEmpty, versions.indices.contains(tick) else { return [] }
        var result: [Int32] = []
        for stretch in ranges.indices where reads.contains(where: { $0.overlaps(ranges[stretch]) }) {
            result += [Int32(stretch), versions[tick][stretch]]
        }
        return result
    }
}
