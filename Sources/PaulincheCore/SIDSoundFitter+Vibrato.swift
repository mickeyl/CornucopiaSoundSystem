extension SIDSoundFitter {
    /// Calls of a held note a vibrato has to show in.
    static let leastVibratoFrames = 16
    /// Pitch units a tone has to move to count as vibrato and not as the
    /// rounding of a frequency table.
    static let leastVibratoPeak = 6
    /// The fitted vibrato has to explain at least this share of the
    /// movement.
    static let leastExplainedShare = 0.5
    static let longestVibratoFit = 200

    /// The triangle vibrato closest to how the pitch moves around the last
    /// step's note while the sound is held, nil when it stays or moves in
    /// another way. A tune's vibrato adds to the frequency and this one to
    /// the pitch, so the two never agree to the unit.
    static func vibrato(of group: SIDSoundGroup, in context: Context, fineTune: Int) -> SIDVibrato? {
        let members = group.members.map { context.sounds[$0] }
        guard let sound = members.max(by: { $0.performance.heldFrames < $1.performance.heldFrames }) else { return nil }
        let held = min(sound.performance.heldFrames, longestVibratoFit)
        let codes = group.codes(of: sound).prefix(held)
        // The vibrato shows once the sequence has reached the step it
        // stays on. A sequence that keeps changing its pitch never does.
        let settled = codes.indices.dropFirst().last { codes[$0].pitch != codes[$0 - 1].pitch } ?? 0
        guard held - settled >= leastVibratoFrames,
              case let .relative(semitones) = codes[settled].pitch else { return nil }
        let centre = SIDFrequencyTable.pitch(midiNote: sound.note + semitones) + fineTune
        var movement: [Int] = []
        for call in settled..<held {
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
        let leg = periods[periods.count / 2] / 4 * 2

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
                    for call in settled..<held {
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
