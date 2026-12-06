import Foundation

/// Paula as the Hippel player drives it: the region playing, the region
/// queued to follow it (the latched pointer and length) and the loop.
/// Samples play without interpolation, like the hardware.
struct HippelPaulaVoice {
    struct Region: Hashable {
        var sample: Int
        var start: Int
        var length: Int
    }

    private var current: Region?
    private var loop: Region?
    private var pending: Region?
    private var pendingLoop: Region?
    private var position = 0.0

    /// The sample playing and the byte Paula has reached in it.
    var playing: (sample: Int, position: Int)? {
        current.map { ($0.sample, Int(position)) }
    }

    /// The loop Paula repeats once it has wrapped into it, with nothing
    /// queued to follow.
    var repeating: Region? {
        guard let current, current == loop, current.length > 2, pending == nil else { return nil }
        return current
    }

    /// The loop Paula ends up repeating when nothing more is queued: the
    /// queued region's loop, or the running one.
    var finalLoop: Region? {
        if let pending { return pendingLoop ?? (pending.length > 2 ? pending : nil) }
        return loop.flatMap { $0.length > 2 ? $0 : nil }
    }

    /// Applies one tick's Paula calls. A region queued on a muted or idle
    /// channel starts in the same tick: Hippel's replays switch a channel's
    /// DMA off (with its period at 4, so that it falls idle at once) and on
    /// again before the frame ends, and Paula starts with the latest
    /// pointer and length.
    mutating func apply(_ events: [HippelProgramTrace.PaulaEvent]) {
        var lastQueued = false
        for event in events {
            switch event {
                case .mute:
                    current = nil
                    pending = nil
                    pendingLoop = nil
                case let .play(sample, start, length):
                    current = Region(sample: sample, start: start, length: length)
                    position = Double(start)
                    loop = nil
                    pending = nil
                    lastQueued = false
                case let .queue(sample, start, length):
                    let region = Region(sample: sample, start: start, length: length)
                    pendingLoop = nil
                    if current != nil {
                        pending = region
                    } else {
                        current = region
                        position = Double(start)
                        loop = nil
                    }
                    lastQueued = true
                case let .loop(start, length):
                    if lastQueued, let target = pending {
                        pendingLoop = Region(sample: target.sample, start: start, length: length)
                    } else {
                        loop = Region(sample: current?.sample ?? 0, start: start, length: length)
                    }
            }
        }
    }

    /// Appends one tick's worth of output at `rate`.
    mutating func render(frameCount: Int, period: Int, volume: Int, rate: Double, samples: [HippelModule.Sample], into output: inout [Float]) {
        let step = HippelModule.paulaClock / Double(max(1, period)) / rate
        let gain = Float(min(64, max(0, volume))) / 64
        for _ in 0..<frameCount {
            var value: Float = 0
            if let region = current, samples.indices.contains(region.sample) {
                let data = samples[region.sample].data
                let index = Int(position)
                if data.indices.contains(index) { value = Float(data[index]) / 128 * gain }
                position += step
                let end = Double(region.start + region.length)
                if position >= end {
                    let overshoot = position - end
                    if let next = pending {
                        current = next
                        position = Double(next.start) + overshoot
                        loop = pendingLoop ?? (next.length > 2 ? next : nil)
                        pending = nil
                        pendingLoop = nil
                    } else if let repeatRegion = loop, repeatRegion.length > 2 {
                        current = repeatRegion
                        position = Double(repeatRegion.start) + overshoot.truncatingRemainder(dividingBy: Double(repeatRegion.length))
                    } else {
                        current = nil
                    }
                }
            }
            output.append(value)
        }
    }

    // MARK: - Tick shape

    /// How one tick sounds: sample positions spent in a region that repeats
    /// (a loop window), in a region that plays once, and silent.
    struct TickShare: Equatable {
        var looping = 0.0
        var oneShot = 0.0
        var silent = 0.0

        var total: Double { looping + oneShot + silent }
    }

    /// The region Paula repeats from the next loop wrap on: the queued
    /// region's loop or the running loop.
    var upcomingWindow: Region? {
        if let pending { return pendingLoop ?? (pending.length > 2 ? pending : nil) }
        guard let current else { return nil }
        if current == loop { return current }
        return loop.flatMap { $0.length > 2 ? $0 : nil }
    }

    /// Steps the voice through one tick at `period` without output, the
    /// way `render` moves it, and says how the tick sounded.
    mutating func advance(period: Int, tickRate: Double = 50) -> TickShare {
        var left = HippelModule.paulaClock / Double(max(1, period)) / tickRate
        var share = TickShare()
        var wraps = 0
        while left > 0 {
            guard let region = current, wraps < 4_096 else {
                share.silent += left
                break
            }
            let remaining = max(0, Double(region.start + region.length) - position)
            let played = min(left, remaining)
            if region == loop { share.looping += played } else { share.oneShot += played }
            left -= played
            guard left > 0 else {
                position += played
                break
            }
            wraps += 1
            if let next = pending {
                current = next
                position = Double(next.start)
                loop = pendingLoop ?? (next.length > 2 ? next : nil)
                pending = nil
                pendingLoop = nil
            } else if let repeatRegion = loop, repeatRegion.length > 2 {
                current = repeatRegion
                position = Double(repeatRegion.start)
                // Whole cycles of the loop at once.
                let cycles = (left / Double(repeatRegion.length)).rounded(.down)
                share.looping += cycles * Double(repeatRegion.length)
                left -= cycles * Double(repeatRegion.length)
            } else {
                current = nil
            }
        }
        return share
    }
}

/// One channel of a sub-song driven like the player: the track events, the
/// position transposes and fades, the program tracer and portamento, tick by
/// tick. The reference renderer plays it; the song builder asks it where a
/// running sample stands when a note carries it on.
struct HippelChannelReplay {
    let module: HippelModule
    private let events: [Int: HippelNoteEvent]
    private let transposes: [Int: Int]
    private let fades: [Int: Int]
    private var tracer: HippelVoiceTracer
    private(set) var paula = HippelPaulaVoice()
    private(set) var started = false
    private var note = 0
    private var transpose: Int
    private var portamento: Int?
    private var portaDelta: UInt32 = 0

    init(module: HippelModule, timeline: HippelTimeline, rowTicks: [Int], channel: Int, startPosition: Int) {
        self.module = module
        var events: [Int: HippelNoteEvent] = [:]
        for event in timeline.events where event.channel == channel { events[rowTicks[event.row]] = event }
        self.events = events
        var transposes: [Int: Int] = [:]
        for change in timeline.transposeChanges where change.channel == channel { transposes[rowTicks[change.row]] = change.value }
        self.transposes = transposes
        var fades: [Int: Int] = [:]
        for change in timeline.fadeChanges where change.channel == channel { fades[rowTicks[change.row]] = change.value }
        self.fades = fades
        tracer = HippelVoiceTracer(module: module)
        transpose = module.positions.indices.contains(startPosition) ? Int(module.positions[startPosition][channel].noteTranspose) : 0
    }

    /// The note event the player reads at `tick`, if any.
    func event(atTick tick: Int) -> HippelNoteEvent? { events[tick] }

    /// Runs the track reader's part of `tick`; then `step` runs the
    /// program's.
    mutating func enter(tick: Int) {
        if let value = transposes[tick] {
            transpose = value
            tracer.changeNote(note + transpose)
        }
        if let value = fades[tick] { tracer.setFade(value) }
        if let event = events[tick] {
            note = event.note
            transpose = event.trackTranspose
            portamento = event.portamento
            portaDelta = 0
            if event.isLegato {
                tracer.changeNote(note + transpose)
            } else {
                tracer.start(event.program, note: note + transpose)
                started = true
            }
        }
    }

    /// The program's tick and the period Paula plays it at (nil before the
    /// first note). The tick's Paula calls are not applied yet.
    mutating func step() -> (tick: HippelProgramTrace.Tick, period: Int)? {
        guard started else { return nil }
        let state = tracer.step()
        var period = state.period
        if let speed = portamento {
            period = HippelReferenceRenderer.slide(period, speed: speed, delta: &portaDelta,
                                                   version: module.variant.portamentoVersion)
        }
        return (state, period)
    }

    mutating func render(_ state: HippelProgramTrace.Tick, period: Int, frameCount: Int, rate: Double, into output: inout [Float]) {
        paula.apply(state.paula)
        paula.render(frameCount: frameCount, period: period, volume: state.volume, rate: rate,
                     samples: module.samples, into: &output)
    }

    mutating func advance(_ state: HippelProgramTrace.Tick, period: Int, tickRate: Double) {
        paula.apply(state.paula)
        _ = paula.advance(period: period, tickRate: tickRate)
    }
}

/// Replays a Hippel sub-song straight from the module, with the ported player
/// driving one Paula voice per channel. It is there to check conversions by
/// ear and by measurement: the converted project is what the app plays.
public enum HippelReferenceRenderer {
    /// One mono buffer per channel, full scale ±1.
    public static func renderChannels(_ data: Data, subSong: Int = 0, sampleRate: Double = 44_100,
                                      maximumSeconds: Double = 180) throws -> [[Float]]
    {
        let module = try HippelModule(data: data)
        let timeline = try HippelTrackReader.read(module, subSong: subSong)
        let rowTicks = HippelSongBuilder.rowTicks(timeline)
        let tickCount = min(rowTicks[timeline.rowCount], Int(maximumSeconds * timeline.tickRate))
        // Ticks at which the seven-voice player's rate changes.
        var rateChanges: [Int: Double] = [:]
        for (row, rate) in timeline.tickRateChanges { rateChanges[rowTicks[row]] = rate }
        let start = module.subSongs[subSong].startPosition

        return (0..<timeline.voiceCount).map { channel in
            var replay = HippelChannelReplay(module: module, timeline: timeline, rowTicks: rowTicks, channel: channel,
                                             startPosition: start)
            var output: [Float] = []
            output.reserveCapacity(Int(Double(tickCount) * sampleRate / timeline.tickRate) + 1)
            var tickRate = timeline.tickRate
            var carry = 0.0
            for tick in 0..<tickCount {
                if let rate = rateChanges[tick] { tickRate = rate }
                replay.enter(tick: tick)
                carry += sampleRate / tickRate
                let frames = Int(carry)
                carry -= Double(frames)
                guard let (state, period) = replay.step() else {
                    output.append(contentsOf: repeatElement(0, count: frames))
                    continue
                }
                replay.render(state, period: period, frameCount: frames, rate: sampleRate, into: &output)
            }
            return output
        }
    }

    /// Notes that start no sample of their own while the channel's sample
    /// keeps playing (E7' on the sample already running): per channel, the
    /// note rows with the sample and the byte Paula has reached.
    static func continuations(module: HippelModule, timeline: HippelTimeline, rowTicks: [Int],
                              startPosition: Int) -> [[Int: (sample: Int, position: Int)]]
    {
        var tickRates: [Int: Double] = [:]
        for (row, rate) in timeline.tickRateChanges { tickRates[rowTicks[row]] = rate }
        var rowOfTick: [Int: Int] = [:]
        for event in timeline.events where !event.isLegato { rowOfTick[rowTicks[event.row]] = event.row }
        return (0..<timeline.voiceCount).map { channel in
            var replay = HippelChannelReplay(module: module, timeline: timeline, rowTicks: rowTicks, channel: channel,
                                             startPosition: startPosition)
            var found: [Int: (sample: Int, position: Int)] = [:]
            var tickRate = timeline.tickRate
            for tick in 0..<rowTicks[timeline.rowCount] {
                if let rate = tickRates[tick] { tickRate = rate }
                replay.enter(tick: tick)
                guard let (state, period) = replay.step() else { continue }
                if let event = replay.event(atTick: tick), !event.isLegato, let row = rowOfTick[tick],
                   !state.paula.contains(where: \.startsSound), let playing = replay.paula.playing
                {
                    found[row] = (playing.sample, playing.position)
                }
                replay.advance(state, period: period, tickRate: tickRate)
            }
            return found
        }
    }

    /// Amiga panning (channels 1 and 4 left, 2 and 3 right) with
    /// `separation` between 0 (mono) and 1 (hard).
    public static func stereoMix(_ channels: [[Float]], separation: Double = 0.7) -> (left: [Float], right: [Float]) {
        let count = channels.map(\.count).max() ?? 0
        let own = Float((1 + min(1, max(0, separation))) / 4)
        let other = Float((1 - min(1, max(0, separation))) / 4)
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        for (channel, samples) in channels.enumerated() {
            let isLeft = channel % 4 == 0 || channel % 4 == 3
            for (index, value) in samples.enumerated() {
                left[index] += value * (isLeft ? own : other)
                right[index] += value * (isLeft ? other : own)
            }
        }
        return (left, right)
    }

    /// NostalgicPlayer's `DoPortamentoVersion1` and `DoPortamentoVersion2`.
    static func slide(_ period: Int, speed: Int, delta: inout UInt32, version: Int) -> Int {
        var result = period
        if version == 1 {
            delta &+= UInt32(abs(speed)) << 11
            result += speed >= 0 ? -Int(delta >> 16) : Int(delta >> 16)
        } else {
            delta &+= UInt32(abs(speed))
            let offset = Int(Int32(truncatingIfNeeded: Int64(delta) * Int64(period)) >> 10)
            result += speed >= 0 ? -offset : offset
        }
        return result & 0xffff
    }
}
