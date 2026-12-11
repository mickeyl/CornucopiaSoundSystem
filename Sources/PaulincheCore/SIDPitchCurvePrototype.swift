/// Offline proposal for separating a sound's pitch from its control steps.
/// Never installed by the importer or saved in a SIDInstrument. Reuse on
/// other occurrences must be measured before proposing a target extension.
public struct SIDPitchCurvePrototype: Encodable, Equatable, Sendable {
    public var curve: SIDPitchCurve
    public var instrument: SIDInstrument
    public var envelopeChanges: [SIDEnvelopeChange]

    public init?(sound: SIDSoundImport.Sound, tuningOffset: Int) {
        let frames = sound.example.frames
        guard sound.hasTruncatedSequence, frames.count >= 32 else { return nil }
        let base = sound.exampleNote * SIDFrequencyTable.unitsPerSemitone
        var previous = 0
        let offsets = frames.map { frame in
            if frame.voice.isPitched, !frame.voice.waveform.contains(.noise),
               let pitch = SIDPitchMeasure.pitch(frequency: frame.voice.frequency) {
                previous = pitch - tuningOffset - base
            }
            return previous
        }
        guard let curve = SIDPitchCurve.fit(offsets: offsets),
              curve.proposedByteCount * 5 < offsets.count * 2 * 4 else { return nil }

        // Fit control/gate/noise independently, using the existing 32-step
        // program and its loop rules. Do not mask another truncation.
        let steps = frames.map { frame in
            let voice = frame.voice
            let pitch: SIDStepSequence.Step.Pitch = voice.waveform.contains(.noise)
                ? .absolute(midiNote: SIDPitchMeasure.pitch(frequency: voice.frequency).map(SIDPitchMeasure.midiNote) ?? 60)
                : .relative(semitones: 0)
            return SIDStepSequence.Step(
                waveform: voice.waveform, gate: voice.isGated,
                ring: voice.control & 4 != 0, sync: voice.control & 2 != 0,
                test: voice.hasTestBit, pitch: pitch
            )
        }
        let control = SIDSeriesShape.stepProgram(for: steps)
        guard control.isExact else { return nil }
        var instrument = sound.instrument
        instrument.sequence = SIDStepSequence(steps: control.steps, loopStart: control.loopStart, callsPerStep: control.callsPerStep)
        instrument.fineTune = 0
        instrument.vibrato = nil
        self.instrument = instrument
        self.curve = curve
        var changes: [SIDEnvelopeChange] = []
        for (call, frame) in frames.enumerated() {
            if changes.last?.attackDecay != frame.voice.attackDecay
                || changes.last?.sustainRelease != frame.voice.sustainRelease {
                changes.append(.init(firstCall: call, attackDecay: frame.voice.attackDecay,
                                     sustainRelease: frame.voice.sustainRelease))
            }
        }
        envelopeChanges = changes
    }

    public func score(performance: CapturedSIDPerformance, midiNote: Int, settings: SIDSongSettings, tuningOffset: Int) -> SIDFitScore? {
        var settings = settings
        settings.hardRestart = .off
        guard let played = SIDReperformance.capture(
            notes: [.init(frame: 0, voice: performance.voice, instrument: 0, midiNote: midiNote,
                          releaseFrame: performance.heldFrames < performance.frames.count ? performance.heldFrames : nil)],
            instruments: [instrument], settings: settings, frames: performance.frames.count,
            experimentalPitchCurves: [0: curve], experimentalEnvelopes: [0: envelopeChanges]
        ) else { return nil }
        var score = SIDFitScore()
        for call in 0..<min(performance.heldFrames, performance.frames.count) {
            let frame = played.frames[call]
            score.count(captured: performance.frames[call], played: frame.voice(performance.voice),
                        playedFilter: frame.filter, playedRouted: frame.isRouted(voice: performance.voice),
                        tuningOffset: tuningOffset, profile: .c64PAL)
        }
        return score
    }
}
