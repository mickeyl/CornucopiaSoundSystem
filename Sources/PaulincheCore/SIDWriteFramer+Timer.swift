extension SIDWriteFramer {
    /// Some players update the SID at a steady timer rate near 60 Hz.
    /// Sample their state on the PAL clock for fitting. Keep the unmodified
    /// writes on the same timeline for the original side of the audition.
    static func timerCapture(writes: [SIDTimedWrite], profile: SIDTargetProfile)
        -> (melodic: SIDRegisterCapture, original: SIDRegisterCapture)? {
        guard let first = writes.first, let last = writes.last else { return nil }
        var starts = [0]
        for index in writes.indices.dropFirst() {
            let gap = writes[index].cycle - writes[index - 1].cycle
            if gap > longestPauseInsideACall { starts.append(index) }
        }
        // Ignore the emulator's initial volume write and player setup
        // when measuring the clock. Require sustained single-speed calls.
        guard starts.count >= 34 else { return nil }
        let clock = starts.dropFirst(2)
        let gaps = zip(clock, clock.dropFirst()).map { writes[$1].cycle - writes[$0].cycle }
        // A player may skip writes for many ticks. Test the elapsed
        // time against whole timer ticks, allowing for IRQ jitter.
        let interval = (profile.clockHz + 30) / 60
        var late = 0
        for gap in gaps {
            let ticks = (gap + interval / 2) / interval
            let error = abs(gap - ticks * interval)
            guard ticks > 0, error <= 2_500 else { return nil }
            if error > 900 { late += 1 }
        }
        guard late * 20 <= gaps.count else { return nil }

        let period = profile.cyclesPerPlayerCall
        let origin = first.cycle - period / 2
        var aligned = writes
        starts.append(writes.endIndex)
        for (start, end) in zip(starts, starts.dropFirst()) {
            let duration = writes[end - 1].cycle - writes[start].cycle
            guard duration < period / 2 else { return nil }
            // Never split a frequency pair or gate restart across a
            // boundary. Shift just the crossing burst, never the next one.
            let phase = (writes[start].cycle - origin) % period
            let advance = phase + duration - period + 1
            if advance > 0 {
                guard start > 0, writes[start].cycle - advance > writes[start - 1].cycle else { return nil }
                for index in start..<end { aligned[index].cycle -= advance }
            }
        }
        return (framed(writes: aligned, origin: origin, profile: profile, through: last.cycle),
                framed(writes: writes, origin: origin, profile: profile))
    }
}
