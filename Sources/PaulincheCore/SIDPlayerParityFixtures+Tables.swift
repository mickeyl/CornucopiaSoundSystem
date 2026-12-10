extension SIDPlayerParityFixtures {
    /// Every kind of table row and both ways a trigger can meet a running
    /// table, so each conditionally assembled part of the player is in the
    /// program that VICE runs.
    static func tables() -> SIDPlayerParityFixture {
        // Starts close to the top so the first segment wraps the width.
        let freePulse = SIDInstrument(
            name: "Free Pulse",
            pulseWidth: 3900,
            pulseTable: SIDPulseTable(
                segments: [
                    .move(delta: 80, calls: 4),
                    .set(512),
                    .move(delta: 0, calls: 2),
                    .move(delta: -40, calls: 3),
                ],
                loopStart: 1,
                continuesAcrossNotes: true
            )
        )
        let endingPulse = SIDInstrument(
            name: "Ending Pulse",
            pulseWidth: 1000,
            pulseTable: SIDPulseTable(segments: [
                .move(delta: 100, calls: 2),
                .set(3000),
                .move(delta: -7, calls: 5),
            ])
        )
        // The last segment leaves the cutoff's eleven bits at the top.
        let talkingFilter = SIDInstrument(
            name: "Talking Filter",
            baseWaveform: .sawtooth,
            filterRouted: true,
            filterProgram: SIDFilterProgram(
                start: SIDFilterSetting(cutoff: 300, resonance: 8, mode: .lowPass),
                table: SIDFilterTable(
                    segments: [
                        .move(delta: 50, calls: 3),
                        .set(SIDFilterSetting(cutoff: 1200, resonance: 15, mode: .bandPass)),
                        .move(delta: -30, calls: 4),
                        .set(SIDFilterSetting(cutoff: 2040, resonance: 2, mode: .highPass)),
                        .move(delta: 5, calls: 4),
                    ],
                    loopStart: 1,
                    continuesAcrossNotes: true
                )
            )
        )
        let closingFilter = SIDInstrument(
            name: "Closing Filter",
            baseWaveform: .triangle,
            filterRouted: true,
            filterProgram: SIDFilterProgram(
                start: SIDFilterSetting(cutoff: 800, resonance: 1, mode: [.lowPass, .highPass]),
                table: SIDFilterTable(segments: [.move(delta: -100, calls: 2)])
            )
        )
        let testDrum = SIDInstrument(
            name: "Test Drum",
            adsr: SIDADSR(attack: 0, decay: 5, sustain: 0, release: 5),
            sequence: SIDStepSequence(
                steps: [
                    SIDStepSequence.Step(waveform: .noise, test: true, pitch: .absolute(midiNote: 84)),
                    SIDStepSequence.Step(waveform: .noise, pitch: .absolute(midiNote: 84)),
                    SIDStepSequence.Step(waveform: .pulse, gate: false, test: true),
                    SIDStepSequence.Step(waveform: .pulse, gate: false),
                ],
                loopStart: 2
            )
        )

        var pattern = Pattern(id: 0, name: "Tables", rowCount: 28, channelCount: SIDVoiceLayout.channelCount)
        pattern.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        pattern.rows[0].cells[1] = PatternCell(note: Note(.c, octave: 2), instrument: 2)
        // The same instrument again: width and table place stay.
        pattern.rows[2].cells[0] = PatternCell(note: Note(.e, octave: 4), instrument: 0)
        // The filter program moves to another voice and keeps its place.
        pattern.rows[3].cells[2] = PatternCell(note: Note(.g, octave: 2), instrument: 2)
        pattern.rows[5].cells[0] = PatternCell(note: Note(.g, octave: 4))
        pattern.rows[6].cells[0] = PatternCell(note: Note(.c, octave: 5), instrument: 1)
        pattern.rows[6].cells[2] = PatternCell(effect: noteOff)
        // After another instrument the table starts over.
        pattern.rows[9].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        pattern.rows[10].cells[1] = PatternCell(note: Note(.c, octave: 3), instrument: 3)
        // Another program ran on the filter in between: nothing to keep.
        pattern.rows[13].cells[2] = PatternCell(note: Note(.d, octave: 2), instrument: 2)
        pattern.rows[14].cells[0] = PatternCell(effect: noteOff)
        pattern.rows[15].cells[0] = PatternCell(note: Note(.a, octave: 3), instrument: 0)
        // A note without a filter program on the owning voice lets the
        // filter go; the table rests until its instrument claims it again.
        pattern.rows[17].cells[2] = PatternCell(note: Note(.f, octave: 3), instrument: 1)
        pattern.rows[18].cells[1] = PatternCell(note: Note(.c, octave: 6), instrument: 4)
        pattern.rows[20].cells[2] = PatternCell(note: Note(.e, octave: 2), instrument: 2)
        // Three carried and fresh triggers in one call.
        pattern.rows[23].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        pattern.rows[23].cells[1] = PatternCell(note: Note(.g, octave: 2), instrument: 2)
        pattern.rows[23].cells[2] = PatternCell(note: Note(.c, octave: 5), instrument: 1)
        pattern.rows[25].cells[1] = PatternCell(note: Note(.c, octave: 6), instrument: 4)
        pattern.rows[26].cells[0] = PatternCell(effect: noteOff)
        return fixture(
            id: "sid-parity-tables",
            title: "SID Parity Tables",
            purpose: "Pulse and filter tables with set, move, hold, loop, end and wrap, tables kept across notes and voices, and the test bit.",
            speed: 3,
            patterns: [pattern],
            instruments: [freePulse, endingPulse, talkingFilter, closingFilter, testDrum].map(Instrument.sid)
        )
    }
}
