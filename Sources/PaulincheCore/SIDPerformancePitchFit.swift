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
            guard let family = family(of: sound), steady.contains(family) else { return sound }
            if let articulation = glideAndJump(of: sound) {
                let ornament = periodicTailSlides(of: sound, after: articulation.note)
                return SIDSoundTraits(performance: sound.performance, tuningOffset: tuningOffset, profile: profile,
                                      pitchSlides: [articulation.slide] + ornament, legatoNotes: [articulation.note])
            }
            guard let slide = slide(of: sound) else { return sound }
            return SIDSoundTraits(
                performance: sound.performance, tuningOffset: tuningOffset, profile: profile, pitchSlides: [slide]
            )
        }
    }

    /// A small repeating held-tail ornament, fitted only after an accepted
    /// internal note. Expand its bounded periodic pitch motif to existing
    /// slide increments; never copy frequency registers into an instrument.
    private static func periodicTailSlides(of sound: SIDSoundTraits, after note: SIDReperformance.LegatoNote) -> [SIDReperformance.PitchSlide] {
        guard let pitches = heldPitches(of: sound), pitches.indices.contains(note.firstCall) else { return [] }
        let wanted = Array(pitches[note.firstCall...]).map { $0 - note.midiNote * 256 }
        let offsets = wanted.map { Int((Double($0) / 16).rounded()) * 16 }
        guard offsets.allSatisfy({ abs($0) <= 128 }),
              let tail = SIDSeriesShape.periodicTail(of: offsets, longestPeriod: 16),
              tail.period >= 2, tail.start <= 8,
              offsets.count - tail.start >= tail.period * 3 else { return [] }
        let motif = Array(offsets[tail.start..<(tail.start + tail.period)])
        guard motif.max()! - motif.min()! >= 32 else { return [] }
        let model = offsets.indices.map { call in
            call < tail.start ? offsets[call] : motif[(call - tail.start) % motif.count]
        }
        guard zip(model, wanted).allSatisfy({ abs($0 - $1) <= 16 }) else { return [] }
        var slides: [SIDReperformance.PitchSlide] = []
        var previous = 0
        for (call, offset) in model.enumerated() {
            let rate = (offset - previous) / SIDEffectScale.pitchUnitsPerRateStep
            previous = offset
            guard rate != 0 else { continue }
            let first = note.firstCall + call
            if let last = slides.last, last.rate == rate, last.firstCall + last.calls == first {
                slides[slides.count - 1].calls += 1
            } else {
                slides.append(.init(firstCall: first, calls: 1, rate: rate))
            }
        }
        return slides
    }

    /// A directed glide followed by one internal note jump, then a held
    /// tone with at most a small ornament. No waveform or envelope changes.
    private static func glideAndJump(of sound: SIDSoundTraits) -> (slide: SIDReperformance.PitchSlide, note: SIDReperformance.LegatoNote)? {
        guard let pitches = heldPitches(of: sound), pitches.count >= 32 else { return nil }
        let jumps = pitches.indices.dropFirst().filter { abs(pitches[$0] - pitches[$0 - 1]) >= 256 }
        guard jumps.count == 1, let boundary = jumps.first, boundary >= 12, pitches.count - boundary >= 16 else { return nil }
        let tail = Array(pitches[boundary...])
        guard tail.max()! - tail.min()! <= 128 else { return nil }
        let prefix = Array(pitches[..<boundary])
        let firstMove = prefix.indices.dropFirst().first { abs(prefix[$0] - prefix[0]) > 4 } ?? 1
        let distance = prefix.last! - prefix[0]
        guard abs(distance) >= 128,
              zip(prefix, prefix.dropFirst()).allSatisfy({ distance > 0 ? $1 >= $0 - 4 : $1 <= $0 + 4 }) else { return nil }
        var best: (SIDReperformance.PitchSlide, Int)?
        for stride in 1...4 {
            let moves = (prefix.count - 1 - firstMove) / stride + 1
            let rate = Int((Double(distance) / Double(moves * SIDEffectScale.pitchUnitsPerRateStep)).rounded())
            guard rate != 0, abs(rate) <= 255 else { continue }
            let slide = SIDReperformance.PitchSlide(firstCall: firstMove, calls: boundary - firstMove, rate: rate, stride: stride)
            let residual = prefix.enumerated().map { $0.element - slide.offset(at: $0.offset) }
            let error = residual.map { abs($0 - prefix[0]) }.max()!
            if error <= SIDFitScore.pitchTolerance, best == nil || error < best!.1 { best = (slide, error) }
        }
        guard let best else { return nil }
        let note = SIDPitchMeasure.midiNote(ofPitch: tail[0])
        guard abs(note - sound.note) >= 1, abs(tail[0] - note * 256) <= SIDFitScore.pitchTolerance else { return nil }
        return (best.0, .init(firstCall: boundary, midiNote: note))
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
        let count = min(max(0, call - firstCall + 1), max(0, calls))
        let stride = (self.stride ?? 1).clamped(to: 1...16)
        let moves = count == 0 ? 0 : (count - 1) / stride + 1
        return moves * rate.clamped(to: -255...255) * SIDEffectScale.pitchUnitsPerRateStep
    }
}
