import XCTest
@testable import PaulincheCore

final class SIDPitchCurveTests: XCTestCase {
    private let settings = SIDSongSettings(hardRestart: .off)

    private func alternating() throws -> SIDPitchCurve {
        try XCTUnwrap(SIDPitchCurve(lanes: [
            .init(segments: [.init(value: 0, rate: -32, calls: 60)]),
            .init(segments: [0, 128, 192, 64].map { .init(value: $0, rate: 0, calls: 1) }, loopStart: 0),
        ]))
    }

    func testAlternatingRampAndLoopFitCompactlyAndExtrapolateTheirLoop() throws {
        let source = try alternating()
        let values = (0..<120).map { source.offset(at: $0) }
        let fit = try XCTUnwrap(SIDPitchCurve.fit(offsets: values))
        XCTAssertEqual(fit.lanes.count, 2)
        XCTAssertLessThan(fit.proposedByteCount, 50)
        XCTAssertTrue(values.indices.allSatisfy { abs(fit.offset(at: $0) - values[$0]) <= 16 })
        for call in stride(from: 121, to: 200, by: 2) {
            XCTAssertEqual(fit.offset(at: call), source.offset(at: call))
        }
    }

    func testSingleLaneFrequencyRampHasBoundedPitchError() throws {
        let values = (0..<140).map { SIDPitchMeasure.pitch(frequency: UInt16(20_000 - $0 * 80))! - 72 * 256 }
        let curve = try XCTUnwrap(SIDPitchCurve.fit(offsets: values))
        XCTAssertEqual(curve.lanes.count, 1)
        XCTAssertLessThan(curve.proposedByteCount, values.count * 2)
        XCTAssertTrue(values.indices.allSatisfy { abs(curve.offset(at: $0) - values[$0]) <= 16 })
        XCTAssertEqual(curve.offset(at: 1000), curve.offset(at: 139))
    }

    func testInterleavedOrnamentsWithinASweepCanUseEightPhases() throws {
        let values = (0..<128).map { call -> Int in
            let ornament = [0, 170, -110, 75][(call / 2) % 4]
            let frequency = call % 2 == 0 ? 24_000 - (call / 2) * 90 + ornament : 24_000 + ornament
            return SIDPitchMeasure.pitch(frequency: UInt16(frequency))! - 84 * 256
        }
        let curve = try XCTUnwrap(SIDPitchCurve.fit(offsets: values))
        XCTAssertEqual(curve.lanes.count, 8)
        XCTAssertLessThan(curve.proposedByteCount, values.count)
        XCTAssertTrue(values.indices.allSatisfy { abs(curve.offset(at: $0) - values[$0]) <= 16 })
    }

    func testAControlProgramThatStillTruncatesCannotBecomeAPitchPrototype() throws {
        let states = (0..<70).map { call in
            SIDStepSequence.Step(waveform: call % 2 == 0 ? .triangle : .sawtooth,
                                 pitch: .relative(semitones: 0))
        }
        // A nonperiodic TEST flag in an otherwise alternating control stream.
        var frames: [CapturedSIDPerformance.Frame] = []
        for (call, state) in states.enumerated() {
            var instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
            var state = state
            state.test = call % 7 == 0 || call % 11 == 0
            instrument.sequence = SIDStepSequence(steps: [state])
            let capture = try XCTUnwrap(SIDReperformance.capture(
                notes: [.init(frame: 0, voice: 0, instrument: 0, midiNote: 60)],
                instruments: [instrument], settings: settings, frames: 1
            ))
            let frame = capture.frames[0]
            frames.append(.init(voice: frame.voice(0), filter: frame.filter, isRouted: false))
        }
        var instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        instrument.sequence = SIDStepSequence(steps: [.init()])
        let sound = SIDSoundImport.Sound(instrument: instrument, score: .init(), performanceScore: .init(),
            occurrences: 1, note: 60, example: .init(voice: 0, startFrame: 0, frames: frames, heldFrames: 70),
            exampleNote: 60, examplePitchSlides: [], hasFreeFilter: false, hasTruncatedSequence: true)
        XCTAssertNil(SIDPitchCurvePrototype(sound: sound, tuningOffset: 0))
    }

    func testInvalidProgramsAreRefused() {
        XCTAssertNil(SIDPitchCurve(lanes: []))
        XCTAssertNil(SIDPitchCurve(lanes: [.init(segments: [])]))
        XCTAssertNil(SIDPitchCurve(lanes: [.init(segments: [.init(value: 0, rate: 0, calls: 0)])]))
        XCTAssertNil(SIDPitchCurve(lanes: [.init(segments: [.init(value: 32767, rate: 1, calls: 2)])]))
        XCTAssertNil(SIDPitchCurve(lanes: [.init(segments: [.init(value: 0, rate: 0, calls: 1)], loopStart: 1)]))
        XCTAssertNil(SIDPitchCurve.fit(offsets: [Int](repeating: Int.max, count: 40)))
    }

    func testHostOffsetLastsOneCallAndAbsoluteNoiseIgnoresIt() throws {
        var instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        instrument.vibrato = nil
        instrument.fineTune = 0
        instrument.sequence = SIDStepSequence(steps: [
            .init(pitch: .relative(semitones: 0)),
            .init(waveform: .noise, pitch: .absolute(midiNote: 84)),
            .init(pitch: .relative(semitones: 0)),
        ])
        let compilation = SIDProgramCompiler.compileAudition(song: SIDReperformance.song(instruments: [instrument], settings: settings))
        let program = try XCTUnwrap(compilation.program)
        var kernel = SIDPlayerKernel(program: program)
        var buffer = SIDPlayerCallBuffer()
        kernel.playHostCell(.hostNote(midiNote: 60, tableIndex: 0), onVoice: 0)
        var calls: [[SIDRegisterWrite]] = []
        for call in 0..<4 {
            if call < 2 { kernel.offsetHostPitch(units: 256, onVoice: 0) }
            kernel.advancePlayerCall(into: &buffer)
            calls.append(buffer.writes)
        }
        let capture = SIDRegisterCapture(calls: calls)
        XCTAssertEqual(capture.frames.map { $0.voice(0).frequency }, [61, 84, 60, 60].map {
            program.frequencyTable.frequency(forPitch: $0 * 256)
        })
    }

    func testPrototypeRestoresLongPitchMotionWithoutChangingActualImportedInstrument() throws {
        var instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        instrument.vibrato = nil
        instrument.sequence = SIDStepSequence(steps: [.init()])
        let curve = try alternating()
        let notes: [SIDReperformance.Note] = [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 72, releaseFrame: 120),
            .init(frame: 140, voice: 0, instrument: 0, midiNote: 65, releaseFrame: 260),
        ]
        let capture = try XCTUnwrap(SIDReperformance.capture(
            notes: notes, instruments: [instrument], settings: settings, frames: 280,
            experimentalPitchCurves: [0: curve, 1: curve]
        ))
        let imported = SIDSoundImport(capture: capture)
        let sound = try XCTUnwrap(imported.sounds.first)
        let original = sound.instrument
        let prototype = try XCTUnwrap(SIDPitchCurvePrototype(sound: sound, tuningOffset: imported.tuningOffset))
        let score = try XCTUnwrap(prototype.score(performance: sound.example, midiNote: sound.exampleNote,
                                                settings: imported.settings, tuningOffset: imported.tuningOffset))
        XCTAssertEqual(score.pitch.share, 1)
        XCTAssertLessThan(sound.score.pitch.share, score.pitch.share)
        XCTAssertEqual(sound.instrument, original)
        let plain = try XCTUnwrap(SIDSoundAudition(sound: sound, settings: settings).fitted)
        let experimental = try XCTUnwrap(SIDSoundAudition(sound: sound, settings: settings, pitchPrototype: prototype).fitted)
        XCTAssertNotEqual(plain.frames.last?.voice(0).frequency, experimental.frames.last?.voice(0).frequency)
        let performances = SIDTraceSegmenter.performances(in: capture)
        for performance in performances {
            let note = try XCTUnwrap(imported.notes.first { $0.frame == performance.startFrame && $0.voice == performance.voice })
            let reused = try XCTUnwrap(prototype.score(performance: performance, midiNote: note.midiNote,
                                                     settings: imported.settings, tuningOffset: imported.tuningOffset))
            XCTAssertEqual(reused.pitch.share, 1)
        }
    }

    func testAnOverlongCurveStopsAtTheNextOnset() throws {
        let instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        let capture = try XCTUnwrap(SIDReperformance.capture(
            notes: [.init(frame: 0, voice: 0, instrument: 0, midiNote: 72),
                    .init(frame: 20, voice: 0, instrument: 0, midiNote: 60)],
            instruments: [instrument], settings: settings, frames: 40,
            experimentalPitchCurves: [0: try alternating()]
        ))
        let plain = try XCTUnwrap(SIDReperformance.capture(
            notes: [.init(frame: 20, voice: 0, instrument: 0, midiNote: 60)],
            instruments: [instrument], settings: settings, frames: 40
        ))
        XCTAssertEqual(Array(capture.frames.dropFirst(20)), Array(plain.frames.dropFirst(20)))
    }

    func testExperimentalEnvelopeCannotLeakIntoTheNextNoteOrAnotherVoice() throws {
        let instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        let notes: [SIDReperformance.Note] = [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60),
            .init(frame: 0, voice: 1, instrument: 0, midiNote: 65),
            .init(frame: 8, voice: 0, instrument: 0, midiNote: 60),
        ]
        let plain = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [instrument], settings: settings, frames: 16))
        let changed = try XCTUnwrap(SIDReperformance.capture(
            notes: notes, instruments: [instrument], settings: settings, frames: 16,
            experimentalEnvelopes: [0: [.init(firstCall: 4, attackDecay: 0, sustainRelease: 0)]]
        ))
        for call in 0..<16 {
            XCTAssertEqual(changed.frames[call].voice(1), plain.frames[call].voice(1))
            if (4..<8).contains(call) {
                XCTAssertEqual(changed.frames[call].voice(0).sustainRelease, 0)
            } else {
                XCTAssertEqual(changed.frames[call].voice(0), plain.frames[call].voice(0))
            }
        }
    }
}
