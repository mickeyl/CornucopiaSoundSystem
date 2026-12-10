import Foundation

/// The fixture for the sample voice.
extension SIDPlayerParityFixtures {
    static func sampleVoice() -> SIDPlayerParityFixture {
        let rate = 8_000.0
        func sample(_ name: String, frames: [Float], loop: SampleLoop? = nil) -> Instrument {
            .sample(SampleInstrument(
                name: name,
                metadata: SampleMetadata(frameCount: frames.count, sampleRate: rate, channelCount: 1),
                frames: frames,
                loop: loop
            ))
        }
        // Long enough to cross two pages of packed data.
        let thump = (0..<1_100).map { Float(sin(Double($0) * 0.19) * exp(-Double($0) / 300)) }
        let tone = (0..<96).map { Float(0.7 * sin(Double($0) * .pi / 16)) }
        let tick: [Float] = [0.9, -0.9, 0.5, -0.5]

        let lead = SIDInstrument(name: "Lead", baseWaveform: .pulse, pulseWidth: 1_024)
        let filtered = SIDInstrument(
            name: "Filtered Bass",
            baseWaveform: .sawtooth,
            filterRouted: true,
            filterProgram: SIDFilterProgram(start: SIDFilterSetting(cutoff: 900, resonance: 8, mode: [.lowPass]))
        )
        let sampleVoice = SIDVoiceLayout.sampleVoiceChannel
        let root = Note(.c, octave: 4)
        let cut = { (call: UInt8) in EffectCommand(code: "E", argument: 0xc0 | call) }
        var pattern = Pattern(id: 0, name: "Sample Voice", rowCount: 16, channelCount: SIDVoiceLayout.channelCount)
        pattern.rows[0].cells[sampleVoice] = PatternCell(note: root, instrument: 2)
        pattern.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        // A hard restart while the sample plays: its values stretch the gap.
        pattern.rows[1].cells[0] = PatternCell(note: Note(.e, octave: 4))
        // The fastest note, and a filter mode that reaches the chip with it.
        pattern.rows[2].cells[sampleVoice] = PatternCell(note: Note(midiNote: root.midiNote + SIDSampleVoice.semitonesAboveRoot))
        pattern.rows[2].cells[1] = PatternCell(note: Note(.c, octave: 2), instrument: 1)
        pattern.rows[3].cells[0] = PatternCell(note: Note(.g, octave: 4))
        pattern.rows[3].cells[2] = PatternCell(note: Note(.g, octave: 3), instrument: 0)
        pattern.rows[4].cells[sampleVoice] = PatternCell(note: root, instrument: 3)
        // A new note takes over a sample that still plays.
        pattern.rows[5].cells[sampleVoice] = PatternCell(note: Note(midiNote: root.midiNote - 12))
        pattern.rows[6].cells[sampleVoice] = PatternCell(effect: noteOff)
        pattern.rows[7].cells[sampleVoice] = PatternCell(note: root, instrument: 4)
        pattern.rows[8].cells[sampleVoice] = PatternCell(note: root, instrument: 2, effect: cut(3))
        // Cut on the row's first call: the sample does not start.
        pattern.rows[9].cells[sampleVoice] = PatternCell(note: root, effect: cut(0))
        // The longest period the voice has.
        pattern.rows[10].cells[sampleVoice] = PatternCell(note: Note(midiNote: root.midiNote - 36), instrument: 3)
        pattern.rows[11].cells[1] = PatternCell(note: Note(.c, octave: 3), instrument: 0)
        pattern.rows[12].cells[sampleVoice] = PatternCell(note: root, instrument: 2)
        pattern.rows[13].cells[sampleVoice] = PatternCell(note: Note(midiNote: root.midiNote + 1), instrument: 3)
        pattern.rows[14].cells[sampleVoice] = PatternCell(effect: noteOff)
        // The pattern wraps with this one still playing.
        pattern.rows[15].cells[sampleVoice] = PatternCell(note: Note(midiNote: root.midiNote - 5), instrument: 2)
        return fixture(
            id: "sid-parity-sample-voice",
            title: "SID Parity Sample Voice",
            purpose: "Samples that play through, loop, are cut and take over from one another, across the note range and under a hard restart.",
            speed: 4,
            patterns: [pattern],
            instruments: [
                .sid(lead),
                .sid(filtered),
                sample("Thump", frames: thump),
                sample("Tone", frames: tone, loop: SampleLoop(startFrame: 32, endFrame: 96)),
                sample("Tick", frames: tick),
            ]
        )
    }
}
