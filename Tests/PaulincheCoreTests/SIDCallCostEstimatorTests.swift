import XCTest
@testable import PaulincheCore

/// The work counts the cost estimate rests on. That the estimate itself lies
/// near what VICE measures is `SIDTargetAnalyzerTests`' part.
final class SIDCallCostEstimatorTests: XCTestCase {
    private let speed = 4

    private func trace(
        instrument: SIDInstrument,
        cells: [(row: Int, voice: Int, cell: PatternCell)],
        calls: Int
    ) throws -> (program: SIDCompiledProgram, trace: SIDPlaybackReferenceTrace) {
        var song = SIDSongFixture.song(instruments: [.sid(instrument), SIDSongFixture.sample], speed: speed)
        for entry in cells {
            song.patterns[0].rows[entry.row].cells[entry.voice] = entry.cell
        }
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)
        return (program, SIDPlaybackReferencePlayer.trace(program: program, calls: calls))
    }

    private func note(_ midiNote: Int, effect: EffectCommand? = nil) -> PatternCell {
        PatternCell(note: Note(midiNote: midiNote), instrument: 0, effect: effect)
    }

    func testEveryTermHasAWeight() {
        XCTAssertEqual(SIDCallCostEstimator.weights.count, SIDCallCostEstimator.Work.count)
    }

    func testAHeldNoteIsWorkedOutOnceAndThenKept() throws {
        let (_, trace) = try trace(instrument: SIDInstrument(name: "Plain", baseWaveform: .sawtooth),
                                   cells: [(0, 0, note(60))], calls: 6)

        XCTAssertEqual(trace.calls.map(\.transport.soundingVoices), [1, 1, 1, 1, 1, 1])
        XCTAssertEqual(trace.calls.map(\.transport.recomputedVoices), [1, 0, 0, 0, 0, 0])
        XCTAssertEqual(trace.calls.map(\.transport.bentVoices), [0, 0, 0, 0, 0, 0])
    }

    func testAVibratoRecomputesItsVoiceOnEveryCallThroughTheGeneralLookup() throws {
        let instrument = SIDInstrument(name: "Vibrato", baseWaveform: .sawtooth,
                                       vibrato: SIDVibrato(delayCalls: 2, halfPeriodCalls: 4, step: 20))
        let (program, trace) = try trace(instrument: instrument, cells: [(0, 0, note(60))], calls: 6)

        XCTAssertEqual(trace.calls.map(\.transport.recomputedVoices), [1, 0, 0, 1, 1, 1], "the delay keeps the note whole")
        XCTAssertEqual(trace.calls.map(\.transport.bentVoices), [0, 0, 0, 1, 1, 1])
        let shifts = program.frequencyTable.octaveShifts(forPitch: SIDFrequencyTable.pitch(midiNote: 60))
        XCTAssertEqual(shifts, 2)
        XCTAssertEqual(trace.calls.map(\.transport.bentOctaveShifts), [0, 0, 0, 2, 2, 2].map(UInt8.init))
    }

    func testAnEffectRowCostsMoreThanAPlainOneAndAHardRestartMoreThanBoth() throws {
        let slide = EffectCommand(code: "1", argument: 0x08)
        let (program, trace) = try trace(instrument: SIDInstrument(name: "Plain", baseWaveform: .sawtooth),
                                         cells: [(0, 0, note(60)), (1, 0, PatternCell(effect: slide))], calls: 3 * speed)
        let cycles = SIDCallCostEstimator.estimate(program: program, trace: trace)

        let trigger = cycles[0], held = cycles[1], slideStart = cycles[speed], sliding = cycles[speed + 1]
        XCTAssertGreaterThan(trigger, sliding)
        XCTAssertGreaterThan(sliding, held)
        XCTAssertGreaterThan(slideStart, held)
        XCTAssertEqual(cycles[2 * speed + 1], held, "a call after the effect row costs what one before it did")
    }
}
