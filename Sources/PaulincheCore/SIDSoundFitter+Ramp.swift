extension SIDSoundFitter {
    /// A frequency ramp followed by a sustained triangle can overflow the
    /// step table even though the destination is one stable note. Sample
    /// the attack more coarsely, reserving a step at the exact landing call.
    static func ramp(_ group: SIDSoundGroup, in context: Context, fit: SIDFittedSound) -> SIDFittedSound? {
        let sound = context.sounds[group.representative]
        let frames = sound.performance.frames.prefix(sound.performance.heldFrames)
        guard fit.hasTruncatedSequence, !fit.hasProgrammedGate, fit.instrument.sequence.loopStart == nil,
              frames.count >= 128, sound.pitchSlides.isEmpty, sound.legatoNotes.isEmpty,
              let first = frames.first?.voice, !first.waveform.contains(.noise),
              frames.allSatisfy({ $0.voice.isPitched && $0.voice.control == first.control }) else { return nil }
        let delta = Int(frames[1].voice.frequency) - Int(first.frequency)
        guard delta != 0, let change = frames.indices.dropFirst().first(where: {
            Int(frames[$0].voice.frequency) - Int(frames[$0 - 1].voice.frequency) != delta
        }), change > SIDStepSequence.stepCountRange.upperBound,
           var wave = SIDPerformancePhraseFit.triangle(in: sound, after: change - 1),
           wave.delayCalls <= change + 2 * wave.halfPeriodCalls,
           let centre = sound.pitches[wave.delayCalls],
           let before = sound.pitches[change - 1], let after = sound.pitches[change] else { return nil }
        // The last full increment may already have reached the centre.
        let landing = abs(before - centre) <= abs(after - centre) ? change - 1 : change
        guard min(abs(before - centre), abs(after - centre)) <= SIDFitScore.pitchTolerance,
              let width = SIDStepSequence.callsPerStepRange.first(where: {
                  landing.isMultiple(of: $0) && landing / $0 < SIDStepSequence.stepCountRange.upperBound
              }) else { return nil }
        if wave.delayCalls - 2 * wave.halfPeriodCalls >= landing - 1 {
            wave.delayCalls -= 2 * wave.halfPeriodCalls
        }
        let root = SIDPitchMeasure.midiNote(ofPitch: centre)
        let fine = centre - root * SIDFrequencyTable.unitsPerSemitone
        let peak = wave.halfPeriodCalls * wave.step / 2
        guard sound.pitches[landing..<frames.count].allSatisfy({ pitch in
            guard let pitch else { return false }
            return abs(pitch - centre) <= peak + 16
        }) else { return nil }
        var steps: [SIDStepSequence.Step] = []
        for call in stride(from: 0, through: landing, by: width) {
            guard let pitch = sound.pitches[call] else { return nil }
            let offset = call == landing ? 0 : SIDPitchMeasure.midiNote(ofPitch: pitch - fine) - root
            guard SIDStepSequence.Step.relativeSemitoneRange.contains(offset) else { return nil }
            var step = fit.instrument.sequence.steps[0]
            step.pitch = .relative(semitones: offset)
            steps.append(step)
        }
        var result = fit
        result.noteShift = root - sound.note
        result.instrument.sequence = .init(steps: steps, callsPerStep: width)
        result.instrument.fineTune = fine
        result.instrument.vibrato = wave
        result.hasTruncatedSequence = false
        let original = pitchMatches(fit.instrument.vibrato, instrument: fit.instrument,
                                    noteShift: fit.noteShift, group: group, context: context)
        let candidate = pitchMatches(wave, instrument: result.instrument,
                                     noteShift: result.noteShift, group: group, context: context)
        return candidate > original ? result : nil
    }
}
