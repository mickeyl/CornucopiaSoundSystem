import XCTest
@testable import PaulincheCore

/// Host notes outside the pattern data, as the audition plays them.
final class SIDHostCellTests: XCTestCase {
    private func auditionProgram(of song: PaulincheSong = SIDProjectTemplate.song()) throws -> SIDCompiledProgram {
        let compilation = SIDProgramCompiler.compileAudition(song: song)
        return try XCTUnwrap(compilation.program, "\(compilation.errors)")
    }

    @discardableResult
    private func call(_ kernel: inout SIDPlayerKernel) -> SIDPlayerCallBuffer {
        var buffer = SIDPlayerCallBuffer()
        kernel.advancePlayerCall(into: &buffer)
        return buffer
    }

    func testTheAuditionProgramIgnoresPatternsThatDoNotCompile() throws {
        var song = SIDProjectTemplate.song()
        song.patterns[0].rows[0].cells[0] = PatternCell(effect: EffectCommand(code: "7", argument: 0x44))
        song.groove = [3, 99]
        XCTAssertNil(SIDProgramCompiler.compile(song: song).program)

        let program = try auditionProgram(of: song)

        XCTAssertEqual(program.instruments.count, SIDProjectTemplate.starterInstruments().count)
        XCTAssertEqual(program.patterns.map(\.rowCount), [1])
        XCTAssertEqual(program.chipModel, song.sidSettings.chipModel)
    }

    func testAHostNoteTriggersOnTheNextCallAndNotBefore() throws {
        var kernel = SIDPlayerKernel(program: try auditionProgram())
        XCTAssertEqual(call(&kernel).transport.triggeredVoices, 0)

        kernel.playHostCell(.hostNote(midiNote: 57, tableIndex: 1), onVoice: 2)
        XCTAssertNil(kernel.note(ofVoice: 2))
        let played = call(&kernel)

        XCTAssertEqual(played.transport.triggeredVoices, 0b100)
        XCTAssertEqual(kernel.note(ofVoice: 2), SIDVoiceNote(midiNote: 57, instrumentIndex: 1, gateHeld: true))
        XCTAssertEqual(call(&kernel).transport.triggeredVoices, 0)
    }

    func testAHostReleaseClosesTheGate() throws {
        var kernel = SIDPlayerKernel(program: try auditionProgram())
        kernel.playHostCell(.hostNote(midiNote: 60, tableIndex: 0), onVoice: 0)
        call(&kernel)

        kernel.playHostCell(.hostRelease, onVoice: 0)
        call(&kernel)

        XCTAssertEqual(kernel.note(ofVoice: 0)?.gateHeld, false)
    }

    func testAKeyTappedWithinOneCallStillSounds() throws {
        var kernel = SIDPlayerKernel(program: try auditionProgram())
        kernel.playHostCell(.hostNote(midiNote: 60, tableIndex: 0), onVoice: 1)
        kernel.playHostCell(.hostRelease, onVoice: 1)

        let played = call(&kernel)

        XCTAssertEqual(played.transport.triggeredVoices, 0b010)
        XCTAssertEqual(kernel.note(ofVoice: 1), SIDVoiceNote(midiNote: 60, instrumentIndex: 0, gateHeld: false))
    }

    func testACellForAnInstrumentTheProgramDoesNotHoldIsIgnored() throws {
        var kernel = SIDPlayerKernel(program: try auditionProgram())

        kernel.playHostCell(.hostNote(midiNote: 60, tableIndex: 40), onVoice: 0)
        kernel.playHostCell(.hostNote(midiNote: 60, tableIndex: 0), onVoice: 7)

        XCTAssertEqual(call(&kernel).transport.triggeredVoices, 0)
    }

    func testAPendingCellDoesNotOutliveItsInstrument() throws {
        var song = SIDProjectTemplate.song()
        var kernel = SIDPlayerKernel(program: try auditionProgram(of: song))
        kernel.playHostCell(.hostNote(midiNote: 60, tableIndex: song.instruments.count - 1), onVoice: 0)

        song.instruments.removeLast()
        kernel.replaceProgram(try auditionProgram(of: song))

        XCTAssertEqual(call(&kernel).transport.triggeredVoices, 0)
    }
}
