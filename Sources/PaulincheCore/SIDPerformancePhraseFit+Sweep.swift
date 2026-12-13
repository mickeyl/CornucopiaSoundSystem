extension SIDPerformancePhraseFit {
    /// A fixed frequency decrement is an accelerating pitch slide. Keep
    /// the TEST and attack steps, then follow the ramp with native row
    /// effects. Carry the rounding error into the next row.
    static func sweep(_ fit: SIDFittedSound, group: SIDSoundGroup, traits: inout [SIDSoundTraits],
                      origin: Int, speed: Int) -> SIDFittedSound? {
        let example = traits[group.representative]
        guard fit.instrument.sequence.callsPerStep == 1, fit.instrument.sequence.steps.count >= 3,
              example.performance.frames[0].voice.hasTestBit,
              case let .relative(shift) = group.codes(of: example)[2].pitch else { return nil }
        var result = fit
        result.instrument.sequence = SIDStepSequence(steps: Array(fit.instrument.sequence.steps.prefix(3)))
            .transposed(by: fit.noteShift - shift)
        for step in result.instrument.sequence.steps {
            if case let .relative(offset) = step.pitch,
               !SIDStepSequence.Step.relativeSemitoneRange.contains(offset) { return nil }
        }
        result.instrument.fineTune = 0
        result.instrument.vibrato = nil
        result.noteShift = shift
        result.hasTruncatedSequence = false
        var plans: [[SIDReperformance.PitchSlide]] = []
        for member in group.members {
            let sound = traits[member]
            let p = sound.performance
            guard p.heldFrames >= 64, p.heldFrames <= p.frames.count,
                  (p.startFrame - origin).isMultiple(of: speed),
                  sound.pitchSlides.isEmpty, sound.legatoNotes.isEmpty else { return nil }
            let body = p.frames[2..<p.heldFrames].prefix { $0.voice.isPitched }
            guard body.count >= p.heldFrames - 3, let first = body.first?.voice,
                  !first.waveform.contains(.noise),
                  body.allSatisfy({ $0.voice.control == first.control }) else { return nil }
            let deltas = zip(body, body.dropFirst()).map { Int($1.voice.frequency) - Int($0.voice.frequency) }
            guard let delta = deltas.mostFrequent, delta != 0,
                  deltas.allSatisfy({ $0 == delta || $0 == 0 }),
                  deltas.filter({ $0 == delta }).count * 10 >= deltas.count * 9 else { return nil }
            let root = sound.note + shift
            let end = 2 + body.count
            var current = SIDFrequencyTable.pitch(midiNote: root)
            var slides: [SIDReperformance.PitchSlide] = []
            for row in stride(from: speed, to: end, by: speed) {
                let last = min(row + speed, end) - 1
                let ticks = last - row
                guard ticks > 0, let pitch = sound.pitches[last] else { continue }
                let unit = ticks * SIDEffectScale.pitchUnitsPerRateStep
                let rate = Int((Double(pitch - current) / Double(unit)).rounded())
                guard abs(rate) <= 255 else { return nil }
                if rate != 0 {
                    slides.append(.init(firstCall: row + 1, calls: ticks, rate: rate))
                    current += rate * unit
                }
            }
            let pitches = Array(sound.pitches.prefix(end))
            let note = SIDReperformance.Note(frame: 0, voice: 0, instrument: 0, midiNote: root, pitchSlides: slides)
            let baseline = SIDReperformance.Note(frame: 0, voice: 0, instrument: 0, midiNote: sound.note + fit.noteShift)
            guard matches(note, result.instrument, pitches) > matches(baseline, fit.instrument, pitches) else { return nil }
            plans.append(slides)
        }
        for (index, slides) in zip(group.members, plans) { traits[index].pitchSlides = slides }
        return result
    }
}
