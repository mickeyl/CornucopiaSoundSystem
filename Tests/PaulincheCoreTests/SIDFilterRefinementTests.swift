import XCTest
@testable import PaulincheCore

final class SIDFilterRefinementTests: XCTestCase {
    private func importHits(staticSpacing: Int, movingSpacing: Int, ambiguousStarts: Bool = false) throws -> SIDSoundImport {
        let sequence = SIDStepSequence(steps: [.init(gate: true), .init(gate: true), .init(gate: false)], loopStart: 2)
        let steady = SIDInstrument(name: "Static filter", baseWaveform: .noise, filterRouted: true,
            filterProgram: .init(start: .init(cutoff: 176, resonance: 15, mode: .lowPass)), sequence: sequence)
        var moving = steady
        moving.name = "Moving filter"
        moving.filterProgram = .init(start: .init(cutoff: 176, resonance: 15, mode: .lowPass),
            table: .init(segments: [.move(delta: 432, calls: 1), .move(delta: -480, calls: 1)]))
        var notes: [SIDReperformance.Note] = []
        var frame = 0
        for index in 0..<10 {
            notes.append(.init(frame: frame, voice: 0, instrument: index < 6 ? 0 : 1, midiNote: 84))
            frame += index < 6 ? staticSpacing : movingSpacing
        }
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [steady, moving],
            settings: .init(hardRestart: .off), frames: frame))
        var calls = capture.calls
        if ambiguousStarts {
            for (index, note) in notes.enumerated() where note.instrument == 1 {
                let cutoff = index * 64
                calls[note.frame] += [.init(register: 21, value: UInt8(cutoff & 7)),
                                      .init(register: 22, value: UInt8(cutoff >> 3))]
            }
        }
        return SIDSoundImport(capture: .init(calls: calls))
    }

    func testRepeatedMovingAlternativeIsChosenWhenItExplainsMoreComparedCalls() throws {
        let result = try importHits(staticSpacing: 6, movingSpacing: 30)
        XCTAssertEqual(result.sounds.count, 1)
        let program = try XCTUnwrap(result.sounds.first?.instrument.filterProgram)
        let table = try XCTUnwrap(program.table)
        XCTAssertEqual([program.start.cutoff] + table.values(from: program.start.cutoff, calls: 3), [176, 608, 128, 128])
    }

    func testMovingAlternativeDoesNotReplaceABetterStaticFit() throws {
        let result = try importHits(staticSpacing: 30, movingSpacing: 6)
        XCTAssertEqual(result.sounds.count, 1)
        let program = try XCTUnwrap(result.sounds.first?.instrument.filterProgram)
        XCTAssertEqual(program.start.cutoff, 176)
        XCTAssertNil(program.table)
    }

    func testMovingAlternativeKeepsTheGroupStartWhenItsPreparationVaries() throws {
        let result = try importHits(staticSpacing: 6, movingSpacing: 30, ambiguousStarts: true)
        let program = try XCTUnwrap(result.sounds.first?.instrument.filterProgram)
        let table = try XCTUnwrap(program.table)
        XCTAssertEqual([program.start.cutoff] + table.values(from: program.start.cutoff, calls: 3), [176, 608, 128, 128])
    }
}
