import Foundation

/// Paula as far as TFMX uses it, after TFMXreplay by James Chapman (MIT
/// licence), `docs/TFMX-format.md` sections 8 and 11.
///
/// Paula plays `len` words from `lc`, one byte per `per` colour clocks. When
/// a block ends it reloads whatever `lc` and `len` hold at that moment, so
/// register changes made while a voice plays take effect at the next loop
/// point; starting DMA latches them at once. Both events raise the voice's
/// audio interrupt, which macro 1A counts. In 7-voice mode hardware voice 3
/// plays a software mix of voices 4 to 7, block by block.
///
/// The output is per voice, unfiltered and without interpolation.
final class TFMXPaula {
    static let clock = 3_546_895.0
    private static let minimumPeriod = 113
    private static let mixFraction: UInt32 = 11
    private static let mixMinimumBytes: UInt32 = 64

    struct Channel {
        // Registers as the replayer writes them; `lc` is a byte offset into smpl.
        var lc: UInt32 = 0
        var len: UInt16 = 1
        var per: UInt16 = 428
        var vol = 0
        var dma = false
        // The block Paula latched, and the position in it in bytes.
        var blockLC: UInt32 = 0
        var blockBytes: UInt32 = 2
        var pos = 0.0
        /// Seconds until a DMA start takes effect (7V: after the mixing).
        var delay = 0.0
        /// DMA starts and block ends: the audio interrupt.
        var blockStarts: UInt32 = 0
        // 7V: voices 4-7 as the mixer sees them.
        var mixLC: UInt32 = 0
        var mixBytes: UInt32 = 2
        var mixPos: UInt32 = 0
        var mixNextLC: UInt32 = 0
        var mixNextLen: UInt16 = 1
        var mixPer = 428
        var mixOn = false
        var mixHeld = false
        var mixVol = 0
        /// The voice's volume without the master volume.
        var mixVolume = 0
        /// DMA started since the mixer last mixed the voice.
        var mixStarted = false
    }

    /// 7V: a mixed voice as the mixer is about to mix it, for the block
    /// hardware voice 3 plays next tick.
    struct MixState: Equatable, Sendable {
        /// Mixed and stepping: DMA on (not held), its block long enough.
        var on: Bool
        /// Its DMA started since the block before was mixed.
        var started: Bool
        var per: Int
        /// 0-63: the mixer's volume table has 64 entries.
        var vol: Int
        /// The block it reads, and the position in it in bytes.
        var lc: UInt32
        var bytes: UInt32
        var position: Double
        /// The block it reads next.
        var nextLC: UInt32
        var nextLen: UInt16
    }

    /// A block Paula started: a DMA start (`started`) or a loop reload.
    struct Block: Equatable, Sendable {
        var voice: Int
        var lc: UInt32
        var bytes: UInt32
        var started: Bool
    }

    /// Chip memory: smpl, which SID macros also write into.
    var memory: [UInt8]
    /// Every block started, if set.
    var blockLog: [Block]?
    /// The stretches of memory the replayer rewrote, if set.
    var writeLog: [Range<Int>]?
    /// 7V: voices 4-7 at each mix, if set.
    var mixLog: [[MixState]]?
    private(set) var channels: [Channel] = []
    private(set) var sevenVoices = false

    // The 7V mix per mixed voice (4-7): the block before, the block
    // playing, the next one, and the position in the middle one.
    private var mixOld: [[Int]] = []
    private var mixFront: [[Int]] = []
    private var mixBack: [[Int]] = []
    private var mixPlay = 0.0
    private var mixPeriod = 199

    init(memory: [UInt8]) {
        self.memory = memory
        reset(channels: 8)
    }

    func reset(channels count: Int) {
        channels = Array(repeating: Channel(), count: count)
        sevenVoices = false
        mixOld = Array(repeating: [], count: 4)
        mixFront = Array(repeating: [], count: 4)
        mixBack = Array(repeating: [], count: 4)
        mixPlay = 0
    }

    func setSevenVoices(_ on: Bool) { sevenVoices = on }

    func setLC(_ voice: Int, _ value: UInt32) { channels[voice].lc = value }
    func setLen(_ voice: Int, _ value: UInt16) { channels[voice].len = value }
    func setPer(_ voice: Int, _ value: UInt16) { channels[voice].per = value }
    /// VOL has 7 bits: 64-127 are full volume, higher values wrap.
    func setVol(_ voice: Int, _ value: UInt32) { channels[voice].vol = Int(value & 0x7F) }
    func setMixVolume(_ voice: Int, _ value: Int) { channels[voice].mixVolume = value }

    private static func bytes(of len: UInt16) -> UInt32 { (len == 0 ? 0x10000 : UInt32(len)) * 2 }

    /// `delay` seconds pass before the sample starts (the replayer's DMA
    /// write comes that far into the tick).
    func dmaOn(_ voice: Int, delay: Double = 0) {
        var c = channels[voice]
        guard !c.dma else { return }
        c.delay = delay
        if sevenVoices, voice >= 4 {
            // The mixer's first byte is the sample's second.
            c.mixLC = c.mixNextLC
            c.mixBytes = Self.bytes(of: c.mixNextLen)
            c.mixPos = (1 << Self.mixFraction) - 1
            c.mixOn = true
            c.mixHeld = false
            c.mixStarted = true
        }
        c.dma = true
        c.blockLC = c.lc
        c.blockBytes = Self.bytes(of: c.len)
        c.pos = 0
        c.blockStarts &+= 1
        channels[voice] = c
        blockLog?.append(Block(voice: voice, lc: c.blockLC, bytes: c.blockBytes, started: true))
    }

    func dmaOff(_ voice: Int) {
        channels[voice].dma = false
    }

    private func nextBlock(_ c: inout Channel, voice: Int) {
        c.blockLC = c.lc
        c.blockBytes = Self.bytes(of: c.len)
        c.blockStarts &+= 1
        blockLog?.append(Block(voice: voice, lc: c.blockLC, bytes: c.blockBytes, started: false))
    }

    private func sampleAt(_ c: Channel, _ index: UInt32) -> Float {
        // Past the block's end, the next block (whatever lc holds now) follows.
        let address: UInt32 = index < c.blockBytes
            ? c.blockLC &+ index
            : c.lc &+ (index - c.blockBytes) % Self.bytes(of: c.len)
        guard Int(address) < memory.count else { return 0 }
        return Float(Int8(bitPattern: memory[Int(address)])) / 128
    }

    private func step(_ c: inout Channel, _ samples: Double, voice: Int) {
        c.pos += samples
        while c.pos >= Double(c.blockBytes) {
            c.pos -= Double(c.blockBytes)
            nextBlock(&c, voice: voice)
        }
    }

    private func rate(_ c: Channel) -> Double {
        Self.clock / Double(max(Int(c.per), Self.minimumPeriod))
    }

    /// Advances every voice by `seconds` without producing sound.
    func advance(_ seconds: Double) {
        for index in channels.indices where channels[index].dma {
            var c = channels[index]
            var t = seconds
            if c.delay > 0 {
                let d = min(c.delay, t)
                c.delay -= d
                t -= d
            }
            step(&c, t * rate(c), voice: index)
            channels[index] = c
        }
        mixPlay += seconds * Self.clock / Double(mixPeriod)
    }

    /// 7V: a macro's DMA on; a new note reaches the mixer as it is now.
    func mixLatch(_ voice: Int, period: Int, volume: Int) {
        channels[voice].mixNextLC = channels[voice].lc
        channels[voice].mixNextLen = channels[voice].len
        channels[voice].mixPer = period != 0 ? period : Int(channels[voice].per)
        channels[voice].mixVol = volume
    }

    /// 7V, once a tick: the block mixed last tick starts playing on hardware
    /// voice 3, and the next is mixed from the voices as they are now:
    /// `mixed` bytes at `period`, of which the first `bytes` are played,
    /// then `silence` bytes of nothing.
    func mixBlock(bytes: Int, period: Int, mixed: Int, silence: Int = 0) {
        mixPlay = mixFront[0].isEmpty ? 0 : mixPlay - Double(mixFront[0].count)
        mixOld = mixFront
        mixFront = mixBack
        mixPeriod = period
        var sums = Array(repeating: [Int](repeating: 0, count: max(bytes, mixed)), count: 4)
        mixLog?.append((4..<8).map { voice in
            guard voice < channels.count else {
                return MixState(on: false, started: false, per: 428, vol: 0, lc: 0, bytes: 2, position: 0, nextLC: 0, nextLen: 1)
            }
            let c = channels[voice]
            return MixState(on: c.mixOn && !c.mixHeld && c.mixBytes >= Self.mixMinimumBytes, started: c.mixStarted,
                            per: c.mixPer, vol: min(max(c.mixVol, 0), 63), lc: c.mixLC, bytes: c.mixBytes,
                            position: Double(c.mixPos) / Double(1 << Self.mixFraction), nextLC: c.mixNextLC, nextLen: c.mixNextLen)
        })
        for voice in 4..<min(8, channels.count) {
            var c = channels[voice]
            guard c.mixOn, c.mixBytes >= Self.mixMinimumBytes else { continue }
            // DMA off doesn't silence a voice: the mixer holds its last byte.
            let step: UInt32 = c.mixHeld ? 0 : UInt32(period) * (1 << Self.mixFraction) / UInt32(max(c.mixPer, 1))
            let volume = min(c.mixVol, 63)
            for index in 0..<mixed {
                let address = Int(c.mixLC &+ (c.mixPos >> Self.mixFraction))
                if address < memory.count {
                    sums[voice - 4][index] += (Int(Int8(bitPattern: memory[address])) * volume) >> 6
                }
                c.mixPos &+= step
                if c.mixPos >= c.mixBytes << Self.mixFraction {
                    c.mixPos -= c.mixBytes << Self.mixFraction
                    c.mixLC = c.mixNextLC
                    c.mixBytes = Self.bytes(of: c.mixNextLen)
                }
            }
            channels[voice] = c
        }
        // Everything else reaches the mixer a tick after the replayer writes it.
        for voice in 4..<min(8, channels.count) {
            channels[voice].mixNextLC = channels[voice].lc
            channels[voice].mixNextLen = channels[voice].len
            channels[voice].mixPer = Int(channels[voice].per)
            channels[voice].mixVol = channels[voice].mixVolume
            channels[voice].mixHeld = !channels[voice].dma
            channels[voice].mixStarted = false
        }
        mixBack = sums.map { sum in
            var block = [Int](repeating: 0, count: bytes + silence)
            for index in 0..<bytes { block[index] = sum[index] }
            return block
        }
    }

    /// 7V: the block mixed last, as voice 3 will play it (the voices summed
    /// and clipped).
    var mixNext: [Int8] {
        let count = mixBack.map(\.count).max() ?? 0
        return (0..<count).map { index in
            Int8(clamping: mixBack.reduce(0) { $0 + ($1.indices.contains(index) ? $1[index] : 0) })
        }
    }

    private func mixSample(_ voice: Int, _ position: Double) -> Float {
        if position < 0 { return Float(mixOld[voice].last ?? 0) / 128 }
        let index = Int(position)
        if index < mixFront[voice].count { return Float(mixFront[voice][index]) / 128 }
        let next = index - mixFront[voice].count
        return next < mixBack[voice].count ? Float(mixBack[voice][next]) / 128 : 0
    }

    /// Renders `frames` frames at `sampleRate`, adding each voice's output
    /// (−1...1 at full volume) into `stems[voice]` starting at `offset`.
    /// Stems 0-3 are the hardware voices; in 7V, stem 3 stays silent and
    /// stems 4-7 hold the mixed voices, unclipped.
    func render(into stems: inout [[Float]], offset: Int, frames: Int, sampleRate: Double) {
        for frame in 0..<frames {
            for voice in channels.indices {
                if sevenVoices, voice >= 3 {
                    // Not heard directly; voices 4-7 still count their blocks.
                    if voice >= 4, channels[voice].dma {
                        var c = channels[voice]
                        if c.delay > 0 { c.delay -= 1 / sampleRate } else { step(&c, rate(c) / sampleRate, voice: voice) }
                        channels[voice] = c
                    }
                    continue
                }
                guard channels[voice].dma else { continue }
                var c = channels[voice]
                if c.delay > 0 {
                    c.delay -= 1 / sampleRate
                    channels[voice] = c
                    continue
                }
                let volume = Float(min(max(c.vol, 0), 64))
                if volume > 0, voice < stems.count {
                    stems[voice][offset + frame] += sampleAt(c, UInt32(c.pos)) * volume / 64
                }
                step(&c, rate(c) / sampleRate, voice: voice)
                channels[voice] = c
            }
            if sevenVoices {
                for mixed in 0..<4 where 4 + mixed < stems.count {
                    stems[4 + mixed][offset + frame] += mixSample(mixed, mixPlay)
                }
                mixPlay += Self.clock / Double(mixPeriod) / sampleRate
            }
        }
    }
}
