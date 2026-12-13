/// A sustained lead can play an entire phrase without reopening its gate.
/// Recover row-aligned legato and bends only for otherwise clipped sounds
/// with a measured triangle and several distinct internal note changes.
enum SIDPerformancePhraseFit {
    static func refine(_ fits: inout [SIDFittedSound], groups: [SIDSoundGroup],
                       traits: inout [SIDSoundTraits], capture: SIDRegisterCapture,
                       tuningOffset: Int, profile: SIDTargetProfile) {
        let starts = traits.map { $0.performance.startFrame }
        guard let origin = starts.min(),
              let speed = (2...8).reversed().first(where: { speed in
                  starts.filter { ($0 - origin).isMultiple(of: speed) }.count * 5 >= starts.count * 4
              }) else { return }
        // A slide rests on every row boundary. Even occasional shorter
        // notes can halve the row length and make a coarse plan drift.
        let sweepSpeed = (2...speed).reversed().first { interval in
            starts.allSatisfy { ($0 - origin).isMultiple(of: interval) }
        }
        for (index, group) in groups.enumerated() {
            let fit = fits[index]
            guard fit.hasTruncatedSequence, !fit.hasProgrammedGate,
                  fit.instrument.sequence.loopStart == nil else { continue }
            if let sweepSpeed, let sweep = sweep(fit, group: group, traits: &traits, origin: origin, speed: sweepSpeed) {
                fits[index] = sweep
                continue
            }
            guard let vibrato = triangle(in: traits[group.representative]) else { continue }
            var tone = fit.instrument
            tone.sequence = .init()
            tone.fineTune = 0
            tone.vibrato = vibrato
            var phrases: [SIDReperformance.Note] = []
            for member in group.members {
                let sound = traits[member]
                let p = sound.performance
                guard p.heldFrames >= 128, sound.legatoNotes.isEmpty, sound.pitchSlides.isEmpty else { break }
                let frames = capture.frames[p.startFrame..<(p.startFrame + p.heldFrames)]
                let pitches = frames.compactMap { frame -> Int? in
                    let state = frame.voice(p.voice)
                    guard state.control == tone.baseWaveform.rawValue | SIDRegister.gateBit,
                          !state.waveform.contains(.noise),
                          let pitch = SIDPitchMeasure.pitch(frequency: state.frequency, profile: profile) else { return nil }
                    return pitch - tuningOffset
                }
                guard pitches.count == p.heldFrames,
                      zip(pitches, pitches.dropFirst()).filter({ abs($0 - $1) >= 256 }).count >= 2 else { break }
                let phase = (p.startFrame - origin) % speed
                let offsets = SIDSoundFitter.offsets(of: vibrato, calls: pitches.count)
                let note = phrase(pitches, offsets: offsets, root: sound.note, speed: speed, phase: phase)
                guard Set(note.legatoNotes?.map(\.midiNote) ?? []).count >= 3,
                      matches(note, tone, pitches) > matches(.init(frame: 0, voice: 0, instrument: 0,
                          midiNote: sound.note + fit.noteShift), fit.instrument, pitches) else { break }
                phrases.append(note)
            }
            guard phrases.count == group.members.count else { continue }
            fits[index].instrument = tone
            fits[index].hasTruncatedSequence = false
            fits[index].noteShift = 0
            for (member, phrase) in zip(group.members, phrases) {
                traits[member].legatoNotes = phrase.legatoNotes ?? []
                traits[member].pitchSlides = phrase.pitchSlides ?? []
            }
        }
    }

    static func matches(_ note: SIDReperformance.Note, _ tone: SIDInstrument, _ pitches: [Int?]) -> Int {
        guard let played = SIDReperformance.capture(notes: [note], instruments: [tone],
            settings: .init(hardRestart: .off), frames: pitches.count) else { return -1 }
        return zip(played.frames, pitches).filter { frame, wanted in
            guard let wanted, let pitch = SIDPitchMeasure.pitch(frequency: frame.voice(0).frequency) else { return false }
            return abs(pitch - wanted) <= SIDFitScore.pitchTolerance
        }.count
    }

    /// Find a rising centre crossing. The kernel starts upward, even if the
    /// source starts by going down. Require four cycles before extrapolating.
    static func triangle(in sound: SIDSoundTraits, after first: Int = 0) -> SIDVibrato? {
        let values = sound.pitches.prefix(sound.performance.heldFrames).compactMap { $0 }
        guard values.count >= 128, first <= min(255, values.count - 32) else { return nil }
        for start in first...min(255, values.count - 32) {
            guard values[start + 1] > values[start] else { continue }
            for half in stride(from: 4, through: min(32, (values.count - start) / 8), by: 2) {
                let peak = values[start + half / 2] - values[start]
                guard (16...192).contains(peak) else { continue }
                let step = (peak * 2 + half / 2) / half
                let wave = SIDVibrato(delayCalls: start, halfPeriodCalls: half, step: step)
                let offsets = SIDSoundFitter.offsets(of: .init(halfPeriodCalls: half, step: step), calls: half * 8)
                if offsets.indices.allSatisfy({ abs(values[start + $0] - values[start] - offsets[$0]) <= 8 }) {
                    return wave
                }
            }
        }
        return nil
    }

    private static func phrase(_ pitches: [Int], offsets: [Int], root: Int, speed: Int, phase: Int) -> SIDReperformance.Note {
        var changes: [SIDReperformance.LegatoNote] = []
        var slides: [SIDReperformance.PitchSlide] = []
        var current = root * 256
        for start in stride(from: speed - phase, to: pitches.count, by: speed) {
            let row = pitches[start..<min(start + speed, pitches.count)]
            // Remove the measured triangle where it actually explains this
            // row. Otherwise a wide vibrato looks like alternating notes.
            let flat = row.indices.map { pitches[$0] - offsets[$0] }
            let followsWave = flat.max()! - flat.min()! <= 24
            let target = (followsWave ? flat.reduce(0, +) : row.reduce(0, +)) / row.count
            let note = SIDPitchMeasure.midiNote(ofPitch: target)
            let ticks = row.count - 1
            let delta = pitches[start + ticks] - pitches[start]
            if !followsWave, ticks > 0, abs(delta) >= 80, abs(pitches[start] - current) < 192,
               zip(row, row.dropFirst()).allSatisfy({ ($1 - $0).signum() == delta.signum() }) {
                let unit = SIDEffectScale.pitchUnitsPerRateStep * ticks
                let rate = Int((Double(pitches[start + ticks] - current) / Double(unit)).rounded())
                if rate != 0 {
                    slides.append(.init(firstCall: start + 1, calls: ticks, rate: rate))
                    current += rate * unit
                }
            } else if abs(target - current) > 128 {
                changes.append(.init(firstCall: start, midiNote: note))
                current = note * 256
            }
        }
        return .init(frame: 0, voice: 0, instrument: 0, midiNote: root,
                     pitchSlides: slides.isEmpty ? nil : slides, legatoNotes: changes)
    }
}
