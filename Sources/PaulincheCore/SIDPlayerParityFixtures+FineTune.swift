extension SIDPlayerParityFixtures {
    /// Tuned instruments in every place the bend of a voice is touched: a
    /// trigger, the instrument's vibrato, an effect vibrato that runs on
    /// under a new note, slides, portamento, fixed-pitch steps and both
    /// ends of the frequency table.
    static func fineTune() -> SIDPlayerParityFixture {
        let sharp = SIDInstrument(name: "Sharp Saw", baseWaveform: .sawtooth, fineTune: 40)
        let flat = SIDInstrument(
            name: "Flat Wobble",
            baseWaveform: .triangle,
            vibrato: SIDVibrato(delayCalls: 2, halfPeriodCalls: 6, step: 9),
            fineTune: -96
        )
        let plain = SIDInstrument(name: "Plain Pulse")
        let drum = SIDInstrument(
            name: "Tuned Drum",
            adsr: SIDADSR(attack: 0, decay: 6, sustain: 0, release: 6),
            fineTune: SIDInstrument.fineTuneRange.upperBound,
            sequence: SIDStepSequence(
                steps: [
                    SIDStepSequence.Step(waveform: .noise, pitch: .absolute(midiNote: 90)),
                    SIDStepSequence.Step(waveform: .pulse, pitch: .relative(semitones: 12)),
                    SIDStepSequence.Step(waveform: .pulse),
                ],
                callsPerStep: 2
            )
        )
        let lowest = SIDInstrument(
            name: "Lowest",
            baseWaveform: .sawtooth,
            fineTune: SIDInstrument.fineTuneRange.lowerBound
        )

        var pattern = Pattern(id: 0, name: "Fine Tune", rowCount: 24, channelCount: SIDVoiceLayout.channelCount)
        pattern.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        pattern.rows[0].cells[1] = PatternCell(note: Note(.g, octave: 3), instrument: 1)
        pattern.rows[0].cells[2] = PatternCell(note: Note(.c, octave: 3), instrument: 3)
        pattern.rows[1].cells[0] = PatternCell(effect: effect("1", 0x10))
        pattern.rows[2].cells[0] = PatternCell(note: Note(.e, octave: 4), effect: effect("3", 0x20))
        pattern.rows[3].cells[0] = PatternCell(effect: effect("0", 0x47))
        // The untuned instrument has to take the bend back to nothing.
        pattern.rows[4].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 2)
        pattern.rows[4].cells[1] = PatternCell(effect: effect("4", 0x46))
        // The effect vibrato runs on under a note of the other tuned
        // instrument, then ends and leaves the tune behind.
        pattern.rows[5].cells[1] = PatternCell(note: Note(.d, octave: 4), instrument: 0, effect: effect("4"))
        pattern.rows[6].cells[1] = PatternCell(effect: effect("4"))
        pattern.rows[8].cells[1] = PatternCell(note: Note(.a, octave: 3), instrument: 1, effect: effect("4", 0x83))
        pattern.rows[6].cells[0] = PatternCell(note: Note(.g, octave: 4), instrument: 1)
        pattern.rows[8].cells[2] = PatternCell(note: Note(.e, octave: 2), instrument: 3)
        pattern.rows[9].cells[0] = PatternCell(effect: noteOff)
        // Below the table with a flat instrument, above it with a sharp one.
        pattern.rows[10].cells[0] = PatternCell(note: Note(midiNote: 0), instrument: 4)
        pattern.rows[11].cells[0] = PatternCell(effect: effect("2", 0x40))
        pattern.rows[12].cells[2] = PatternCell(
            note: Note(midiNote: SIDStepSequence.Step.absoluteMIDINoteRange.upperBound), instrument: 0
        )
        pattern.rows[13].cells[2] = PatternCell(effect: effect("1", 0x08))
        pattern.rows[14].cells[2] = PatternCell(
            note: Note(midiNote: SIDStepSequence.Step.absoluteMIDINoteRange.upperBound - 12), instrument: 3
        )
        pattern.rows[12].cells[1] = PatternCell(effect: noteOff)
        // Three tuned triggers in one call.
        pattern.rows[16].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        pattern.rows[16].cells[1] = PatternCell(note: Note(.e, octave: 4), instrument: 1)
        pattern.rows[16].cells[2] = PatternCell(note: Note(.g, octave: 4), instrument: 4)
        pattern.rows[18].cells[0] = PatternCell(note: Note(.c, octave: 5), effect: .legato())
        pattern.rows[20].cells[1] = PatternCell(note: Note(.c, octave: 3), effect: effect("3", 0x30))
        pattern.rows[22].cells[2] = PatternCell(effect: noteOff)
        return fixture(
            id: "sid-parity-fine-tune",
            title: "SID Parity Fine Tune",
            purpose: "Instruments tuned off the note, with and without vibrato, under slides, portamento and an effect vibrato, on fixed-pitch steps and at both ends of the frequency table.",
            speed: 4,
            patterns: [pattern],
            instruments: [sharp, flat, plain, drum, lowest].map(Instrument.sid)
        )
    }
}
