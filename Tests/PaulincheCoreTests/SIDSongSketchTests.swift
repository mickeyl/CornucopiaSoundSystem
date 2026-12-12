import XCTest
@testable import PaulincheCore

final class SIDSongSketchTests: XCTestCase {
    private func fixture(_ notes: [SIDReperformance.Note], frames: Int) throws -> SIDSoundImport {
        let tone = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [tone],
            settings: .init(hardRestart: .off), frames: frames))
        var imported = SIDSoundImport(capture: capture)
        // Isolate pattern conversion from decisions made by the fitter.
        imported.sounds[0].instrument = tone
        imported.notes = notes
        return imported
    }

    private func checkPlayback(_ result: SIDSoundImport, sketch: SIDSongSketch) throws {
        let expected = try XCTUnwrap(result.playback())
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: sketch.song).program)
        var kernel = SIDPlayerKernel(program: program)
        var buffer = SIDPlayerCallBuffer()
        var calls: [[SIDRegisterWrite]] = []
        for _ in sketch.firstFrame..<result.frameCount {
            kernel.advancePlayerCall(into: &buffer)
            calls.append(buffer.writes)
        }
        let actual = SIDRegisterCapture(calls: calls)
        for index in actual.frames.indices {
            XCTAssertEqual(actual.frames[index], expected.frames[index + sketch.firstFrame], "Call \(index)")
        }
        kernel.advancePlayerCall(into: &buffer)
        XCTAssertEqual(buffer.transport.order, 0)
        XCTAssertEqual(buffer.transport.row, 0)
        XCTAssertEqual(buffer.transport.tick, 0)
    }

    func testDelaysCutsAndPartialLastRowPreserveTiming() throws {
        var notes = (0..<8).map { SIDReperformance.Note(frame: 3 + $0 * 8, voice: 0, instrument: 0,
                                                       midiNote: 60, releaseFrame: 8 + $0 * 8) }
        notes.append(.init(frame: 14, voice: 1, instrument: 0, midiNote: 65, releaseFrame: 27))
        notes.sort { $0.frame < $1.frame }
        let result = try fixture(notes, frames: 66)
        let sketch = try SIDSongSketch(imported: result, title: "Test")
        XCTAssertEqual(sketch.firstFrame, 3)
        XCTAssertEqual(sketch.song.speed, 8)
        XCTAssertEqual(sketch.song.patterns[0].rows[1].cells[1].effect?.argument, 0xD3)
        try checkPlayback(result, sketch: sketch)
    }

    func testRepeatedBlocksReusePatternsWithoutLosingOrders() throws {
        let notes = (0..<128).map { SIDReperformance.Note(frame: $0 * 6, voice: 0, instrument: 0, midiNote: 60 + $0 % 4) }
        let result = try fixture(notes, frames: 768)
        let sketch = try SIDSongSketch(imported: result, title: "Repeat")
        XCTAssertEqual(sketch.song.patterns.count, 1)
        XCTAssertEqual(sketch.song.orders.map(\.patternID), [0, 0])
        try checkPlayback(result, sketch: sketch)
    }

    func testSlideAndOffGridLegatoUseTrackerEffects() throws {
        let notes = [SIDReperformance.Note(frame: 0, voice: 0, instrument: 0, midiNote: 50,
            pitchSlides: [.init(firstCall: 1, calls: 7, rate: -3)],
            legatoNotes: [.init(firstCall: 11, midiNote: 60)])]
        let result = try fixture(notes, frames: 32)
        let sketch = try SIDSongSketch(imported: result, title: "Bend")
        XCTAssertEqual(sketch.approximatedSlides, 0)
        XCTAssertEqual(sketch.omittedLegatos, 0)
        XCTAssertEqual(sketch.song.patterns[0].rows[0].cells[0].effect, .init(code: "2", argument: 3))
        try checkPlayback(result, sketch: sketch)
    }

    func testReleaseWinsOverSimultaneousLegatoAndReportsLosses() throws {
        let notes = [SIDReperformance.Note(frame: 0, voice: 0, instrument: 0, midiNote: 60, releaseFrame: 8,
            pitchSlides: [.init(firstCall: 1, calls: 3, rate: 2)],
            legatoNotes: [.init(firstCall: 8, midiNote: 64, continuesAfterRelease: true)])]
        let result = try fixture(notes, frames: 16)
        let sketch = try SIDSongSketch(imported: result, title: "Release")
        XCTAssertEqual(sketch.approximatedSlides, 1)
        XCTAssertEqual(sketch.omittedLegatos, 1)
        XCTAssertEqual(sketch.song.patterns[0].rows[1].cells[0].effect?.code, EffectCommand.nativeNoteOffCode)
    }

    func testSilentCaptureDoesNotCreateAnEmptySong() {
        let result = SIDSoundImport(capture: .init(calls: [[], []]))
        XCTAssertThrowsError(try SIDSongSketch(imported: result, title: "Empty"))
    }
}
