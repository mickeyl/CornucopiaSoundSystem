extension SIDSoundFitter {
    /// A fixed addition to the SID frequency word on each tick moves
    /// chord tones through semitone boundaries at different times. Look
    /// for the same nonzero offset from one cycle to the next before
    /// rounding. A plain ramp also has this property, so require a chord
    /// with jumps in both directions after removing the drift.
    static func driftingChord(in performance: CapturedSIDPerformance) -> SIDSeriesShape.Tail? {
        let frames = performance.frames
        let limit = SIDStepSequence.stepCountRange.upperBound
        guard frames.count > limit else { return nil }
        for period in 3...min(limit / 2, frames.count / 3) {
            let last = frames.count - 1
            let change = Int(frames[last].voice.frequency) - Int(frames[last - period].voice.frequency)
            guard change != 0, change.isMultiple(of: period) else { continue }
            var start = last - period
            while start >= 0 {
                let a = frames[start].voice
                let b = frames[start + period].voice
                guard a.isPitched, b.isPitched, !a.waveform.contains(.noise), a.control == b.control,
                      Int(b.frequency) - Int(a.frequency) == change else { break }
                start -= 1
            }
            start += 1
            guard start + period <= limit, frames.count - start >= 3 * period else { continue }
            let tones = (0..<period).map {
                Int(frames[start + $0].voice.frequency) - $0 * (change / period)
            }
            guard Set(tones).count >= 3, let low = tones.min(), let high = tones.max(),
                  low > 0, high - low > low / 5 else { continue }
            return .init(start: start, period: period)
        }
        return nil
    }
}
