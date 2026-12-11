extension SIDSoundFitter {
    /// The share of the calls near a tuning that have to lie on one offset
    /// for it to be taken exactly.
    static let leastRestingShare = 0.25
    /// The share of the held calls the exact offset may leave out of tune
    /// that the rough one kept in. A vibrato around the tuning gives the
    /// stretch below it a few calls more, because the frequency table
    /// rounds its lower half down.
    static let restingLoss = 0.05

    /// How far the group's tones lie off their notes, in pitch units and in
    /// steps of what the frequency table can give.
    ///
    /// Found in two steps. The stretch of offsets that holds the most held
    /// calls within what counts as in tune says roughly where the tuning
    /// is; that is what the comparison with the recording rewards, and it
    /// holds where a tune bends its notes in ways no instrument repeats.
    /// Inside that stretch the offset most calls have is where the tones
    /// rest, which is the tuning itself: a vibrato swings around it and
    /// spreads thinly over what it passes.
    static func fineTune(of group: SIDSoundGroup, in context: Context) -> Int {
        var offsets: [Int] = []
        for member in group.members.map({ context.sounds[$0] }) {
            let frames = member.performance.frames
            for call in 0..<min(max(1, member.performance.heldFrames), frames.count) {
                guard let pitch = member.pitches[call], !frames[call].voice.waveform.contains(.noise) else { continue }
                offsets.append(pitch - SIDFrequencyTable.pitch(midiNote: SIDPitchMeasure.midiNote(ofPitch: pitch)))
            }
        }
        let resolution = SIDFrequencyTable.unitsPerSemitone / 16
        let candidates = stride(
            from: SIDInstrument.fineTuneRange.lowerBound, through: SIDInstrument.fineTuneRange.upperBound, by: resolution
        )
        func near(_ fineTune: Int) -> [Int] {
            offsets.filter { abs($0 - fineTune) <= SIDFitScore.pitchTolerance }
        }
        guard let rough = candidates.max(by: { (near($0).count, -abs($0)) < (near($1).count, -abs($1)) }) else {
            return 0
        }
        let nearby = near(rough)
        var counts: [Int: Int] = [:]
        for offset in nearby {
            counts[Int((Double(offset) / Double(resolution)).rounded()) * resolution, default: 0] += 1
        }
        guard let resting = counts.max(by: { ($0.value, -abs($0.key)) < ($1.value, -abs($1.key)) }),
              Double(resting.value) >= leastRestingShare * Double(nearby.count) else { return rough }
        // Sounds of two tunings in one group rest in two places; the place
        // between them keeps both in tune and either alone loses one.
        let lost = nearby.count - near(resting.key).count
        guard Double(lost) <= restingLoss * Double(offsets.count) else { return rough }
        return resting.key.clamped(to: SIDInstrument.fineTuneRange)
    }
}
