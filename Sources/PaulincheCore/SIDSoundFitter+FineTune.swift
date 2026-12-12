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
    static func fineTune(of group: SIDSoundGroup, in context: Context, instrument: SIDInstrument,
                         noteShift: Int, hasProgrammedGate: Bool) -> Int {
        let held = estimatedFineTune(of: group, in: context, observesRelease: false)
        guard hasProgrammedGate else { return held }
        let complete = estimatedFineTune(of: group, in: context, observesRelease: true)
        guard complete != held else { return held }
        var tone = instrument
        tone.fineTune = complete
        let completeMatches = pitchMatches(nil, instrument: tone, noteShift: noteShift, group: group,
                                          context: context, observesRelease: true, includesNoise: true)
        tone.fineTune = held
        let heldMatches = pitchMatches(nil, instrument: tone, noteShift: noteShift, group: group,
                                      context: context, observesRelease: true, includesNoise: true)
        // A clipped sequence cannot reproduce every late pitch. Tuning
        // toward those missing steps must not detune the playable prefix.
        return completeMatches > heldMatches ? complete : held
    }

    private static func estimatedFineTune(of group: SIDSoundGroup, in context: Context, observesRelease: Bool) -> Int {
        if let region = group.members.map({ context.sounds[$0] }).max(by: {
            ($0.vibratoRegion?.calls.count ?? 0) < ($1.vibratoRegion?.calls.count ?? 0)
        })?.vibratoRegion {
            let note = SIDPitchMeasure.midiNote(ofPitch: region.centre)
            return (Int((Double(region.centre - note * 256) / 16).rounded()) * 16).clamped(to: SIDInstrument.fineTuneRange)
        }
        var offsets: [Int] = []
        for member in group.members.map({ context.sounds[$0] }) {
            let frames = member.performance.frames
            // A drum's tonal body often starts after its programmed gate
            // closes. Fit the same observation window the score compares.
            let observed = observesRelease ? frames.count : min(max(1, member.performance.heldFrames), frames.count)
            for call in 0..<observed {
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
        guard let resting = counts.max(by: { ($0.value, -abs($0.key), $0.key) < ($1.value, -abs($1.key), $1.key) }),
              Double(resting.value) >= leastRestingShare * Double(nearby.count) else { return rough }
        // Sounds of two tunings in one group rest in two places; the place
        // between them keeps both in tune and either alone loses one.
        let lost = nearby.count - near(resting.key).count
        guard Double(lost) <= restingLoss * Double(offsets.count) else { return rough }
        return resting.key.clamped(to: SIDInstrument.fineTuneRange)
    }
}
