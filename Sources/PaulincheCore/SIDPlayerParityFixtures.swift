public struct SIDPlayerParityFixture: Equatable, Sendable {
    public var id: String
    public var title: String
    public var purpose: String
    public var song: PaulincheSong
}

/// Small deterministic SID songs for host/6510 parity. Each one isolates a
/// part of the player contract, so a mismatch names the part that broke.
public enum SIDPlayerParityFixtures {
    public static func all() -> [SIDPlayerParityFixture] {
        [
            noteAndRelease(),
            hardRestartVoices(),
            modulation(),
            transport(),
            groove(),
            rowEffects(),
            pitchEffects(),
            sampleVoice(),
        ]
    }

    private static func noteAndRelease() -> SIDPlayerParityFixture {
        let lead = SIDInstrument(
            name: "Click Lead",
            sequence: SIDStepSequence(
                steps: [
                    SIDStepSequence.Step(waveform: .noise),
                    SIDStepSequence.Step(waveform: .pulse, pitch: .relative(semitones: 12)),
                    SIDStepSequence.Step(waveform: .pulse),
                ],
                callsPerStep: 2
            )
        )
        var pattern = Pattern(id: 0, name: "Note And Release", rowCount: 8, channelCount: SIDVoiceLayout.channelCount)
        pattern.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        pattern.rows[4].cells[0] = PatternCell(effect: noteOff)
        // The second note has no instrument column and plays with the first one's.
        pattern.rows[6].cells[0] = PatternCell(note: Note(.g, octave: 3))
        return fixture(
            id: "sid-parity-note-release",
            title: "SID Parity Note And Release",
            purpose: "One note, one waveform sequence and one release without hard restart.",
            speed: 3,
            patterns: [pattern],
            instruments: [.sid(lead)],
            settings: SIDSongSettings(hardRestart: .off)
        )
    }

    private static func hardRestartVoices() -> SIDPlayerParityFixture {
        let instruments = [
            SIDInstrument(name: "Pulse", baseWaveform: .pulse, pulseWidth: 1024),
            SIDInstrument(name: "Saw", adsr: SIDADSR(attack: 2, decay: 4, sustain: 8, release: 6), baseWaveform: .sawtooth),
            SIDInstrument(name: "Triangle", baseWaveform: .triangle),
        ]
        var pattern = Pattern(id: 0, name: "Hard Restart", rowCount: 8, channelCount: SIDVoiceLayout.channelCount)
        // Every combination of voices that can trigger in one call.
        let combinations: [[Int]] = [[0], [1], [2], [0, 1], [0, 2], [1, 2], [0, 1, 2], []]
        for (row, voices) in combinations.enumerated() {
            for voice in voices {
                pattern.rows[row].cells[voice] = PatternCell(note: Note(midiNote: 48 + row + voice * 7), instrument: voice)
            }
        }
        return fixture(
            id: "sid-parity-hard-restart",
            title: "SID Parity Hard Restart",
            purpose: "The reset group, the 300-cycle gap and the canonical group for every combination of triggered voices.",
            speed: 2,
            patterns: [pattern],
            instruments: instruments.map(Instrument.sid)
        )
    }

    private static func modulation() -> SIDPlayerParityFixture {
        let arpeggio = SIDInstrument(
            name: "Swept Arpeggio",
            pulseWidth: 2048,
            pulseWidthProgram: SIDPulseWidthProgram(minimum: 50, maximum: 2100, speed: 255),
            vibrato: SIDVibrato(delayCalls: 4, halfPeriodCalls: 8, step: 24),
            sequence: SIDStepSequence(
                steps: [
                    SIDStepSequence.Step(waveform: .pulse),
                    SIDStepSequence.Step(waveform: .pulse, pitch: .relative(semitones: 12)),
                    SIDStepSequence.Step(waveform: .pulse, pitch: .relative(semitones: 7)),
                ],
                loopStart: 0,
                callsPerStep: 2
            )
        )
        let filterBass = SIDInstrument(
            name: "Opening Bass",
            baseWaveform: .sawtooth,
            filterRouted: true,
            filterProgram: SIDFilterProgram(
                start: SIDFilterSetting(cutoff: 200, resonance: 12, mode: .lowPass),
                sweep: SIDFilterProgram.Sweep(target: 1800, speed: 37)
            )
        )
        let drum = SIDInstrument(
            name: "Drum",
            adsr: SIDADSR(attack: 0, decay: 6, sustain: 0, release: 6),
            sequence: SIDStepSequence(steps: [
                SIDStepSequence.Step(waveform: .noise, pitch: .absolute(midiNote: 90)),
                SIDStepSequence.Step(waveform: .triangle, pitch: .absolute(midiNote: 50)),
                SIDStepSequence.Step(waveform: .triangle, pitch: .absolute(midiNote: 45)),
                SIDStepSequence.Step(waveform: .triangle, gate: false, pitch: .absolute(midiNote: 40)),
            ])
        )
        // Deep enough to leave the frequency table at both ends of the range.
        let edge = SIDInstrument(
            name: "Edge Vibrato",
            baseWaveform: .triangle,
            vibrato: SIDVibrato(delayCalls: 0, halfPeriodCalls: 4, step: 255)
        )
        let closingBass = SIDInstrument(
            name: "Closing Bass",
            baseWaveform: .sawtooth,
            filterRouted: true,
            filterProgram: SIDFilterProgram(
                start: SIDFilterSetting(cutoff: 1500, resonance: 4, mode: [.lowPass, .bandPass]),
                sweep: SIDFilterProgram.Sweep(target: 100, speed: 255)
            )
        )

        var pattern = Pattern(id: 0, name: "Modulation", rowCount: 32, channelCount: SIDVoiceLayout.channelCount)
        pattern.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        pattern.rows[0].cells[1] = PatternCell(note: Note(.c, octave: 2), instrument: 1)
        pattern.rows[4].cells[2] = PatternCell(note: Note(.c, octave: 3), instrument: 2)
        pattern.rows[8].cells[0] = PatternCell(note: Note(midiNote: 106), instrument: 3)
        pattern.rows[8].cells[1] = PatternCell(effect: noteOff)
        pattern.rows[12].cells[0] = PatternCell(note: Note(midiNote: 0), instrument: 3)
        pattern.rows[14].cells[2] = PatternCell(note: Note(.c, octave: 3))
        pattern.rows[16].cells[1] = PatternCell(note: Note(.e, octave: 2), instrument: 4)
        pattern.rows[20].cells[0] = PatternCell(note: Note(.g, octave: 3), instrument: 0)
        // A note without a filter program on the owning voice ends the ownership.
        pattern.rows[26].cells[1] = PatternCell(note: Note(.a, octave: 2), instrument: 0)
        pattern.rows[29].cells[0] = PatternCell(effect: noteOff)
        return fixture(
            id: "sid-parity-modulation",
            title: "SID Parity Modulation",
            purpose: "Pulse sweep, vibrato, filter sweeps and ownership, absolute steps, and pitch clamping at both ends.",
            speed: 4,
            patterns: [pattern],
            instruments: [arpeggio, filterBass, drum, edge, closingBass].map(Instrument.sid),
            settings: SIDSongSettings(idleFilter: SIDFilterSetting(cutoff: 777, resonance: 3, mode: .highPass))
        )
    }

    private static func transport() -> SIDPlayerParityFixture {
        let lead = SIDInstrument(name: "Lead", baseWaveform: .sawtooth)
        var first = Pattern(id: 0, name: "Repeated", rowCount: 4, channelCount: SIDVoiceLayout.channelCount)
        first.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        first.rows[2].cells[1] = PatternCell(note: Note(.e, octave: 4), instrument: 0, effect: EffectCommand(code: "F", argument: 2))
        var second = Pattern(id: 1, name: "Broken", rowCount: 8, channelCount: SIDVoiceLayout.channelCount)
        second.rows[0].cells[2] = PatternCell(note: Note(.g, octave: 4), instrument: 0)
        second.rows[3].cells[0] = PatternCell(note: Note(.d, octave: 4), effect: EffectCommand(code: "D", argument: 0x02))
        var third = Pattern(id: 2, name: "Jumping", rowCount: 6, channelCount: SIDVoiceLayout.channelCount)
        third.rows[2].cells[0] = PatternCell(note: Note(.a, octave: 3), effect: EffectCommand(code: "F", argument: 3))
        // Jump and break on one row: the break names the row of the jump target.
        third.rows[4].cells[0] = PatternCell(effect: EffectCommand(code: "B", argument: 1))
        third.rows[4].cells[1] = PatternCell(note: Note(.b, octave: 3), effect: EffectCommand(code: "D", argument: 0x05))
        return fixture(
            id: "sid-parity-transport",
            title: "SID Parity Transport",
            purpose: "Order repeats, speed changes, pattern break, and a position jump combined with a break.",
            speed: 4,
            orders: [
                OrderEntry(patternID: 0, repeatCount: 2),
                OrderEntry(patternID: 1),
                OrderEntry(patternID: 2),
            ],
            patterns: [first, second, third],
            instruments: [.sid(lead)]
        )
    }

    private static func groove() -> SIDPlayerParityFixture {
        let lead = SIDInstrument(name: "Lead", baseWaveform: .triangle)
        let sample = SampleInstrument(
            name: "Tick",
            metadata: SampleMetadata(frameCount: 4, sampleRate: 8_000, channelCount: 1),
            frames: [0.5, -0.5, 0.25, -0.25]
        )
        // Five rows against a three-step groove: the groove position runs
        // across the pattern wrap.
        var pattern = Pattern(id: 0, name: "Groove", rowCount: 5, channelCount: SIDVoiceLayout.channelCount)
        for row in 0..<5 {
            pattern.rows[row].cells[0] = PatternCell(note: Note(midiNote: 60 + row * 2), instrument: 0)
        }
        // A note on a voice that never selected an instrument is dropped.
        pattern.rows[1].cells[1] = PatternCell(note: Note(.c, octave: 5))
        pattern.rows[2].cells[SIDVoiceLayout.sampleVoiceChannel] = PatternCell(note: Note(.c, octave: 4), instrument: 1)
        pattern.rows[3].cells[SIDVoiceLayout.sampleVoiceChannel] = PatternCell(effect: noteOff)
        return fixture(
            id: "sid-parity-groove",
            title: "SID Parity Groove",
            purpose: "Groove row lengths across the song wrap, a dropped note, and a sample of two values.",
            speed: 6,
            groove: [3, 1, 2],
            patterns: [pattern],
            instruments: [.sid(lead), .sample(sample)]
        )
    }

    static var noteOff: EffectCommand {
        EffectCommand(code: EffectCommand.nativeNoteOffCode)
    }

    static func fixture(
        id: String,
        title: String,
        purpose: String,
        speed: Int,
        groove: [Int] = [],
        orders: [OrderEntry] = [OrderEntry(patternID: 0)],
        patterns: [Pattern],
        instruments: [Instrument],
        settings: SIDSongSettings = SIDSongSettings()
    ) -> SIDPlayerParityFixture {
        SIDPlayerParityFixture(
            id: id,
            title: title,
            purpose: purpose,
            song: PaulincheSong(
                title: title,
                speed: speed,
                groove: groove,
                orders: orders,
                patterns: patterns,
                instruments: instruments,
                soundTarget: .commodoreSID,
                sidSettings: settings
            )
        )
    }
}
