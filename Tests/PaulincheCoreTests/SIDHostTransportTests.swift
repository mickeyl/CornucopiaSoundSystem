import XCTest
@testable import PaulincheCore

/// The host monitor's transport on top of the player kernel: where it starts,
/// what range it plays and how it loops. None of it is part of the exported
/// player, whose behaviour the default transport must leave untouched.
final class SIDHostTransportTests: XCTestCase {
    private let lead = SIDInstrument(
        name: "Lead",
        adsr: SIDADSR(attack: 0, decay: 9, sustain: 10, release: 8),
        baseWaveform: .pulse,
        pulseWidth: 0x0800
    )

    private func threeOrderSong() -> PaulincheSong {
        var song = SIDSongFixture.song(instruments: [.sid(lead)], speed: 1)
        song.patterns = [Pattern(id: 0, rowCount: 4), Pattern(id: 1, rowCount: 4), Pattern(id: 2, rowCount: 4)]
        song.orders = [OrderEntry(patternID: 0), OrderEntry(patternID: 1, repeatCount: 2), OrderEntry(patternID: 2)]
        return song
    }

    private func program(_ song: PaulincheSong) throws -> SIDCompiledProgram {
        let compilation = SIDProgramCompiler.compile(song: song)
        return try XCTUnwrap(compilation.program, "\(compilation.errors)")
    }

    private func transports(
        _ program: SIDCompiledProgram,
        hostTransport: SIDHostTransport,
        startRow: Int = 0,
        calls: Int
    ) -> (calls: [SIDCallTransport], kernel: SIDPlayerKernel) {
        var kernel = SIDPlayerKernel(program: program, hostTransport: hostTransport, startRow: startRow)
        var buffer = SIDPlayerCallBuffer()
        var result: [SIDCallTransport] = []
        for _ in 0..<calls where !kernel.isFinished {
            kernel.advancePlayerCall(into: &buffer)
            result.append(buffer.transport)
        }
        return (result, kernel)
    }

    private func positions(_ calls: [SIDCallTransport]) -> [String] {
        calls.map { "\($0.order):\($0.row)" }
    }

    func testDefaultTransportIsThePlayersEndlessArrangement() throws {
        let program = try program(threeOrderSong())
        var plain = SIDPlayerKernel(program: program)
        var explicit = SIDPlayerKernel(program: program, hostTransport: SIDHostTransport())
        var plainCall = SIDPlayerCallBuffer()
        var explicitCall = SIDPlayerCallBuffer()

        for _ in 0..<40 {
            plain.advancePlayerCall(into: &plainCall)
            explicit.advancePlayerCall(into: &explicitCall)
            XCTAssertEqual(plainCall.writes, explicitCall.writes)
            XCTAssertEqual(plainCall.transport, explicitCall.transport)
        }
        XCTAssertFalse(plain.isFinished)
        // Sixteen calls a pass: four rows, twice four rows, four rows.
        XCTAssertEqual(plainCall.transport.pass, 2)
        XCTAssertEqual(plainCall.transport.hostLoops, 2)
    }

    func testWithoutLoopTheSongEndsAfterItsLastOrder() throws {
        let program = try program(threeOrderSong())
        let run = transports(program, hostTransport: SIDHostTransport(loopMode: .off), calls: 100)

        XCTAssertEqual(run.calls.count, 16)
        XCTAssertEqual(positions(run.calls).last, "2:3")
        XCTAssertTrue(run.kernel.isFinished)

        var kernel = run.kernel
        var buffer = SIDPlayerCallBuffer()
        kernel.advancePlayerCall(into: &buffer)
        XCTAssertTrue(buffer.writes.isEmpty)
    }

    func testARangeLoopsOverItsOrdersOnly() throws {
        let program = try program(threeOrderSong())
        let transport = SIDHostTransport(startOrder: 1, endOrderExclusive: 2, loopMode: .arrangement)
        let run = transports(program, hostTransport: transport, calls: 17)

        XCTAssertTrue(run.calls.allSatisfy { $0.order == 1 })
        // The order repeats twice, then the range wraps.
        XCTAssertEqual(run.calls.map(\.hostLoops), Array(repeating: 0, count: 8) + Array(repeating: 1, count: 8) + [2])
        XCTAssertFalse(run.kernel.isFinished)
    }

    func testARangeWithoutLoopEndsAtItsEnd() throws {
        let program = try program(threeOrderSong())
        let transport = SIDHostTransport(startOrder: 0, endOrderExclusive: 1, loopMode: .off)
        let run = transports(program, hostTransport: transport, calls: 100)

        XCTAssertEqual(positions(run.calls), ["0:0", "0:1", "0:2", "0:3"])
        XCTAssertTrue(run.kernel.isFinished)
    }

    func testPatternLoopStaysOnTheOrderAndIgnoresItsRepeats() throws {
        let program = try program(threeOrderSong())
        let run = transports(program, hostTransport: SIDHostTransport(startOrder: 1, loopMode: .pattern), calls: 13)

        XCTAssertTrue(run.calls.allSatisfy { $0.order == 1 })
        XCTAssertEqual(run.calls.map(\.hostLoops), [0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3])
        XCTAssertTrue(run.calls.allSatisfy { $0.pass == 0 })
    }

    func testPatternLoopFollowsAJump() throws {
        var song = threeOrderSong()
        song.patterns[1].rows[1].cells[0] = PatternCell(effect: EffectCommand(code: "B", argument: 2))
        let run = transports(try program(song), hostTransport: SIDHostTransport(startOrder: 1, loopMode: .pattern), calls: 8)

        XCTAssertEqual(positions(run.calls), ["1:0", "1:1", "2:0", "2:1", "2:2", "2:3", "2:0", "2:1"])
    }

    func testTheRangeMayChangeWhileTheSongPlays() throws {
        let program = try program(threeOrderSong())
        var kernel = SIDPlayerKernel(program: program, hostTransport: SIDHostTransport(loopMode: .arrangement))
        var buffer = SIDPlayerCallBuffer()
        var seen: [String] = []
        for call in 0..<10 {
            if call == 2 { kernel.hostTransport = SIDHostTransport(startOrder: 0, endOrderExclusive: 1, loopMode: .arrangement) }
            kernel.advancePlayerCall(into: &buffer)
            seen.append("\(buffer.transport.order):\(buffer.transport.row)")
        }

        XCTAssertEqual(seen, ["0:0", "0:1", "0:2", "0:3", "0:0", "0:1", "0:2", "0:3", "0:0", "0:1"])
    }

    func testAStartInsideAPatternRecallsInstrumentsAndGroovePhase() throws {
        var song = SIDSongFixture.song(instruments: [.sid(lead)], speed: 6, groove: [7, 5])
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        song.patterns[0].rows[3].cells[0] = PatternCell(note: Note(.e, octave: 4))
        let program = try program(song)

        let run = transports(program, hostTransport: SIDHostTransport(loopMode: .off), startRow: 3, calls: 1)

        XCTAssertEqual(run.calls[0].row, 3)
        XCTAssertEqual(run.calls[0].triggeredVoices, 0b001)
        XCTAssertEqual(run.calls[0].droppedTriggers, 0)
        // Row 3 is an odd row of the stream, so it takes the groove's 5.
        XCTAssertEqual(run.calls[0].rowTicks, 5)
        XCTAssertEqual(run.kernel.note(ofVoice: 0), SIDVoiceNote(midiNote: Note(.e, octave: 4).midiNote, instrumentIndex: 0, gateHeld: true))
        XCTAssertNil(run.kernel.note(ofVoice: 1))
    }

    func testVoiceNotesNameTheSongsInstrument() throws {
        var song = SIDSongFixture.song(instruments: [SIDSongFixture.sample, .sid(lead)], speed: 2)
        song.patterns[0].rows[0].cells[2] = PatternCell(note: Note(.a, octave: 4), instrument: 1)
        song.patterns[0].rows[1].cells[2] = PatternCell(effect: EffectCommand(code: EffectCommand.nativeNoteOffCode, argument: 0))
        var kernel = SIDPlayerKernel(program: try program(song))
        var buffer = SIDPlayerCallBuffer()

        kernel.advancePlayerCall(into: &buffer)
        XCTAssertEqual(kernel.note(ofVoice: 2), SIDVoiceNote(midiNote: 69, instrumentIndex: 1, gateHeld: true))

        kernel.advancePlayerCall(into: &buffer)
        kernel.advancePlayerCall(into: &buffer)
        XCTAssertEqual(kernel.note(ofVoice: 2)?.gateHeld, false)
    }

    func testAReplacedProgramKeepsPositionAndDropsWhatItNoLongerHolds() throws {
        var song = threeOrderSong()
        song.instruments.append(.sid(lead))
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        song.patterns[0].rows[0].cells[1] = PatternCell(note: Note(.e, octave: 4), instrument: 1)
        song.patterns[1].rows[1].cells[1] = PatternCell(note: Note(.g, octave: 4))
        var kernel = SIDPlayerKernel(program: try program(song))
        var buffer = SIDPlayerCallBuffer()
        for _ in 0..<5 { kernel.advancePlayerCall(into: &buffer) }
        XCTAssertEqual(buffer.transport.order, 1)
        XCTAssertNotNil(kernel.note(ofVoice: 1))

        // The edit removes the second instrument and shortens the patterns.
        var edited = song
        edited.instruments.removeLast()
        edited.patterns[0].rows[0].cells[1] = PatternCell()
        edited.patterns = edited.patterns.map { pattern in
            var pattern = pattern
            pattern.rows.removeLast(2)
            return pattern
        }
        kernel.replaceProgram(try program(edited))

        XCTAssertNotNil(kernel.note(ofVoice: 0))
        XCTAssertNil(kernel.note(ofVoice: 1))
        kernel.advancePlayerCall(into: &buffer)
        XCTAssertEqual(buffer.transport.order, 1)
        XCTAssertEqual(buffer.transport.row, 1)
        // The removed instrument is no longer selected, so the bare note on
        // this row finds nothing to play.
        XCTAssertEqual(buffer.transport.droppedTriggers, 1)
        XCTAssertEqual(buffer.transport.triggeredVoices, 0)
    }
}
