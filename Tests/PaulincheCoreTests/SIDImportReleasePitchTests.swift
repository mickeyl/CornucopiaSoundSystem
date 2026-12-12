import XCTest
@testable import PaulincheCore

final class SIDImportReleasePitchTests: XCTestCase {
    func testProgrammedNoiseAttackFitsTheTuningOfItsTonalRelease() throws {
        let hit = SIDInstrument(name: "Detuned drum", adsr: .init(attack: 0, decay: 8, sustain: 8, release: 8),
            baseWaveform: .pulse, fineTune: -80,
            sequence: .init(steps: [.init(waveform: [], gate: true, test: true),
                                   .init(waveform: .noise, gate: true, pitch: .absolute(midiNote: 84)),
                                   .init(gate: false), .init(gate: false, pitch: .relative(semitones: -5))], loopStart: 3))
        let reference = SIDInstrument(name: "Tuning reference", baseWaveform: .triangle)
        var notes = [SIDReperformance.Note(frame: 0, voice: 2, instrument: 1, midiNote: 60)]
        notes += (0..<8).map { .init(frame: $0 * 24, voice: 0, instrument: 0, midiNote: 55) }
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [hit, reference],
            settings: .init(hardRestart: .off), frames: 200))
        let result = SIDSoundImport(capture: capture)
        XCTAssertEqual(result.tuningOffset, 0)
        let sound = try XCTUnwrap(result.sounds.first { $0.occurrences == 8 })
        XCTAssertEqual(sound.instrument.fineTune, -80)
        XCTAssertEqual(sound.score.pitch.share, 1)
        XCTAssertNil(sound.heldCalls)
    }

    func testReleaseTuningDoesNotDetuneThePlayablePrefixOfATruncatedSequence() throws {
        let tone = SIDInstrument(name: "Long pitch program", baseWaveform: .pulse,
            sequence: .init(steps: [.init(gate: true), .init(gate: false)], callsPerStep: 20))
        let reference = SIDInstrument(name: "Tuning reference", baseWaveform: .triangle)
        let starts = [0, 90, 190]
        var notes = [SIDReperformance.Note(frame: 0, voice: 2, instrument: 1, midiNote: 40)]
        notes += starts.map { .init(frame: $0, voice: 0, instrument: 0, midiNote: 40) }
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [tone, reference],
            settings: .init(hardRestart: .off), frames: 300))
        let frequencies = SIDFrequencyTable(clockHz: SIDTargetProfile.c64PAL.clockHz)
        var calls = capture.calls
        for start in starts {
            for call in 20..<70 {
                let frequency = frequencies.frequency(forPitch: (41 + call - 20) * 256 + 80)
                calls[start + call] += [.init(register: 0, value: UInt8(truncatingIfNeeded: frequency)),
                                        .init(register: 1, value: UInt8(frequency >> 8))]
            }
        }
        let result = SIDSoundImport(capture: .init(calls: calls))
        let sound = try XCTUnwrap(result.sounds.first { $0.occurrences == 3 })
        XCTAssertTrue(sound.hasTruncatedSequence)
        XCTAssertEqual(sound.instrument.fineTune, 0)
    }
}
