/// Fixtures for the pattern effects of player contract v1.
extension SIDPlayerParityFixtures {
    private static func effect(_ code: String, _ argument: UInt8 = 0) -> EffectCommand {
        EffectCommand(code: code, argument: argument)
    }

    /// Effects that move a trigger or a release inside its row.
    static func rowEffects() -> SIDPlayerParityFixture {
        let lead = SIDInstrument(
            name: "Stepped Lead",
            sequence: SIDStepSequence(
                steps: [
                    SIDStepSequence.Step(waveform: .sawtooth),
                    SIDStepSequence.Step(waveform: .pulse, pitch: .relative(semitones: 7)),
                    SIDStepSequence.Step(waveform: .pulse),
                ],
                loopStart: 1,
                callsPerStep: 3
            )
        )
        let filtered = SIDInstrument(
            name: "Filtered Bass",
            baseWaveform: .sawtooth,
            filterRouted: true,
            filterProgram: SIDFilterProgram(
                start: SIDFilterSetting(cutoff: 900, resonance: 8, mode: [.lowPass]),
                sweep: SIDFilterProgram.Sweep(target: 300, speed: 40)
            )
        )
        var pattern = Pattern(id: 0, name: "Row Effects", rowCount: 12, channelCount: SIDVoiceLayout.channelCount)
        pattern.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        // A tie takes the note over; the sequence and the gate run on.
        pattern.rows[1].cells[0] = PatternCell(note: Note(.e, octave: 4), effect: .legato())
        pattern.rows[2].cells[0] = PatternCell(effect: .noteCut(tick: 2))
        pattern.rows[3].cells[0] = PatternCell(note: Note(.g, octave: 4), effect: effect("E", 0xD2))
        // The row has four calls: this note never plays.
        pattern.rows[4].cells[0] = PatternCell(note: Note(.a, octave: 4), effect: effect("E", 0xD7))
        pattern.rows[5].cells[0] = PatternCell(effect: .noteCut(tick: 0))
        pattern.rows[6].cells[0] = PatternCell(note: Note(.b, octave: 4), effect: .noteCut(tick: 1))
        // A tie onto a released note moves its pitch and leaves the gate shut.
        pattern.rows[7].cells[0] = PatternCell(note: Note(.c, octave: 5), effect: .legato())
        pattern.rows[9].cells[0] = PatternCell(note: Note(.d, octave: 4), effect: effect("E", 0xD1))
        pattern.rows[10].cells[0] = PatternCell(effect: .noteCut(tick: 9))

        // A tie on a voice that never played is a plain trigger.
        pattern.rows[1].cells[1] = PatternCell(note: Note(.d, octave: 3), instrument: 1, effect: .legato())
        // The delayed note claims the filter in the call it triggers in.
        pattern.rows[3].cells[1] = PatternCell(note: Note(.f, octave: 2), effect: effect("E", 0xD1))
        pattern.rows[5].cells[1] = PatternCell(note: Note(.g, octave: 2), instrument: 0, effect: effect("E", 0xD3))
        pattern.rows[6].cells[1] = PatternCell(effect: noteOff)
        pattern.rows[9].cells[1] = PatternCell(note: Note(.a, octave: 2), instrument: 1, effect: effect("E", 0xD1))

        // No instrument yet: the delayed note is dropped when the row starts.
        pattern.rows[2].cells[2] = PatternCell(note: Note(.c, octave: 5), effect: effect("E", 0xD1))
        pattern.rows[3].cells[2] = PatternCell(note: Note(.e, octave: 5), instrument: 0)
        pattern.rows[9].cells[2] = PatternCell(note: Note(.g, octave: 5))
        return fixture(
            id: "sid-parity-row-effects",
            title: "SID Parity Row Effects",
            purpose: "Note delay, note cut and legato: triggers and releases inside a row, with hard restart and filter ownership.",
            speed: 4,
            patterns: [pattern],
            instruments: [.sid(lead), .sid(filtered)]
        )
    }

    /// Effects that move the pitch: slides against both ends of the table,
    /// portamento, arpeggio and vibrato, alone and on top of an instrument
    /// that moves the pitch itself.
    static func pitchEffects() -> SIDPlayerParityFixture {
        let saw = SIDInstrument(
            name: "Octave Saw",
            sequence: SIDStepSequence(
                steps: [
                    SIDStepSequence.Step(waveform: .sawtooth),
                    SIDStepSequence.Step(waveform: .sawtooth, pitch: .relative(semitones: 12)),
                ],
                loopStart: 0,
                callsPerStep: 2
            )
        )
        let wobble = SIDInstrument(
            name: "Wobble",
            baseWaveform: .triangle,
            vibrato: SIDVibrato(delayCalls: 2, halfPeriodCalls: 6, step: 20)
        )
        let drum = SIDInstrument(
            name: "Drum Lead",
            sequence: SIDStepSequence(
                steps: [
                    SIDStepSequence.Step(waveform: .noise, pitch: .absolute(midiNote: 80)),
                    SIDStepSequence.Step(waveform: .pulse),
                ],
                callsPerStep: 1
            )
        )

        var slides = Pattern(id: 0, name: "Slides", rowCount: 10, channelCount: SIDVoiceLayout.channelCount)
        slides.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        slides.rows[1].cells[0] = PatternCell(effect: effect("1", 0x10))
        // Fast enough to run into the top of the table inside the row.
        slides.rows[2].cells[0] = PatternCell(effect: effect("1", 0xFF))
        slides.rows[3].cells[0] = PatternCell(effect: effect("2", 0xFF))
        slides.rows[4].cells[0] = PatternCell(effect: effect("2", 0xFF))
        slides.rows[5].cells[0] = PatternCell(effect: effect("1", 0x03))
        slides.rows[6].cells[0] = PatternCell(note: Note(.d, octave: 3))
        slides.rows[7].cells[0] = PatternCell(effect: effect("2", 0x05))
        slides.rows[8].cells[0] = PatternCell(note: Note(.a, octave: 3), effect: .legato())

        slides.rows[0].cells[1] = PatternCell(note: Note(.c, octave: 3), instrument: 1)
        slides.rows[1].cells[1] = PatternCell(note: Note(.g, octave: 3), effect: effect("3", 0x08))
        slides.rows[2].cells[1] = PatternCell(effect: effect("3"))
        // Without the effect the voice rests between the two notes.
        slides.rows[4].cells[1] = PatternCell(effect: effect("3", 0x40))
        slides.rows[5].cells[1] = PatternCell(note: Note(.c, octave: 2), effect: effect("3", 0xFF))
        slides.rows[6].cells[1] = PatternCell(note: Note(.a, octave: 5), effect: effect("3", 0x21))
        slides.rows[7].cells[1] = PatternCell(effect: effect("3"))
        slides.rows[8].cells[1] = PatternCell(note: Note(.e, octave: 3), effect: effect("3"))

        // A portamento on a voice that never played is a plain trigger.
        slides.rows[0].cells[2] = PatternCell(note: Note(.e, octave: 4), instrument: 2, effect: effect("3", 0x10))
        slides.rows[1].cells[2] = PatternCell(effect: effect("0", 0x47))
        slides.rows[2].cells[2] = PatternCell(effect: effect("0", 0xC0))
        slides.rows[3].cells[2] = PatternCell(effect: effect("4", 0x84))
        slides.rows[4].cells[2] = PatternCell(effect: effect("4"))
        slides.rows[5].cells[2] = PatternCell(effect: effect("4", 0x0F))
        slides.rows[6].cells[2] = PatternCell(effect: effect("4", 0x30))
        // The vibrato ends here and takes its offset with it.
        slides.rows[8].cells[2] = PatternCell(note: Note(.g, octave: 4), effect: effect("4", 0xF1))
        slides.rows[9].cells[2] = PatternCell(effect: effect("0", 0x0C))

        var mixed = Pattern(id: 1, name: "Mixed", rowCount: 6, channelCount: SIDVoiceLayout.channelCount)
        // Effect vibrato on top of the instrument's own.
        mixed.rows[0].cells[1] = PatternCell(note: Note(.c, octave: 4), effect: effect("4", 0x4A))
        mixed.rows[1].cells[1] = PatternCell(effect: effect("4"))
        mixed.rows[2].cells[1] = PatternCell(effect: effect("1", 0x20))
        mixed.rows[3].cells[1] = PatternCell(effect: effect("0", 0x37))
        mixed.rows[4].cells[1] = PatternCell(effect: effect("2", 0x80))
        mixed.rows[0].cells[0] = PatternCell(note: Note(midiNote: 100), effect: effect("0", 0xFF))
        mixed.rows[1].cells[0] = PatternCell(effect: effect("1", 0x80))
        mixed.rows[3].cells[0] = PatternCell(note: Note(midiNote: 2), effect: effect("2", 0x09))
        mixed.rows[4].cells[0] = PatternCell(note: Note(midiNote: 30), effect: effect("3", 0x7F))
        mixed.rows[2].cells[2] = PatternCell(note: Note(.c, octave: 3), instrument: 1, effect: effect("4", 0xFF))
        mixed.rows[3].cells[2] = PatternCell(effect: effect("4"))
        mixed.rows[5].cells[2] = PatternCell(effect: effect("1", 0x01))
        return fixture(
            id: "sid-parity-pitch-effects",
            title: "SID Parity Pitch Effects",
            purpose: "Slides clamped at both ends of the frequency table, portamento in both directions, arpeggio and vibrato with their memories, alone and combined with instrument steps and instrument vibrato.",
            speed: 5,
            orders: [OrderEntry(patternID: 0), OrderEntry(patternID: 1)],
            patterns: [slides, mixed],
            instruments: [.sid(saw), .sid(wobble), .sid(drum)]
        )
    }
}
