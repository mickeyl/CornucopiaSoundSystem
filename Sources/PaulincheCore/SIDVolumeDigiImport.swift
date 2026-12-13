import Foundation

/// Extracts bursts of volume-register audio without weakening the frame
/// validation of the three melodic voices. Other digi techniques remain
/// unsupported. This is offline conversion to the existing sample voice.
public struct SIDVolumeDigiImport: Sendable {
    public struct Sound: Sendable {
        public var instrument: SampleInstrument
        public var occurrences: Int
        public var example: [SIDTimedWrite]
        public var durationCycles: Int
    }

    public struct Trigger: Sendable {
        public var cycle: Int
        public var sound: Int
    }

    public var sounds: [Sound]
    public var triggers: [Trigger]

    public struct Recording: Sendable {
        public var melodic: SIDRegisterCapture
        public var original: SIDRegisterCapture
        public var digi: SIDVolumeDigiImport?
    }

    public static func record(writes: [SIDTimedWrite], profile: SIDTargetProfile = .c64PAL) throws -> Recording {
        var recording = try sourceRecording(writes: writes, profile: profile)
        if profile == .ntscRecording { recording.melodic = recording.melodic.projectedToPAL() }
        return recording
    }

    private static func sourceRecording(writes: [SIDTimedWrite], profile: SIDTargetProfile) throws -> Recording {
        guard writes.allSatisfy({ $0.register < 0x20 }) else { throw SIDWriteFramer.Refusal.secondChip }
        let volumes = writes.filter { $0.register == SIDRegister.filterModeVolume }
        var bursts: [[SIDTimedWrite]] = []
        var run: [SIDTimedWrite] = []
        func close() {
            // A regular master-volume write just before a burst is not
            // part of its attack. Exclude an isolated leading rest value
            // when its gap is well above the burst's typical interval.
            if run.count >= 16 {
                let intervals = zip(run, run.dropFirst()).map { $1.cycle - $0.cycle }.sorted()
                let threshold = min(2_048, intervals[intervals.count / 2] * 2 + 32)
                while run.count >= 16, run[0].value & 15 == 15, run[1].cycle - run[0].cycle > threshold {
                    run.removeFirst()
                }
            }
            if run.count >= 16,
               zip(run, run.dropFirst()).filter({ $1.cycle - $0.cycle <= 2_048 }).count >= 8,
               Set(run.map { $0.value & 15 }).count >= 2 {
                bursts.append(run)
            }
            run = []
        }
        for write in volumes {
            if let last = run.last, write.cycle - last.cycle > 6_000 || write.value >> 4 != last.value >> 4 { close() }
            run.append(write)
        }
        close()
        guard !bursts.isEmpty else {
            do {
                let capture = try SIDWriteFramer.capture(writes: writes, profile: profile)
                return Recording(melodic: capture, original: capture, digi: nil)
            } catch let refusal as SIDWriteFramer.Refusal {
                guard case .notOneCallPerFrame = refusal,
                      let converted = SIDWriteFramer.timerCapture(writes: writes, profile: profile)
                else { throw refusal }
                return Recording(melodic: converted.melodic, original: converted.original, digi: nil)
            }
        }
        bursts = episodes(bursts, profile: profile)
        let removed = Set(bursts.flatMap { $0.map(\.cycle) })
        var melodicWrites = writes.filter { $0.register != SIDRegister.filterModeVolume || !removed.contains($0.cycle) }
        // Keep mode changes at each burst, but replace its volume waveform
        // by the resting master level. The raw recording stays untouched.
        let rest = volumes.filter { !removed.contains($0.cycle) }.map { Int($0.value & 15) }.mostFrequent ?? 15
        for burst in bursts {
            melodicWrites.append(.init(cycle: burst[0].cycle, register: SIDRegister.filterModeVolume,
                                        value: burst[0].value & 0xf0 | UInt8(rest)))
        }
        melodicWrites.sort { $0.cycle < $1.cycle }
        // Validate timing without volume writes: the separated stream must
        // not disguise multispeed or non-frame-locked oscillator updates.
        let clockWrites = melodicWrites.filter { $0.register != SIDRegister.filterModeVolume }
        _ = try SIDWriteFramer.capture(writes: clockWrites, profile: profile)
        var origin = try SIDWriteFramer.frameGrid(writes: clockWrites, profile: profile).origin
        while origin > (writes.first?.cycle ?? origin) { origin -= profile.cyclesPerPlayerCall }
        let end = writes.last?.cycle ?? origin
        let melodic = SIDWriteFramer.framed(writes: melodicWrites, origin: origin, profile: profile, through: end)
        let original = SIDWriteFramer.framed(writes: writes, origin: origin, profile: profile, through: end)
        var sounds: [Sound] = []
        var triggers: [Trigger] = []
        // Digi storage and trigger positions are always in PAL cycles.
        func palCycles(_ cycles: Int) -> Int {
            (cycles * SIDTargetProfile.c64PAL.clockHz + profile.clockHz / 2) / profile.clockHz
        }
        for source in bursts {
            let burst = source.map { SIDTimedWrite(cycle: palCycles($0.cycle - origin), register: $0.register, value: $0.value) }
            let start = burst[0].cycle
            let intervals = zip(burst, burst.dropFirst()).map { $1.cycle - $0.cycle }
            let lastPeriod = intervals.last ?? SIDSampleVoice.rootPeriodCycles
            let duration = burst.last!.cycle - start + lastPeriod
            let count = max(2, (duration + SIDSampleVoice.rootPeriodCycles - 1) / SIDSampleVoice.rootPeriodCycles)
            // Integrate the zero-order-held source over each destination
            // interval, rather than aliasing a fast counter by point sampling.
            var index = 0
            let frames: [Float] = (0..<count).map { frame in
                let begin = start + frame * SIDSampleVoice.rootPeriodCycles
                let limit = min(start + duration, begin + SIDSampleVoice.rootPeriodCycles)
                var cursor = begin
                var sum = 0
                while cursor < limit {
                    while index + 1 < burst.count, burst[index + 1].cycle <= cursor { index += 1 }
                    let next = min(limit, index + 1 < burst.count ? burst[index + 1].cycle : limit)
                    sum += (next - cursor) * Int(burst[index].value & 15)
                    cursor = next
                }
                return Float(Double(sum) / Double(max(1, limit - begin)) / 7.5 - 1)
            }
            // Repeated DMA/CPU jitter is not a new sample. Compare the
            // complete resampled waveform, within two percent in duration.
            let existing = sounds.firstIndex { Self.sameSample($0.instrument.frames, frames) }
            let sound: Int
            if let existing {
                sound = existing
                sounds[sound].occurrences += 1
            } else {
                sound = sounds.count
                sounds.append(Sound(instrument: SampleInstrument(
                    name: "Digi \(sound + 1)", metadata: .init(frameCount: frames.count,
                    sampleRate: SIDSampleVoice.storageRate(clockHz: SIDTargetProfile.c64PAL.clockHz), channelCount: 1), frames: frames, preservesSIDVolume: true),
                    occurrences: 1, example: burst.map { .init(cycle: $0.cycle - start, register: $0.register, value: $0.value) },
                    durationCycles: duration))
            }
            triggers.append(Trigger(cycle: start, sound: sound))
        }
        return Recording(melodic: melodic, original: original, digi: Self(sounds: sounds, triggers: triggers))
    }

    /// Small duration drift and at most two storage samples of phase jitter
    /// are not a new sound. Compare the whole waveform with linear alignment,
    /// and separately retain its attack energy so an onset cannot disappear.
    private static func sameSample(_ a: [Float], _ b: [Float]) -> Bool {
        guard abs(a.count - b.count) <= max(2, b.count / 33) else { return false }
        func energy(_ frames: [Float]) -> Double {
            let attack = frames.prefix(max(4, frames.count / 8))
            return (attack.reduce(0.0) { $0 + Double($1 * $1) } / Double(attack.count)).squareRoot()
        }
        guard abs(energy(a) - energy(b)) <= 0.05 else { return false }
        let aligned = b.indices.map { index -> Double in
            let position = Double(index) * Double(a.count - 1) / Double(b.count - 1)
            let first = Int(position)
            let fraction = position - Double(first)
            return Double(a[first]) * (1 - fraction) + Double(a[min(first + 1, a.count - 1)]) * fraction
        }
        return (-2...2).contains { shift in
            let lower = max(0, shift), upper = min(b.count, b.count + shift)
            guard upper > lower else { return false }
            let error = (lower..<upper).reduce(0.0) { $0 + abs(Double(b[$1]) - aligned[$1 - shift]) }
            return error / Double(upper - lower) <= 0.06
        }
    }

    /// Repeated, regularly spaced bursts can be one longer sound gesture.
    /// Require four similar bursts; isolated hits and pairs stay separate.
    private static func episodes(_ bursts: [[SIDTimedWrite]], profile: SIDTargetProfile) -> [[SIDTimedWrite]] {
        var result: [[SIDTimedWrite]] = []
        var i = 0
        while i < bursts.count {
            var end = i + 1
            if end < bursts.count {
                let first = bursts[i]
                let period = bursts[end][0].cycle - first[0].cycle
                func histogram(_ burst: [SIDTimedWrite]) -> [Double] {
                    (0..<16).map { level in Double(burst.filter { Int($0.value & 15) == level }.count) / Double(burst.count) }
                }
                let shape = histogram(first)
                if period <= profile.cyclesPerPlayerCall * 6,
                   first.last!.cycle - first[0].cycle < period * 3 / 4 {
                    while end < bursts.count {
                        let candidate = bursts[end]
                        let spacing = candidate[0].cycle - bursts[end - 1][0].cycle
                        guard candidate[0].value >> 4 == first[0].value >> 4,
                              candidate.last!.cycle - first[0].cycle <= profile.clockHz * 2,
                              abs(spacing - period) < max(100, period / 30),
                              abs(candidate.count - first.count) <= max(2, first.count / 20),
                              zip(shape, histogram(candidate)).reduce(0.0, { $0 + abs($1.0 - $1.1) }) < 0.2 else { break }
                        end += 1
                    }
                }
            }
            if end - i >= 4 {
                result.append(bursts[i..<end].flatMap { $0 })
                i = end
            } else {
                result.append(bursts[i])
                i += 1
            }
        }
        return result
    }

    public func auditionCaptures(sound index: Int, settings: SIDSongSettings) -> (recorded: SIDRegisterCapture, fitted: SIDRegisterCapture) {
        let sound = sounds[index]
        let profile = SIDTargetProfile.c64PAL
        let lead = SIDSoundAudition.leadCalls * profile.cyclesPerPlayerCall
        let calls = SIDSoundAudition.leadCalls + (sound.durationCycles + profile.cyclesPerPlayerCall - 1) / profile.cyclesPerPlayerCall + 16
        let rest = SIDTimedWrite(cycle: 0, register: SIDRegister.filterModeVolume, value: settings.idleFilter.mode.rawValue | UInt8(settings.masterVolume))
        var original = [rest] + sound.example.map { SIDTimedWrite(cycle: lead + $0.cycle, register: $0.register, value: $0.value) }
        original.append(.init(cycle: lead + sound.durationCycles, register: SIDRegister.filterModeVolume, value: UInt8(settings.masterVolume)))
        let blank = SIDWriteFramer.framed(writes: [rest], origin: 0, profile: profile, through: calls * profile.cyclesPerPlayerCall - 1)
        let example = Self(sounds: [sound], triggers: [.init(cycle: lead, sound: 0)])
        return (SIDWriteFramer.framed(writes: original, origin: 0, profile: profile, through: calls * profile.cyclesPerPlayerCall - 1),
                example.applying(to: blank, settings: settings))
    }

    /// Merge the *packed imported samples*, not the raw source trace, with
    /// the kernel's melodic writes. The sample stream owns D418 while active,
    /// just as SIDChipRuntime does. Trigger cycles retain sub-frame timing.
    public func applying(to capture: SIDRegisterCapture, settings: SIDSongSettings, profile: SIDTargetProfile = .c64PAL) -> SIDRegisterCapture {
        let packed = sounds.map { SIDSamplePacker.pack($0.instrument, clockHz: profile.clockHz, masterVolume: settings.masterVolume) }
        var samples: [SIDTimedWrite] = []
        var ranges: [Range<Int>] = []
        let limit = capture.calls.count * profile.cyclesPerPlayerCall
        for (index, trigger) in triggers.enumerated() {
            guard packed.indices.contains(trigger.sound), trigger.cycle < limit else { continue }
            let data = packed[trigger.sound].data
            let end = min(limit, trigger.cycle + (data.count * 2 + 1) * SIDSampleVoice.rootPeriodCycles,
                          index + 1 < triggers.count ? triggers[index + 1].cycle : limit)
            ranges.append(trigger.cycle..<end)
            for value in 0..<(data.count * 2) {
                let cycle = trigger.cycle + (value + 1) * SIDSampleVoice.rootPeriodCycles
                guard cycle < end else { break }
                let nibble = value & 1 == 0 ? data[value / 2] >> 4 : data[value / 2] & 15
                let frame = capture.frames[min(capture.frames.count - 1, cycle / profile.cyclesPerPlayerCall)]
                samples.append(.init(cycle: cycle, register: SIDRegister.filterModeVolume, value: frame.filter.mode.rawValue | nibble))
            }
            if end < limit, index + 1 >= triggers.count || end < triggers[index + 1].cycle {
                let frame = capture.frames[end / profile.cyclesPerPlayerCall]
                samples.append(.init(cycle: end, register: SIDRegister.filterModeVolume,
                                     value: frame.filter.mode.rawValue | UInt8(settings.masterVolume)))
            }
        }
        var range = 0
        var writes: [SIDTimedWrite] = []
        for (call, events) in capture.calls.enumerated() {
            var cycle = call * profile.cyclesPerPlayerCall
            for event in events {
                cycle += Int(event.delayCyclesBefore)
                while range < ranges.count, ranges[range].upperBound <= cycle { range += 1 }
                if event.register == SIDRegister.filterModeVolume, range < ranges.count, ranges[range].contains(cycle) { continue }
                writes.append(.init(cycle: cycle, register: event.register, value: event.value))
            }
        }
        writes += samples
        writes.sort { $0.cycle < $1.cycle }
        return SIDWriteFramer.framed(writes: writes, origin: 0, profile: profile, through: max(0, limit - 1))
    }
}
