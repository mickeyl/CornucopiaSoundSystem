extension SIDSoundFitter {
    /// Calls of a held note a vibrato has to show in.
    static let leastVibratoFrames = 16
    /// Pitch units a tone has to move to count as vibrato and not as the
    /// rounding of a frequency table.
    static let leastVibratoPeak = 6
    /// The fitted vibrato has to explain at least this share of the
    /// movement.
    static let leastExplainedShare = 0.5

    /// The triangle vibrato closest to how the pitch moves around the last
    /// step's note while the sound is held, nil when it stays or moves in
    /// another way. A tune's vibrato adds to the frequency and this one to
    /// the pitch, so the two never agree to the unit.
    static func vibrato(of group: SIDSoundGroup, in context: Context, instrument: SIDInstrument, noteShift: Int) -> SIDVibrato? {
        // A longer observation can reveal late vibrato, but also a change
        // of phrasing. Compare both fits over every occurrence through the
        // kernel instead of replacing a good early fit blindly.
        let early = fittedVibrato(of: group, in: context, fineTune: instrument.fineTune, limit: 200)
        let complete = fittedVibrato(of: group, in: context, fineTune: instrument.fineTune, limit: Int.max)
        guard early != nil || complete != nil else { return nil }
        var best = early
        var matches = pitchMatches(early, instrument: instrument, noteShift: noteShift, group: group, context: context)
        for candidate in [complete, nil] where candidate != best {
            let count = pitchMatches(candidate, instrument: instrument, noteShift: noteShift, group: group, context: context)
            if count > matches { best = candidate; matches = count }
        }
        return best
    }

    static func pitchMatches(_ vibrato: SIDVibrato?, instrument: SIDInstrument, noteShift: Int,
                             group: SIDSoundGroup, context: Context, observesRelease: Bool = false,
                             includesNoise: Bool = false) -> Int {
        var tone = instrument
        tone.vibrato = vibrato
        var matches = 0
        let members = group.members.map { context.sounds[$0] }
        var lengths: [Int: Int] = [:]
        for sound in members {
            let calls = observesRelease ? sound.pitches.count : min(sound.performance.heldFrames, sound.pitches.count)
            lengths[sound.note + noteShift] = max(lengths[sound.note + noteShift] ?? 0, calls)
        }
        var captures: [Int: SIDRegisterCapture] = [:]
        for (note, calls) in lengths {
            captures[note] = SIDReperformance.capture(notes: [.init(frame: 0, voice: 0, instrument: 0, midiNote: note)],
                instruments: [tone], settings: .init(hardRestart: .off), frames: calls)
        }
        for member in group.members {
            let sound = context.sounds[member]
            let held = observesRelease ? sound.pitches.count : min(sound.performance.heldFrames, sound.pitches.count)
            guard let played = captures[sound.note + noteShift] else { continue }
            for call in 0..<held {
                let noise = sound.performance.frames[call].voice.waveform.contains(.noise)
                guard let wanted = sound.pitches[call], includesNoise || !noise,
                      let actual = SIDPitchMeasure.pitch(frequency: played.frames[call].voice(0).frequency) else { continue }
                let tolerance = noise ? SIDFitScore.noisePitchTolerance : SIDFitScore.pitchTolerance
                if abs(wanted - actual) <= tolerance { matches += 1 }
            }
        }
        return matches
    }

    private static func fittedVibrato(of group: SIDSoundGroup, in context: Context, fineTune: Int, limit: Int) -> SIDVibrato? {
        let members = group.members.map { context.sounds[$0] }
        guard let sound = members.max(by: { $0.performance.heldFrames < $1.performance.heldFrames }) else { return nil }
        let held = min(sound.performance.heldFrames, sound.pitches.count, limit)
        let codes = group.codes(of: sound).prefix(held)
        // The vibrato shows once the sequence has reached the step it
        // stays on. A sequence that keeps changing its pitch never does.
        let region = sound.vibratoRegion
        let settled = region.map { min($0.calls.lowerBound, held) } ?? (codes.indices.dropFirst().last { codes[$0].pitch != codes[$0 - 1].pitch } ?? 0)
        let end = min(held, region?.calls.upperBound ?? held)
        guard end - settled >= leastVibratoFrames,
              case let .relative(semitones) = codes[settled].pitch else { return nil }
        let centre = SIDFrequencyTable.pitch(midiNote: sound.note + semitones) + fineTune
        var movement: [Int] = []
        for call in settled..<end {
            guard let pitch = sound.pitches[call] else { return nil }
            movement.append(pitch - centre)
        }
        let peak = movement.map(abs).max() ?? 0
        let still = movement.reduce(0) { $0 + abs($1) }
        let crossings = movement.indices.dropFirst().filter { (movement[$0 - 1] > 0) != (movement[$0] > 0) }
        guard peak >= leastVibratoPeak, crossings.count >= 3 else { return nil }
        // Every other passage through the centre is one whole period. One
        // leg alone misleads: the frequency table rounds downwards, which
        // makes the lower half of the triangle look longer.
        let periods = zip(crossings, crossings.dropFirst(2)).map { $1 - $0 }.sorted()
        let leg = region?.halfPeriod ?? (periods[periods.count / 2] / 4 * 2)

        let firstMove = settled + (movement.firstIndex { abs($0) >= leastVibratoPeak / 2 } ?? 0)
        var best: (vibrato: SIDVibrato, error: Int)?
        for halfPeriod in stride(from: max(2, leg - 2), through: min(SIDVibrato.halfPeriodRange.upperBound, leg + 2), by: 2) {
            // The frequency table rounds a peak by up to a sixteenth of a
            // semitone, so the step is searched around what the peak says.
            let resolution = SIDFrequencyTable.unitsPerSemitone / 16
            let smallest = max(1, 2 * (peak - resolution) / halfPeriod - 1)
            let largest = min(SIDVibrato.stepRange.upperBound, 2 * (peak + resolution) / halfPeriod + 1)
            for step in smallest...max(smallest, largest) {
                for delay in 0...min(SIDVibrato.delayRange.upperBound, firstMove + halfPeriod) {
                    let vibrato = SIDVibrato(delayCalls: delay, halfPeriodCalls: halfPeriod, step: step)
                    let offsets = offsets(of: vibrato, calls: held)
                    var error = 0
                    for call in settled..<end {
                        error += abs(heard(offsets[call], around: centre) - movement[call - settled])
                        if let best, error >= best.error { break }
                    }
                    if best == nil || error < best!.error { best = (vibrato, error) }
                }
            }
        }
        guard let best, Double(best.error) <= (1 - leastExplainedShare) * Double(still) else { return nil }
        return best.vibrato
    }

    /// What an offset comes to once the frequency table has rounded the
    /// pitch down to its sixteenth of a semitone.
    private static func heard(_ offset: Int, around centre: Int) -> Int {
        let resolution = SIDFrequencyTable.unitsPerSemitone / 16
        return (centre + offset) / resolution * resolution - centre
    }

    /// The pitch offset of a vibrato on each call of a note, the first
    /// being the trigger, as the player kernel computes it.
    static func offsets(of vibrato: SIDVibrato, calls: Int) -> [Int] {
        var offsets = [0]
        var delay = vibrato.delayCalls
        var legCalls = vibrato.halfPeriodCalls / 2
        var offset = 0
        var rising = true
        while offsets.count < calls {
            if delay > 0 {
                delay -= 1
            } else {
                offset += rising ? vibrato.step : -vibrato.step
                legCalls -= 1
                if legCalls == 0 {
                    rising.toggle()
                    legCalls = vibrato.halfPeriodCalls
                }
            }
            offsets.append(offset)
        }
        return offsets
    }
}
