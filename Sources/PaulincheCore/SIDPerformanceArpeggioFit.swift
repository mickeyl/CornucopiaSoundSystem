import Foundation

/// Separates changing chord voicings only when several occurrences provide
/// contrasting intervals with the same discrete contour and timbre. A fixed
/// factory chord, octave blip or pitch sweep remains an instrument program.
enum SIDPerformanceArpeggioFit {
    private struct Family: Hashable {
        var attackDecay: UInt8
        var sustainRelease: UInt8
        var controls: [UInt8]
        var ranks: [Int]
        var routing: [Bool]
        var pulse: [UInt16]
    }

    static func normalize(_ traits: [SIDSoundTraits], tuningOffset: Int, profile: SIDTargetProfile) -> [SIDSoundTraits] {
        var families: [Family: [Int]] = [:]
        for (index, sound) in traits.enumerated() {
            let frames = sound.performance.frames
            guard (5...32).contains(frames.count), sound.performance.heldFrames >= 3,
                  sound.pitchSlides.isEmpty, sound.legatoNotes.isEmpty,
                  frames.allSatisfy({ $0.voice.isPitched && !$0.voice.waveform.contains(.noise)
                      && $0.voice.attackDecay == sound.attackDecay && $0.voice.sustainRelease == sound.sustainRelease }),
                  sound.pitches.allSatisfy({ pitch in
                      guard let pitch else { return false }
                      return abs(pitch - SIDPitchMeasure.midiNote(ofPitch: pitch) * 256) <= SIDFitScore.pitchTolerance
                  }) else { continue }
            let notes = sound.pitches.compactMap { $0 }.map { SIDPitchMeasure.midiNote(ofPitch: $0) }
            let ordered = Set(notes).sorted()
            guard ordered.count >= 3, ordered.count <= 5,
                  zip(notes, notes.dropFirst()).filter({ abs($1 - $0) >= 2 }).count >= 2 else { continue }
            let key = Family(attackDecay: sound.attackDecay, sustainRelease: sound.sustainRelease,
                controls: frames.map { $0.voice.control & ~SIDRegister.gateBit },
                ranks: notes.map { ordered.firstIndex(of: $0)! }, routing: frames.map(\.isRouted),
                pulse: frames.map { $0.voice.pulseWidth })
            families[key, default: []].append(index)
        }
        var result = traits
        for members in families.values {
            guard members.count >= 4, Set(members.map { traits[$0].codes }).count >= 2 else { continue }
            for index in members {
                let sound = traits[index]
                let notes = sound.pitches.compactMap { $0 }.map { SIDPitchMeasure.midiNote(ofPitch: $0) }
                let changes = notes.indices.dropFirst().filter { notes[$0] != notes[$0 - 1] }.map {
                    SIDReperformance.LegatoNote(firstCall: $0, midiNote: notes[$0], continuesAfterRelease: true)
                }
                result[index] = SIDSoundTraits(performance: sound.performance, tuningOffset: tuningOffset,
                    profile: profile, legatoNotes: changes)
            }
        }
        return result
    }
}

extension SIDPerformanceArpeggioFit {
    /// Keep a single playable instrument in the lab. In the arrangement
    /// a repeating voicing belongs in the step table so it can play across
    /// note-off without a legato row (and speed change) on every tick.
    static func loop(for note: SIDReperformance.Note, tone: SIDInstrument) -> SIDInstrument? {
        guard let changes = note.legatoNotes, let last = changes.last,
              changes.allSatisfy({ $0.continuesAfterRelease == true }),
              last.firstCall < SIDStepSequence.stepCountRange.upperBound, note.pitchSlides == nil,
              tone.pulseTable == nil, tone.filterProgram?.table == nil,
              tone.sequence.steps.count == 1, var step = tone.sequence.steps.first,
              case let .relative(base) = step.pitch else { return nil }
        var offsets = [Int](repeating: 0, count: last.firstCall + 1)
        for change in changes {
            guard offsets.indices.contains(change.firstCall) else { return nil }
            for i in change.firstCall..<offsets.count { offsets[i] = change.midiNote - note.midiNote }
        }
        guard let cycle = SIDSeriesShape.periodicTail(of: offsets, longestPeriod: offsets.count / 2),
              cycle.start == 0, cycle.period >= 3, Set(offsets).count >= 3,
              offsets.allSatisfy({ SIDStepSequence.Step.relativeSemitoneRange.contains(base + $0) }) else { return nil }
        var chord = tone
        chord.id = UUID()
        chord.name += " [" + offsets.prefix(cycle.period).map(String.init).joined(separator: ",") + "]"
        chord.sequence = SIDStepSequence(steps: offsets.prefix(cycle.period).map {
            step.pitch = .relative(semitones: base + $0)
            return step
        }, loopStart: 0)
        return chord
    }
}
