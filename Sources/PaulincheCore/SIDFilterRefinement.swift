/// A majority of static attacks can hide a repeated moving filter whose
/// longer tail matters more. Try that interpretation on the shared chip,
/// preserving the grouping and every other instrument parameter.
enum SIDFilterRefinement {
    static func refine(_ fits: inout [SIDFittedSound], groups: [SIDSoundGroup],
                       context: SIDSoundFitter.Context, idleFilter: SIDFilterSetting) {
        var alternatives: [(Int, SIDFilterProgram)] = []
        for index in fits.indices {
            let instrument = fits[index].instrument
            guard instrument.filterRouted, let program = instrument.filterProgram, program.table == nil else { continue }
            let moving = groups[index].members.filter { member in
                let sound = context.sounds[member]
                return SIDSoundFitter.isUncontested(sound, in: context)
                    && Set(sound.performance.frames.prefix(3).map(\.filter)).count > 1
            }
            guard moving.count >= 4 else { continue }
            let group = SIDSoundGroup(members: moving, noiseFollowsNote: groups[index].noiseFollowsNote)
            // Sparse moving examples can inherit different preparation
            // states. Keep the full group's supported start in that case.
            let alternative = SIDSoundFitter.filter(of: group, in: context,
                hasProgrammedGate: fits[index].hasProgrammedGate, fallbackStart: program.start).program
            guard let alternative, let table = alternative.table, !table.continuesAcrossNotes else { continue }
            alternatives.append((index, alternative))
        }
        guard !alternatives.isEmpty else { return }

        let notes = context.sounds.enumerated().map { index, sound in
            let performance = sound.performance
            let group = context.groupOfSound[index]
            let next = index + 1 < context.sounds.count && context.sounds[index + 1].performance.voice == performance.voice
                ? context.sounds[index + 1].performance.startFrame : context.capture.frames.count
            let release = performance.startFrame + performance.heldFrames
            return SIDReperformance.Note(frame: performance.startFrame, voice: performance.voice,
                instrument: group, midiNote: sound.note + fits[group].noteShift,
                releaseFrame: fits[group].hasProgrammedGate || release >= next ? nil : release)
        }
        let settings = SIDSongSettings(hardRestart: .off, idleFilter: idleFilter)
        var instruments = fits.map(\.instrument)
        func matches() -> Int? {
            guard let played = SIDReperformance.capture(notes: notes, instruments: instruments,
                settings: settings, frames: context.capture.frames.count) else { return nil }
            var matches = 0
            for (index, sound) in context.sounds.enumerated() {
                let performance = sound.performance
                let calls = fits[context.groupOfSound[index]].hasProgrammedGate
                    ? performance.frames.count : min(performance.heldFrames, performance.frames.count)
                for call in 0..<calls {
                    let wanted = performance.frames[call]
                    let actual = played.frames[performance.startFrame + call]
                    guard wanted.isRouted || actual.isRouted(voice: performance.voice) else { continue }
                    if wanted.isRouted == actual.isRouted(voice: performance.voice),
                       abs(wanted.filter.cutoff - actual.filter.cutoff) <= SIDFitScore.cutoffTolerance,
                       wanted.filter.resonance == actual.filter.resonance, wanted.filter.mode == actual.filter.mode {
                        matches += 1
                    }
                }
            }
            return matches
        }
        guard var best = matches() else { return }
        for (index, alternative) in alternatives {
            let previous = instruments[index].filterProgram
            instruments[index].filterProgram = alternative
            if let count = matches(), count > best {
                best = count
                fits[index].instrument.filterProgram = alternative
                fits[index].hasFreeFilter = false
            } else {
                instruments[index].filterProgram = previous
            }
        }
    }
}
