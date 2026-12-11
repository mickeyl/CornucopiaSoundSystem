/// Removes only simple performance slides for which the capture also has
/// a held, steady note of the same timbre. Repeated instrument pitch idioms
/// without that counterexample stay in the instrument, as do multiplexed
/// voices, noise, and changes of waveform inside a held note.
enum SIDPerformancePitchFit {
    private struct Family: Hashable {
        var control: UInt8
        var attackDecay: UInt8
        var sustainRelease: UInt8
        var routed: Bool
    }

    static func normalize(_ traits: [SIDSoundTraits], tuningOffset: Int, profile: SIDTargetProfile) -> [SIDSoundTraits] {
        var steady: Set<Family> = []
        for sound in traits {
            guard let family = family(of: sound), let pitches = heldPitches(of: sound), pitches.count >= 8,
                  pitches.max()! - pitches.min()! <= SIDFitScore.pitchTolerance else { continue }
            steady.insert(family)
        }
        return traits.map { sound in
            guard let family = family(of: sound), steady.contains(family),
                  let slide = slide(of: sound) else { return sound }
            return SIDSoundTraits(
                performance: sound.performance, tuningOffset: tuningOffset, profile: profile, pitchSlides: [slide]
            )
        }
    }

    private static func family(of sound: SIDSoundTraits) -> Family? {
        let held = sound.performance.frames.prefix(sound.performance.heldFrames)
        guard let first = held.first, held.allSatisfy({
            $0.voice.isPitched && !$0.voice.waveform.contains(.noise)
                && $0.voice.control == first.voice.control
                && $0.voice.attackDecay == first.voice.attackDecay
                && $0.voice.sustainRelease == first.voice.sustainRelease
                && $0.isRouted == first.isRouted
        }) else { return nil }
        return Family(
            control: first.voice.control, attackDecay: first.voice.attackDecay,
            sustainRelease: first.voice.sustainRelease, routed: first.isRouted
        )
    }

    private static func heldPitches(of sound: SIDSoundTraits) -> [Int]? {
        let pitches = sound.pitches.prefix(sound.performance.heldFrames)
        guard pitches.allSatisfy({ $0 != nil }) else { return nil }
        return pitches.compactMap { $0 }
    }

    private static func slide(of sound: SIDSoundTraits) -> SIDReperformance.PitchSlide? {
        guard let pitches = heldPitches(of: sound), pitches.count >= 12 else { return nil }
        let changes = pitches.indices.dropFirst().filter { abs(pitches[$0] - pitches[$0 - 1]) > 4 }
        guard let firstMove = changes.first, let lastMove = changes.last else { return nil }
        let first = firstMove - 1
        let calls = lastMove - first
        let distance = pitches[lastMove] - pitches[first]
        guard calls >= 8, abs(distance) >= SIDFrequencyTable.unitsPerSemitone else { return nil }
        let rate = Int((Double(distance) / Double(calls * SIDEffectScale.pitchUnitsPerRateStep)).rounded())
        guard rate != 0, abs(rate) <= 255 else { return nil }
        let slide = SIDReperformance.PitchSlide(firstCall: firstMove, calls: calls, rate: rate)
        // Fit a hold/ramp/hold to the entire held note. A collection of local
        // straight sections is not enough: even vibrato legs have those.
        // Subtract exactly what our player executes, not the raw curve.
        let residual = pitches.enumerated().map { call, pitch in pitch - slide.offset(at: call) }
        if residual.max()! - residual.min()! <= SIDFitScore.pitchTolerance { return slide }
        return nil
    }
}

extension SIDReperformance.PitchSlide {
    func offset(at call: Int) -> Int {
        min(max(0, call - firstCall + 1), calls) * rate * SIDEffectScale.pitchUnitsPerRateStep
    }
}
