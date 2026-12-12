extension SIDSoundImport {
    // A gate-off step with zero ADSR clears the envelope's rate counter
    // before the next attack. It is an arrangement event, not a playable
    // sound in the collection. Keep the oscillator running without TEST.
    static let drumReset = SIDInstrument(
        name: "ADSR Reset", adsr: .init(attack: 0, decay: 0, sustain: 0, release: 0),
        baseWaveform: .triangle, sequence: .init(steps: [.init(gate: false)])
    )

    static func drumResets(in capture: SIDRegisterCapture, notes: [SIDReperformance.Note],
                           instruments: [SIDInstrument]) -> [SIDReperformance.Note] {
        guard instruments.count < instrumentLimit else { return [] }
        var previous: [Int: SIDReperformance.Note] = [:]
        var resets: [SIDReperformance.Note] = []
        for note in notes {
            let voice = note.voice
            defer { previous[voice] = note }
            let start = note.frame - SIDTraceSegmenter.leadInFrames
            guard let last = previous[voice], start > last.frame,
                  last.releaseFrame == nil, last.legatoNotes == nil, last.pitchSlides == nil else { continue }
            let drum = instruments[last.instrument]
            guard !drum.filterRouted, drum.filterProgram == nil, drum.adsr.release > 0,
                  drum.sequence.steps.contains(where: { ($0.waveform ?? drum.baseWaveform).contains(.noise) }),
                  drum.sequence.steps.contains(where: { !$0.gate }) else { continue }
            let before = capture.frames[start - 1].voice(voice)
            guard !before.isGated, before.sustainRelease != 0,
                  capture.frames[start..<note.frame].allSatisfy({ frame in
                      let state = frame.voice(voice)
                      return !state.isGated && state.attackDecay == 0 && state.sustainRelease == 0
                  }) else { continue }
            resets.append(.init(frame: start, voice: voice, instrument: instruments.count, midiNote: last.midiNote))
        }
        return resets
    }
}
