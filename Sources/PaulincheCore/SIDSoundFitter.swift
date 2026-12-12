/// What an imported instrument was fitted to and how it turned out.
struct SIDFittedSound: Sendable {
    var instrument: SIDInstrument
    /// The gate closes at a fixed place of the step sequence; a key release
    /// is no part of how the tune played it.
    var hasProgrammedGate: Bool
    /// The voice goes through a filter that moves without regard to the
    /// sound's notes, so no filter program could be fitted.
    var hasFreeFilter = false
    /// Semitones from a captured sound's first tone to the note the
    /// instrument plays it on.
    var noteShift = 0
    var hasTruncatedSequence = false
}

/// Fits a `SIDInstrument` to a group of captured sounds.
enum SIDSoundFitter {
    struct Context: Sendable {
        var capture: SIDRegisterCapture
        /// All sounds of the capture, voice by voice in the order played.
        var sounds: [SIDSoundTraits]
        var groupOfSound: [Int]
        /// The filter setting of a tune whose filter never moves.
        var staticFilter: SIDFilterSetting?
    }

    /// A gate that closes this early in every note is a drum's, whatever
    /// the note lengths say.
    static let programmedGateFrames = 2
    static let shareOfVaryingStarts = 0.3

    static func fit(_ group: SIDSoundGroup, in context: Context) -> SIDFittedSound {
        let members = group.members.map { context.sounds[$0] }
        let longest = members[0]
        let hasProgrammedGate = closesGateItself(members)

        struct State: Equatable {
            var code: SIDSoundTraits.Code
            var gate: Bool
        }
        let states = zip(group.codes(of: longest), longest.performance.frames).map { code, frame in
            State(code: code, gate: hasProgrammedGate ? frame.voice.isGated : true)
        }
        var program = SIDSeriesShape.stepProgram(for: states)
        if !program.isExact, let loop = driftingChord(in: longest.performance) {
            // Keep the attack and early drift. Use each chord position's
            // most common late pitch for the repeating part.
            let start = program.steps.count - loop.period
            for index in start..<program.steps.count {
                let phase = stride(from: index, to: states.count, by: loop.period)
                if let pitch = phase.map({ states[$0].code.pitch }).mostFrequent {
                    program.steps[index].code.pitch = pitch
                }
            }
            var head = start
            while head > loop.start && program.steps[head - 1] == program.steps.last {
                program.steps.removeLast()
                head -= 1
            }
            program.loopStart = head
        }
        let waveforms = program.steps.map { SIDWaveformMask(rawValue: $0.code.control) }
        let baseWaveform = waveforms.mostFrequent ?? .pulse
        let steps = program.steps.map { state in
            let waveform = SIDWaveformMask(rawValue: state.code.control)
            let pitch: SIDStepSequence.Step.Pitch = switch state.code.pitch {
                case let .relative(semitones): .relative(semitones: semitones)
                case let .absolute(midiNote): .absolute(midiNote: midiNote)
            }
            return SIDStepSequence.Step(
                waveform: waveform == baseWaveform ? nil : waveform,
                gate: state.gate,
                ring: state.code.control & 0x04 != 0,
                sync: state.code.control & 0x02 != 0,
                test: state.code.control & SIDRegister.testBit != 0,
                pitch: pitch
            )
        }
        let sequence = SIDStepSequence(steps: steps, loopStart: program.loopStart, callsPerStep: program.callsPerStep)
        // The instrument's note is the one the sound rests on, so that a
        // key plays what it names; the codes count from the first tone.
        let held = group.codes(of: longest).prefix(max(1, longest.performance.heldFrames))
        let noteShift = held.compactMap { code -> Int? in
            guard case let .relative(semitones) = code.pitch else { return nil }
            return semitones
        }.mostFrequent ?? 0

        var instrument = SIDInstrument(
            name: "",
            adsr: SIDADSR(
                attack: Int(longest.attackDecay >> 4),
                decay: Int(longest.attackDecay & 0x0f),
                sustain: Int(longest.sustainRelease >> 4),
                release: Int(longest.sustainRelease & 0x0f)
            ),
            baseWaveform: baseWaveform,
            sequence: sequence.transposed(by: -noteShift)
        )
        if waveforms.contains(where: { $0.contains(.pulse) }) {
            (instrument.pulseWidth, instrument.pulseTable) = pulse(of: group, in: context)
        }
        instrument.fineTune = fineTune(of: group, in: context, instrument: instrument,
                                       noteShift: noteShift, hasProgrammedGate: hasProgrammedGate)
        instrument.vibrato = vibrato(of: group, in: context, instrument: instrument, noteShift: noteShift)
        let filter = filter(of: group, in: context, hasProgrammedGate: hasProgrammedGate)
        instrument.filterRouted = filter.isRouted
        instrument.filterProgram = filter.program
        return SIDFittedSound(
            instrument: instrument.normalized(),
            hasProgrammedGate: hasProgrammedGate,
            hasFreeFilter: filter.isFree,
            noteShift: noteShift,
            hasTruncatedSequence: !program.isExact
        )
    }

    /// A gate that closes at the same call in every note belongs to the
    /// instrument; one that follows the length of the note is the key. Notes
    /// that all have one length cannot tell the two apart and count as
    /// keys, which leaves the instrument playable at any length.
    private static func closesGateItself(_ members: [SIDSoundTraits]) -> Bool {
        let held = members[0].performance.heldFrames
        guard members.allSatisfy({ $0.performance.heldFrames == held && $0.performance.closesGate }) else {
            return false
        }
        if held <= programmedGateFrames { return true }
        return members.count >= 3 && Set(members.compactMap(\.performance.framesToNext)).count >= 2
    }

    // MARK: Pulse width


    private static func pulse(of group: SIDSoundGroup, in context: Context) -> (width: Int, table: SIDPulseTable?) {
        let members = group.members.map { context.sounds[$0] }
        let starts = members.map { Int($0.performance.frames[0].voice.pulseWidth) }
        let usualStart = starts.mostFrequent ?? SIDInstrument.pulseWidthRange.upperBound / 2
        let varying = starts.filter { $0 != usualStart }.count
        let carriesOn = members.count >= 3 && Double(varying) >= shareOfVaryingStarts * Double(members.count)
        guard carriesOn, let run = longestRun(of: group, in: context) else {
            // The table runs on after the release, so the whole sound counts.
            let widths = members[0].performance.frames.map { Int($0.voice.pulseWidth) }
            return (widths[0], .fitted(to: SIDPulseTable.changes(between: widths)))
        }
        let series = context.capture.frames[run.frames].map { Int($0.voice(run.voice).pulseWidth) }
        let exact = SIDPulseTable.fitted(to: SIDPulseTable.changes(between: series), continuesAcrossNotes: true)
        // A table that found its loop repeats the tune for good. One that
        // did not is a stretch of something longer: then the usual ways
        // players move a pulse width are tried before the stretch is kept.
        let continuing = exact?.loopStart == nil
            ? SIDPulseTable.idiom(in: series)?.continuingAcrossNotes() ?? exact : exact
        // Different note lengths can leave different initial widths even
        // when the tune restarts the motion. Compare that interpretation
        // across the complete group, including newly merged vibrato notes.
        let widths = members[0].performance.frames.map { Int($0.voice.pulseWidth) }
        if let local = SIDPulseTable.fitted(to: SIDPulseTable.changes(between: widths)),
           [widths[0]] + local.values(from: widths[0], calls: widths.count - 1) == widths,
           pulseMatches(width: widths[0], table: local, group: group, context: context)
            > pulseMatches(width: series[0], table: continuing, group: group, context: context) {
            return (widths[0], local)
        }
        return (series[0], continuing)
    }

    /// Compare through the real kernel, including intervening instruments
    /// that reset a carrying table. Only held, audible pulse calls count.
    private static func pulseMatches(width: Int, table: SIDPulseTable?, group: SIDSoundGroup, context: Context) -> Int {
        let id = context.groupOfSound[group.representative]
        let tone = SIDInstrument(name: "Pulse fit", baseWaveform: .pulse, pulseWidth: width, pulseTable: table)
        let notes = context.sounds.enumerated().map { index, sound in
            SIDReperformance.Note(frame: sound.performance.startFrame, voice: sound.performance.voice,
                                  instrument: context.groupOfSound[index] == id ? 0 : 1, midiNote: 60)
        }
        guard let played = SIDReperformance.capture(notes: notes, instruments: [tone, SIDInstrument(name: "Other")],
                                                    settings: SIDSongSettings(hardRestart: .off), frames: context.capture.frames.count) else { return -1 }
        var matches = 0
        for index in group.members {
            let performance = context.sounds[index].performance
            // The segmenter caps the observation of a long held note.
            // Its gate duration can therefore exceed the captured frames.
            for (call, frame) in performance.frames.prefix(performance.heldFrames).enumerated() {
                let wanted = frame.voice
                guard wanted.waveform.contains(.pulse), !wanted.hasTestBit else { continue }
                let actual = played.frames[performance.startFrame + call].voice(performance.voice)
                if abs(Int(wanted.pulseWidth) - Int(actual.pulseWidth)) <= SIDFitScore.pulseWidthTolerance { matches += 1 }
            }
        }
        return matches
    }

    /// The longest stretch of a voice in which the group's sounds follow
    /// one another with nothing else between, as calls of the capture. A
    /// pulse width that carries on is one series across them.
    static func longestRun(of group: SIDSoundGroup, in context: Context) -> (voice: Int, frames: Range<Int>)? {
        let id = context.groupOfSound[group.representative]
        var best: (voice: Int, frames: Range<Int>)?
        var runStart: Int?
        var runVoice = -1
        func close(at end: Int) {
            guard let start = runStart else { return }
            if best == nil || end - start > best!.frames.count { best = (runVoice, start..<end) }
        }
        for (index, sound) in context.sounds.enumerated() {
            let performance = sound.performance
            let end = performance.startFrame + performance.frames.count
            if context.groupOfSound[index] == id, runStart != nil, performance.voice == runVoice {
                close(at: end)
            } else if context.groupOfSound[index] == id {
                runStart = performance.startFrame
                runVoice = performance.voice
                close(at: end)
            } else {
                runStart = nil
            }
        }
        return best
    }
}

extension SIDStepSequence {
    /// The sequence with every relative step moved by `semitones`.
    func transposed(by semitones: Int) -> SIDStepSequence {
        var copy = self
        copy.steps = steps.map { step in
            guard case let .relative(offset) = step.pitch else { return step }
            var moved = step
            moved.pitch = .relative(semitones: offset + semitones)
            return moved
        }
        return copy
    }
}
