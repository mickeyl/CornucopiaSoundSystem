import XCTest
@testable import PaulincheCore

final class SIDProgramCompilerTests: XCTestCase {
    func testCompilesInstrumentsIntoRegisterValues() throws {
        let lead = SIDInstrument(
            name: "Lead",
            adsr: SIDADSR(attack: 2, decay: 9, sustain: 10, release: 8),
            baseWaveform: .sawtooth,
            pulseWidth: 1_000,
            sequence: SIDStepSequence(
                steps: [
                    SIDStepSequence.Step(waveform: .noise, pitch: .absolute(midiNote: 90)),
                    SIDStepSequence.Step(ring: true, pitch: .relative(semitones: -12)),
                    SIDStepSequence.Step(gate: false, sync: true),
                ],
                loopStart: 1,
                callsPerStep: 3
            )
        )
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: SIDSongFixture.song(instruments: [.sid(lead)])).program)
        let instrument = try XCTUnwrap(program.instruments.first)

        XCTAssertEqual(instrument.attackDecay, 0x29)
        XCTAssertEqual(instrument.sustainRelease, 0xa8)
        XCTAssertEqual(instrument.pulseWidth, 1_000)
        XCTAssertEqual(instrument.steps.map(\.control), [0x81, 0x25, 0x22])
        XCTAssertEqual(instrument.steps.map(\.isAbsolute), [true, false, false])
        XCTAssertEqual(instrument.steps.map(\.pitch), [90, -12, 0])
        XCTAssertEqual(instrument.loopStart, 1)
        XCTAssertEqual(instrument.callsPerStep, 3)
        XCTAssertEqual(program.profile, .c64PAL)
    }

    func testSequenceWithoutLoopHoldsItsLastStep() throws {
        let instrument = SIDInstrument(name: "x", sequence: SIDStepSequence(steps: [.init(), .init(), .init()]))
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: SIDSongFixture.song(instruments: [.sid(instrument)])).program)

        XCTAssertEqual(program.instruments[0].loopStart, 2)
    }

    func testCellsBecomeNumericEvents() throws {
        var song = SIDSongFixture.song(instruments: [.sid(SIDInstrument(name: "Lead")), SIDSongFixture.sample])
        song.patterns[0].rows[0].cells[1] = PatternCell(note: Note(.a, octave: 4), instrument: 0)
        song.patterns[0].rows[1].cells[1] = PatternCell(effect: EffectCommand(code: EffectCommand.nativeNoteOffCode))
        song.patterns[0].rows[2].cells[0] = PatternCell(effect: EffectCommand(code: "D", argument: 0x12))
        song.patterns[0].rows[3].cells[3] = PatternCell(note: Note(.c, octave: 3), instrument: 1)

        let compilation = SIDProgramCompiler.compile(song: song)
        let pattern = try XCTUnwrap(compilation.program?.patterns.first)

        XCTAssertEqual(pattern.cell(row: 0, channel: 1), .init(note: 70, instrument: 1, effect: .none, argument: 0))
        XCTAssertEqual(pattern.cell(row: 1, channel: 1).effect, .noteOff)
        XCTAssertEqual(pattern.cell(row: 2, channel: 0), .init(note: 0, instrument: 0, effect: .patternBreak, argument: 12))
        XCTAssertEqual(pattern.cell(row: 3, channel: 3), .init(note: 49, instrument: 1, effect: .none, argument: 0))
        XCTAssertEqual(compilation.warnings, [])
    }

    func testOnlyArrangedPatternsReachTheProgram() throws {
        var song = SIDSongFixture.song(instruments: [])
        song.patterns = [Pattern(id: 0, rowCount: 16), Pattern(id: 5, rowCount: 32), Pattern(id: 9, rowCount: 16)]
        song.orders = [OrderEntry(patternID: 5, repeatCount: 3), OrderEntry(patternID: 0), OrderEntry(patternID: 5)]

        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)

        XCTAssertEqual(program.patterns.map(\.sourcePatternID), [5, 0])
        XCTAssertEqual(program.orders, [.init(pattern: 0, repeatCount: 3), .init(pattern: 1, repeatCount: 1), .init(pattern: 0, repeatCount: 1)])
    }

    func testRejectsWhatTheChipCannotDo() {
        var song = SIDSongFixture.song(instruments: [
            .sid(SIDInstrument(name: "Lead", sequence: SIDStepSequence(steps: [.init(pitch: .relative(semitones: 24))]))),
            SIDSongFixture.sample,
            .wavetable(WavetableEditor.generatedInstrument(name: "Pulse", waveform: .pulse)),
        ])
        let rows: [(Int, PatternCell)] = [
            (0, PatternCell(note: Note(.c, octave: 4), instrument: 0, volume: 40)),
            (0, PatternCell(effect: EffectCommand(code: "F", argument: 0x7d))),
            (1, PatternCell(effect: EffectCommand(code: "A", argument: 0x04))),
            (2, PatternCell(note: Note(.c, octave: 4), instrument: 1)),
            (3, PatternCell(note: Note(.c, octave: 4), instrument: 0)),
            (0, PatternCell(note: Note(.c, octave: 4), instrument: 7)),
            (1, PatternCell(effect: EffectCommand(code: "B", argument: 4))),
            (2, PatternCell(note: Note(.c, octave: 7), instrument: 0)),
        ]
        for (index, entry) in rows.enumerated() {
            song.patterns[0].rows[index].cells[entry.0] = entry.1
        }

        let compilation = SIDProgramCompiler.compile(song: song)
        let kinds = compilation.errors.map(\.kind)

        XCTAssertNil(compilation.program)
        XCTAssertTrue(kinds.contains(.foreignInstrument(instrumentIndex: 2)))
        XCTAssertTrue(kinds.contains(.volumeColumn))
        XCTAssertTrue(kinds.contains(.tempoEffect(argument: 0x7d)))
        XCTAssertTrue(kinds.contains(.unsupportedEffect(code: "A", argument: 0x04)))
        XCTAssertTrue(kinds.contains(.instrumentOnWrongVoice(instrumentIndex: 1)))
        XCTAssertTrue(kinds.contains(.instrumentOnWrongVoice(instrumentIndex: 0)))
        XCTAssertTrue(kinds.contains(.missingInstrument(reference: 7)))
        XCTAssertTrue(kinds.contains(.jumpBeyondArrangement(order: 4)))
        // C-7 is MIDI 96; the instrument's +24 step would need MIDI 120.
        XCTAssertTrue(kinds.contains(.noteOutOfRange(midiNote: 96)))
        XCTAssertEqual(
            compilation.errors.first { $0.kind == .volumeColumn }?.location,
            SIDCompileIssue.Location(patternID: 0, row: 0, channel: 0)
        )
    }

    func testRejectsOCSSongsAndInstrumentValuesOutsideTheChipRanges() {
        XCTAssertEqual(SIDProgramCompiler.compile(song: PaulincheSong()).errors.map(\.kind), [.notASIDSong])

        var instrument = SIDInstrument(name: "Broken")
        instrument.pulseWidth = 5_000
        instrument.adsr.attack = 16
        instrument.fineTune = 129
        instrument.pulseTable = SIDPulseTable(segments: [.move(delta: 4, calls: 1)])
        instrument.pulseTable?.segments = [.move(delta: 4, calls: 0)]
        instrument.sequence.callsPerStep = 0
        let kinds = SIDProgramCompiler.compile(song: SIDSongFixture.song(instruments: [.sid(instrument)])).errors.map(\.kind)

        XCTAssertEqual(Set(kinds.compactMap { kind -> SIDCompileIssue.InstrumentField? in
            guard case let .instrumentValueOutOfRange(_, field) = kind else { return nil }
            return field
        }), [.adsr, .pulseWidth, .pulseTable, .fineTune, .sequence])
    }

    func testWarnsAboutNoiseCombinationsAndTheQuietSampleVoice() {
        var song = SIDSongFixture.song(
            instruments: [.sid(SIDInstrument(name: "Odd", baseWaveform: [.noise, .pulse])), SIDSongFixture.sample],
            settings: SIDSongSettings(chipModel: .csg8580)
        )
        song.patterns[0].rows[0].cells[3] = PatternCell(note: Note(.c, octave: 4), instrument: 1)

        let compilation = SIDProgramCompiler.compile(song: song)

        XCTAssertNotNil(compilation.program)
        XCTAssertEqual(compilation.warnings.map(\.kind), [
            .noiseCombinedWithWaveform(instrumentIndex: 0, step: 0),
            .sampleVoiceQuietOnChipModel(.csg8580),
        ])
    }
}
