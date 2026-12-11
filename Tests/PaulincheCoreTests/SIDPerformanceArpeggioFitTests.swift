import XCTest
@testable import PaulincheCore

final class SIDPerformanceArpeggioFitTests: XCTestCase {
    func capture(contrasting: Bool) -> SIDRegisterCapture {
        let base = SIDFactoryLibrary.entries.first { $0.instrument.name == "Major Chord" }!.instrument
        var instruments: [SIDInstrument] = []
        for intervals in [[0, -5, -9, -12, 0], [0, -3, -9, -12, 0]] {
            var instrument = base
            instrument.sequence = .init(steps: intervals.map { .init(pitch: .relative(semitones: $0)) })
            instruments.append(instrument)
        }
        let notes = (0..<9).map { index in
            SIDReperformance.Note(frame: index * 8, voice: 0, instrument: contrasting ? index % 2 : 0,
                midiNote: 72, releaseFrame: index * 8 + 3)
        }
        return SIDReperformance.capture(notes: notes, instruments: instruments,
            settings: .init(hardRestart: .off), frames: 80)!
    }

    func testDifferentChordIntervalsShareTimbreAndKeepExecutableNotesIncludingRelease() throws {
        let capture = capture(contrasting: true)
        let result = SIDSoundImport(capture: capture)
        let merged = try XCTUnwrap(result.sounds.first { $0.occurrences >= 8 })
        XCTAssertEqual(merged.instrument.sequence.steps.count, 1)
        XCTAssertFalse(merged.exampleLegatoNotes.isEmpty)
        let played = try XCTUnwrap(result.playback())
        for call in 0..<61 {
            XCTAssertEqual(played.frames[call].voice(0).frequency, capture.frames[call].voice(0).frequency,
                accuracy: 80, "call \(call)")
            XCTAssertEqual(played.frames[call].voice(0).isGated, capture.frames[call].voice(0).isGated)
        }
        XCTAssertGreaterThan(result.performanceScore.pitch.share, 0.99)
    }

    func testFixedChordStaysInInstrument() {
        let result = SIDSoundImport(capture: capture(contrasting: false))
        XCTAssertTrue(result.sounds.allSatisfy { $0.exampleLegatoNotes.isEmpty })
        XCTAssertTrue(result.sounds.contains { $0.instrument.sequence.steps.count > 1 })
    }
}
