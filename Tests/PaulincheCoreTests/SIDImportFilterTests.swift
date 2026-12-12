import XCTest
@testable import PaulincheCore

final class SIDImportFilterTests: XCTestCase {
    private func accentedHits() throws -> SIDRegisterCapture {
        let hits = [480, 720].map { delta in
            SIDInstrument(name: "Filter accent", baseWaveform: .pulse, filterRouted: true,
                filterProgram: .init(start: .init(cutoff: 176, resonance: 15, mode: .lowPass),
                    table: .init(segments: [.move(delta: delta, calls: 1), .move(delta: -delta, calls: 1)])),
                sequence: .init(steps: [.init(waveform: [], gate: true, test: true),
                    .init(waveform: .noise, gate: true, pitch: .absolute(midiNote: 84)),
                    .init(gate: false)], loopStart: 2))
        }
        return try XCTUnwrap(SIDReperformance.capture(notes: (0..<8).map {
            .init(frame: $0 * 6, voice: 0, instrument: $0 % 2, midiNote: 60)
        }, instruments: hits, settings: .init(hardRestart: .off), frames: 60))
    }

    func testOneObservedChangeDoesNotInventAnEndlessFilterRamp() throws {
        let table = try XCTUnwrap(SIDFilterTable.fitted(to: [.add(720)]))
        XCTAssertNil(table.loopStart)
        XCTAssertEqual(table.values(from: 176, calls: 8), Array(repeating: 896, count: 8))
    }

    func testProgrammedGateReleaseKeepsTheFilterAttackAndReturn() throws {
        let hit = SIDInstrument(name: "Filtered hit", adsr: .init(attack: 0, decay: 8, sustain: 8, release: 8),
            baseWaveform: .pulse,
            filterRouted: true,
            filterProgram: .init(start: .init(cutoff: 176, resonance: 15, mode: .lowPass),
                table: .init(segments: [.move(delta: 720, calls: 1), .move(delta: -720, calls: 1)])),
            sequence: .init(steps: [.init(gate: true), .init(gate: true), .init(gate: false)], loopStart: 2))
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60),
            .init(frame: 40, voice: 0, instrument: 0, midiNote: 60),
            .init(frame: 90, voice: 0, instrument: 0, midiNote: 60)
        ], instruments: [hit], settings: .init(hardRestart: .off), frames: 145))
        let imported = SIDSoundImport(capture: capture)
        XCTAssertEqual(imported.sounds.count, 1)
        XCTAssertEqual(imported.score.filter.share, 1)
        let sound = try XCTUnwrap(imported.sounds.first)
        let audition = SIDSoundAudition(sound: sound, settings: imported.settings)
        let fitted = try XCTUnwrap(audition.fitted)
        XCTAssertEqual(fitted.frames.map(\.filter), audition.recorded.frames.map(\.filter))
        XCTAssertEqual(Array(fitted.frames.dropFirst(SIDSoundAudition.leadCalls).prefix(5)).map { $0.filter.cutoff },
                       [176, 896, 176, 176, 176])
    }

    func testShortHitsOutvoteALongTailWhoseFilterAnotherVoiceTakesOver() throws {
        let hit = SIDInstrument(name: "Short filtered hit", baseWaveform: .pulse, filterRouted: true,
            filterProgram: .init(start: .init(cutoff: 176, resonance: 15, mode: .lowPass),
                table: .init(segments: [.move(delta: 720, calls: 1), .move(delta: -720, calls: 1)])),
            sequence: .init(steps: [.init(gate: true), .init(gate: true), .init(gate: false)], loopStart: 2))
        let other = SIDInstrument(name: "Other filter", baseWaveform: .sawtooth, filterRouted: true,
            filterProgram: .init(start: .init(cutoff: 500, resonance: 15, mode: .lowPass),
                table: .init(segments: [.move(delta: -20, calls: 10)])))
        var notes = stride(from: 0, through: 114, by: 6).map {
            SIDReperformance.Note(frame: $0, voice: 0, instrument: 0, midiNote: 60)
        }
        notes.append(.init(frame: 116, voice: 1, instrument: 1, midiNote: 60))
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [hit, other],
            settings: .init(hardRestart: .off), frames: 170))
        let imported = SIDSoundImport(capture: capture)
        let sound = try XCTUnwrap(imported.sounds.first)
        XCTAssertEqual(sound.occurrences, 20)
        let program = try XCTUnwrap(sound.instrument.filterProgram)
        let table = try XCTUnwrap(program.table)
        XCTAssertEqual([program.start.cutoff] + table.values(from: program.start.cutoff, calls: 5),
                       [176, 896, 176, 176, 176, 176])
    }

    func testRepeatedFilterAccentsRemainTwoInstruments() throws {
        let imported = SIDSoundImport(capture: try accentedHits())
        XCTAssertEqual(imported.sounds.count, 2)
        XCTAssertEqual(imported.sounds.map(\.occurrences), [4, 4])
        XCTAssertEqual(imported.score.whole.share, 1)
        let peaks = try imported.sounds.map { sound in
            let program = try XCTUnwrap(sound.instrument.filterProgram)
            let table = try XCTUnwrap(program.table)
            let values = [program.start.cutoff] + table.values(from: program.start.cutoff, calls: 5)
            XCTAssertEqual(Array(values.suffix(4)), Array(repeating: 176, count: 4))
            return values[1]
        }
        XCTAssertEqual(Set(peaks), [656, 896])
    }

    func testAContinuouslyMovingFilterDoesNotCreateDrumAccents() throws {
        let capture = try accentedHits()
        let calls = capture.calls.enumerated().map { index, writes in
            let cutoff = index * 23 % 2048
            return writes + [.init(register: 21, value: UInt8(cutoff & 7)),
                             .init(register: 22, value: UInt8(cutoff >> 3))]
        }
        XCTAssertEqual(SIDSoundImport(capture: .init(calls: calls)).sounds.count, 1)
    }

    func testUnaccompaniedAttacksRevealTheFilterHiddenByAnotherVoice() throws {
        func hit(_ name: String, waveform: SIDWaveformMask, peak: Int, rest: Int) -> SIDInstrument {
            SIDInstrument(name: name, baseWaveform: waveform, filterRouted: true,
                filterProgram: .init(start: .init(cutoff: rest, resonance: 15, mode: .lowPass),
                    table: .init(segments: [.move(delta: peak - rest, calls: 1),
                                            .move(delta: rest - peak, calls: 1)])),
                sequence: .init(steps: [.init(waveform: [], gate: true, test: true),
                                       .init(gate: true), .init(gate: false)], loopStart: 2))
        }
        let hidden = hit("Noise", waveform: .noise, peak: 608, rest: 128)
        let dominant = hit("Pulse", waveform: .pulse, peak: 656, rest: 176)
        var notes: [SIDReperformance.Note] = []
        for index in 0..<16 {
            notes.append(.init(frame: index * 6, voice: 0, instrument: 0, midiNote: 60))
            // Most observations carry the other voice's filter. Four
            // unaccompanied attacks still expose the noise instrument's own.
            if index < 12 { notes.append(.init(frame: index * 6, voice: 1, instrument: 1, midiNote: 48)) }
        }
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [hidden, dominant],
            settings: .init(hardRestart: .off), frames: 102))
        let result = SIDSoundImport(capture: capture)
        XCTAssertEqual(result.sounds.count, 2)
        XCTAssertEqual(result.score.filter.share, 1)
        let sound = try XCTUnwrap(result.sounds.first { $0.occurrences == 16 })
        let program = try XCTUnwrap(sound.instrument.filterProgram)
        let table = try XCTUnwrap(program.table)
        XCTAssertEqual([program.start.cutoff] + table.values(from: program.start.cutoff, calls: 4),
                       [128, 608, 128, 128, 128])
    }

    func testATestSilencedIntruderCanClaimTheFilterOnItsSecondCall() throws {
        let hit = SIDInstrument(name: "Filtered hit", baseWaveform: .pulse, filterRouted: true,
            filterProgram: .init(start: .init(cutoff: 176, resonance: 15, mode: .lowPass),
                table: .init(segments: [.move(delta: 720, calls: 1), .move(delta: -720, calls: 1)])),
            sequence: .init(steps: [.init(gate: true), .init(gate: true), .init(gate: false)], loopStart: 2))
        let other = SIDInstrument(name: "Later filtered voice", baseWaveform: .sawtooth, filterRouted: true,
            filterProgram: .sweep(from: .init(cutoff: 900, resonance: 15, mode: .lowPass), to: 500, speed: 20),
            sequence: .init(steps: [.init(waveform: [], test: true), .init()], loopStart: 1))
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60),
            .init(frame: 8, voice: 1, instrument: 1, midiNote: 60)
        ], instruments: [hit, other], settings: .init(hardRestart: .off), frames: 40))
        var calls = capture.calls
        // The source player enables routing only after preparing TEST.
        calls[8].append(.init(register: SIDRegister.filterResonanceRouting,
                              value: capture.frames[8].registers[Int(SIDRegister.filterResonanceRouting)] & ~2))
        let result = SIDSoundImport(capture: .init(calls: calls))
        let sound = try XCTUnwrap(result.sounds.first { $0.example.voice == 0 })
        let program = try XCTUnwrap(sound.instrument.filterProgram)
        let table = try XCTUnwrap(program.table)
        XCTAssertEqual([program.start.cutoff] + table.values(from: program.start.cutoff, calls: 30),
                       [176, 896] + Array(repeating: 176, count: 29))
    }

    func testFilterSweepContinuesThroughTheNextEnvelopesPreparation() throws {
        let hit = SIDInstrument(name: "Sweeping drum", baseWaveform: .pulse, filterRouted: true,
            filterProgram: .init(start: .init(cutoff: 176, resonance: 15, mode: .lowPass),
                table: .init(segments: [.move(delta: 320, calls: 1), .move(delta: -24, calls: 16)])),
            sequence: .init(steps: [.init(gate: true), .init(gate: true), .init(gate: false)], loopStart: 2))
        let other = SIDInstrument(name: "Unfiltered note", baseWaveform: .triangle)
        let notes = (0..<8).map { SIDReperformance.Note(frame: $0 * 6, voice: 0,
                                                       instrument: $0 % 2, midiNote: 60) }
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [hit, other],
            settings: .init(hardRestart: .off), frames: 48))
        let result = SIDSoundImport(capture: capture)
        let sound = try XCTUnwrap(result.sounds.first { $0.instrument.filterRouted })
        XCTAssertEqual(sound.example.frames.count, 3)
        let program = try XCTUnwrap(sound.instrument.filterProgram)
        let table = try XCTUnwrap(program.table)
        XCTAssertEqual([program.start.cutoff] + table.values(from: program.start.cutoff, calls: 5),
                       Array(capture.frames.prefix(6)).map { $0.filter.cutoff })
    }
}
