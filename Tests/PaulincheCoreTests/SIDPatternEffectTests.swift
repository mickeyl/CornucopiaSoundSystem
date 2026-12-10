import XCTest
@testable import PaulincheCore

/// What the pattern effects of player contract v1 do, read from the frequency
/// and control registers the kernel writes. That the 6510 player does the
/// same is the parity fixtures' part.
final class SIDPatternEffectTests: XCTestCase {
    private let lead = SIDInstrument(name: "Lead", baseWaveform: .sawtooth)
    private let speed = 4

    private func song(_ cells: [(row: Int, voice: Int, cell: PatternCell)]) -> PaulincheSong {
        var song = SIDSongFixture.song(instruments: [.sid(lead), SIDSongFixture.sample], speed: speed)
        for entry in cells {
            song.patterns[0].rows[entry.row].cells[entry.voice] = entry.cell
        }
        return song
    }

    private func effect(_ code: String, _ argument: UInt8 = 0) -> EffectCommand {
        EffectCommand(code: code, argument: argument)
    }

    private struct Trace {
        var program: SIDCompiledProgram
        var calls: [SIDReferenceCall]

        func frequency(_ voice: Int, call: Int) -> UInt16 {
            let low = calls[call].writes.last { Int($0.register) == voice * 7 }?.value ?? 0
            let high = calls[call].writes.last { Int($0.register) == voice * 7 + 1 }?.value ?? 0
            return UInt16(low) | UInt16(high) << 8
        }

        func control(_ voice: Int, call: Int) -> UInt8 {
            calls[call].writes.last { Int($0.register) == voice * 7 + 4 }?.value ?? 0
        }

        func expected(pitch: Int) -> UInt16 {
            program.frequencyTable.frequency(forPitch: pitch)
        }

        func isTriggered(_ voice: Int, call: Int) -> Bool {
            calls[call].transport.triggeredVoices & (1 << UInt8(voice)) != 0
        }
    }

    private func trace(_ song: PaulincheSong, rows: Int) throws -> Trace {
        let compilation = SIDProgramCompiler.compile(song: song)
        let program = try XCTUnwrap(compilation.program, "\(compilation.errors)")
        return Trace(program: program, calls: SIDPlaybackReferencePlayer.trace(program: program, calls: rows * speed).calls)
    }

    private let c4 = SIDFrequencyTable.pitch(midiNote: 60)

    // MARK: Slides

    func testSlidesMoveASixteenthOfASemitonePerArgumentStepAfterTheFirstCall() throws {
        let trace = try trace(song([
            (0, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0)),
            (1, 0, PatternCell(effect: effect("1", 0x03))),
            (2, 0, PatternCell(effect: effect("2", 0x10))),
        ]), rows: 4)

        let risen = (0..<speed).map { trace.frequency(0, call: speed + $0) }
        XCTAssertEqual(risen, [0, 48, 96, 144].map { trace.expected(pitch: c4 + $0) })
        let fallen = (0..<speed).map { trace.frequency(0, call: 2 * speed + $0) }
        XCTAssertEqual(fallen, [144, -112, -368, -624].map { trace.expected(pitch: c4 + $0) })
        // The pitch stays where the slide left it.
        XCTAssertEqual(trace.frequency(0, call: 3 * speed), trace.expected(pitch: c4 - 624))
        XCTAssertFalse(trace.isTriggered(0, call: speed))
    }

    func testSlidesStopAtTheEndsOfTheFrequencyTableAndTurnAtOnce() throws {
        let trace = try trace(song([
            (0, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0)),
            (1, 0, PatternCell(effect: effect("1", 0xFF))),
            (2, 0, PatternCell(effect: effect("1", 0xFF))),
            (3, 0, PatternCell(effect: effect("2", 0x01))),
            (4, 0, PatternCell(effect: effect("2", 0xFF))),
            (5, 0, PatternCell(effect: effect("2", 0xFF))),
            (6, 0, PatternCell(effect: effect("2", 0xFF))),
            (7, 0, PatternCell(effect: effect("1", 0x01))),
        ]), rows: 8)
        let top = trace.program.frequencyTable.maximumPitch

        XCTAssertEqual(trace.frequency(0, call: 3 * speed - 1), trace.expected(pitch: top))
        // No hidden overshoot: the first step down is heard.
        XCTAssertEqual(trace.frequency(0, call: 3 * speed + 1), trace.expected(pitch: top - 16))
        XCTAssertEqual(trace.frequency(0, call: 7 * speed - 1), trace.expected(pitch: 0))
        XCTAssertEqual(trace.frequency(0, call: 7 * speed + 1), trace.expected(pitch: 16))
    }

    // MARK: Portamento and legato

    func testPortamentoGlidesToTheNoteWithoutATriggerAndRestsThere() throws {
        let g4 = SIDFrequencyTable.pitch(midiNote: 67)
        let trace = try trace(song([
            (0, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0)),
            (1, 0, PatternCell(note: Note(.g, octave: 4), effect: effect("3", 0x20))),
            (2, 0, PatternCell(effect: effect("3"))),
            (3, 0, PatternCell(note: Note(.c, octave: 4), effect: effect("3", 0xFF))),
        ]), rows: 4)

        XCTAssertFalse(trace.isTriggered(0, call: speed))
        XCTAssertEqual(
            (0..<speed).map { trace.frequency(0, call: speed + $0) },
            [0, 512, 1024, 1536].map { trace.expected(pitch: c4 + $0) }
        )
        // 256 units are left; the remembered rate of 512 stops on the note.
        XCTAssertEqual(trace.frequency(0, call: 2 * speed), trace.expected(pitch: c4 + 1536))
        XCTAssertEqual(trace.frequency(0, call: 2 * speed + 1), trace.expected(pitch: g4))
        XCTAssertEqual(trace.frequency(0, call: 3 * speed - 1), trace.expected(pitch: g4))
        XCTAssertEqual(trace.frequency(0, call: 3 * speed + 1), trace.expected(pitch: c4))
    }

    func testPortamentoAndLegatoOnAVoiceThatNeverPlayedTrigger() throws {
        let trace = try trace(song([
            (0, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0, effect: effect("3", 0x10))),
            (0, 1, PatternCell(note: Note(.e, octave: 4), instrument: 0, effect: .legato())),
        ]), rows: 1)

        XCTAssertTrue(trace.isTriggered(0, call: 0))
        XCTAssertTrue(trace.isTriggered(1, call: 0))
        XCTAssertEqual(trace.frequency(0, call: 1), trace.expected(pitch: c4))
    }

    func testLegatoTakesTheNoteOverAndKeepsGateAndSequenceRunning() throws {
        var stepped = lead
        stepped.sequence = SIDStepSequence(steps: [
            SIDStepSequence.Step(waveform: .noise),
            SIDStepSequence.Step(waveform: .pulse),
        ], callsPerStep: 6)
        var song = song([
            (0, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0)),
            (1, 0, PatternCell(note: Note(.e, octave: 4), effect: .legato())),
        ])
        song.instruments[0] = .sid(stepped)
        let trace = try trace(song, rows: 2)

        XCTAssertFalse(trace.isTriggered(0, call: speed))
        XCTAssertEqual(trace.frequency(0, call: speed), trace.expected(pitch: SIDFrequencyTable.pitch(midiNote: 64)))
        // Still on the first step, which a trigger would have restarted.
        XCTAssertEqual(trace.control(0, call: speed + 1), 0x81)
        XCTAssertEqual(trace.control(0, call: speed + 2), 0x41)
    }

    // MARK: Arpeggio and vibrato

    func testArpeggioCyclesNoteHighAndLowNibbleFromEachRowsStart() throws {
        let trace = try trace(song([
            (0, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0, effect: effect("0", 0x47))),
            (1, 0, PatternCell(effect: effect("0", 0x47))),
        ]), rows: 3)

        let semitones = (0..<3 * speed).map { call in
            [0, 4, 7].first { trace.frequency(0, call: call) == trace.expected(pitch: c4 + $0 * 256) }
        }
        XCTAssertEqual(semitones, [0, 4, 7, 0, 0, 4, 7, 0, 0, 0, 0, 0])
    }

    func testVibratoSwingsOnATriangleAndLeavesNoOffsetBehind() throws {
        let trace = try trace(song([
            (0, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0)),
            (1, 0, PatternCell(effect: effect("4", 0x82))),
            // No speed: the 8 is remembered. Depth 1.
            (2, 0, PatternCell(effect: effect("4", 0x01))),
        ]), rows: 4)

        // Speed 8 walks the 64 phases in steps of 8: 8, 16, 24, then 32, 40, 48.
        XCTAssertEqual(
            (0..<speed).map { trace.frequency(0, call: speed + $0) },
            [0, 8, 16, 8].map { trace.expected(pitch: c4 + $0 * 2 * 2) }
        )
        // The row's first call rests: it still holds the offset of the
        // deeper vibrato before it.
        XCTAssertEqual(trace.frequency(0, call: 2 * speed), trace.expected(pitch: c4 + 8 * 2 * 2))
        XCTAssertEqual(
            (1..<speed).map { trace.frequency(0, call: 2 * speed + $0) },
            [0, -8, -16].map { trace.expected(pitch: c4 + $0 * 1 * 2) }
        )
        XCTAssertEqual(trace.frequency(0, call: 3 * speed), trace.expected(pitch: c4))
    }

    func testTheVibratoTriangleIsSymmetricAndClosed() {
        let positions = (0..<SIDEffectScale.vibratoPhases).map(SIDEffectScale.vibratoTriangle)
        XCTAssertEqual(positions.max(), 16)
        XCTAssertEqual(positions.min(), -16)
        XCTAssertEqual(positions.reduce(0, +), 0)
        XCTAssertEqual(positions[0], 0)
        XCTAssertEqual(positions[32], 0)
        for index in positions.indices {
            let next = positions[(index + 1) % positions.count]
            XCTAssertEqual(abs(next - positions[index]), 1)
        }
    }

    // MARK: Cut and delay

    func testNoteCutShutsTheGateOnItsCall() throws {
        let trace = try trace(song([
            (0, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0, effect: .noteCut(tick: 2))),
        ]), rows: 1)

        XCTAssertEqual((0..<speed).map { trace.control(0, call: $0) }, [0x21, 0x21, 0x20, 0x20])
    }

    func testNoteDelayTriggersOnItsCallWithHardRestart() throws {
        let trace = try trace(song([
            (0, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0, effect: effect("E", 0xD2))),
        ]), rows: 1)

        XCTAssertEqual((0..<speed).map { trace.isTriggered(0, call: $0) }, [false, false, true, false])
        XCTAssertEqual(trace.control(0, call: 1), 0)
        XCTAssertEqual(trace.calls[2].writes[3].delayCyclesBefore, UInt16(SIDHardRestartMode.short300GapCycles))
        XCTAssertEqual(trace.control(0, call: 2), 0x21)
    }

    func testANoteDelayedBeyondItsRowNeverPlays() throws {
        let trace = try trace(song([
            (0, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0, effect: effect("E", 0xD4))),
        ]), rows: 2)

        XCTAssertTrue(trace.calls.allSatisfy { $0.transport.triggeredVoices == 0 })
    }

    // MARK: Compiler

    func testEffectsCompileToTheirOpcodes() throws {
        let program = try trace(song([
            (0, 0, PatternCell(effect: effect("0", 0x37))),
            (1, 0, PatternCell(effect: effect("1", 0x02))),
            (2, 0, PatternCell(effect: effect("2", 0x02))),
            (3, 0, PatternCell(effect: effect("3"))),
            (4, 0, PatternCell(effect: effect("4", 0x44))),
            (5, 0, PatternCell(effect: .noteCut(tick: 3))),
            (6, 0, PatternCell(note: Note(.c, octave: 4), instrument: 0, effect: effect("E", 0xD3))),
            (7, 0, PatternCell(note: Note(.c, octave: 4), effect: .legato())),
            // Effects that do nothing compile to nothing.
            (8, 0, PatternCell(effect: effect("0"))),
            (9, 0, PatternCell(effect: effect("1"))),
            (10, 0, PatternCell(note: Note(.c, octave: 4), effect: effect("E", 0xD0))),
            (11, 0, PatternCell(effect: effect("E", 0xD3))),
        ]), rows: 1).program

        let cells = (0..<12).map { program.patterns[0].cell(row: $0, channel: 0) }
        XCTAssertEqual(cells.map(\.effect), [
            .arpeggio, .slideUp, .slideDown, .portamento, .vibrato, .noteCut, .noteDelay, .legato,
            .none, .none, .none, .none,
        ])
        XCTAssertEqual(cells.prefix(7).map(\.argument), [0x37, 0x02, 0x02, 0x00, 0x44, 0x03, 0x03])
    }

    func testTheSampleVoiceAndOtherExtendedCommandsRefuseVoiceEffects() {
        let song = song([
            (0, SIDVoiceLayout.sampleVoiceChannel, PatternCell(note: Note(.c, octave: 4), instrument: 1, effect: effect("1", 0x10))),
            (1, 0, PatternCell(effect: effect("E", 0x93))),
        ])

        let kinds = SIDProgramCompiler.compile(song: song).errors.map(\.kind)

        XCTAssertTrue(kinds.contains(.unsupportedEffect(code: "1", argument: 0x10)))
        XCTAssertTrue(kinds.contains(.unsupportedEffect(code: "E", argument: 0x93)))
    }
}
