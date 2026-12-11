import XCTest
@testable import PaulincheCore

final class SIDPitchGestureStudyTests: XCTestCase {
    private let settings = SIDSongSettings(hardRestart: .off)
    private var instrument: SIDInstrument {
        SIDInstrument(name: "Tone", adsr: SIDADSR(attack: 0, decay: 0, sustain: 12, release: 0), baseWaveform: .sawtooth)
    }

    func testHostSlidesMoveOnEveryScheduledCallIncludingRowZeroAndStopAtTheirEnd() throws {
        let capture = try XCTUnwrap(SIDReperformance.capture(
            notes: [.init(frame: 0, voice: 0, instrument: 0, midiNote: 60, pitchSlides: [
                .init(firstCall: 1, calls: 10, rate: 4), .init(firstCall: 15, calls: 4, rate: -8),
            ])], instruments: [instrument], settings: settings, frames: 25
        ))
        let table = SIDFrequencyTable(clockHz: SIDTargetProfile.c64PAL.clockHz)
        for call in 0..<25 {
            let offset = min(call, 10) * 64 - min(max(0, call - 14), 4) * 128
            XCTAssertEqual(capture.frames[call].voice(0).frequency, table.frequency(forPitch: 60 * 256 + offset))
        }
    }

    func testANewOnsetStopsAnOverlongPreviousSlide() throws {
        let capture = try XCTUnwrap(SIDReperformance.capture(
            notes: [
                .init(frame: 0, voice: 0, instrument: 0, midiNote: 60, pitchSlides: [.init(firstCall: 1, calls: 40, rate: 4)]),
                .init(frame: 12, voice: 0, instrument: 0, midiNote: 48),
            ], instruments: [instrument], settings: settings, frames: 20
        ))
        XCTAssertEqual(capture.frames[12].voice(0).frequency, capture.frames[19].voice(0).frequency)
    }

    func testSimpleSlidesAreSeparatedBeforeGroupingButTheirGatesAreNotMerged() throws {
        let notes: [SIDReperformance.Note] = [
            .init(frame: 2, voice: 0, instrument: 0, midiNote: 60, releaseFrame: 50),
            .init(frame: 60, voice: 0, instrument: 0, midiNote: 64, releaseFrame: 110,
                  pitchSlides: [.init(firstCall: 1, calls: 24, rate: -4)]),
            .init(frame: 120, voice: 0, instrument: 0, midiNote: 55, releaseFrame: 170,
                  pitchSlides: [.init(firstCall: 12, calls: 24, rate: 2)]),
        ]
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [instrument], settings: settings, frames: 190))
        let literal = SIDSoundImport(capture: capture, recognizesPerformanceSlides: false)
        let result = SIDSoundImport(capture: capture)
        XCTAssertGreaterThan(literal.sounds.count, result.sounds.count)
        XCTAssertEqual(result.sounds.count, 1)
        XCTAssertEqual(result.notes.count, notes.count)
        XCTAssertEqual(result.notes.map(\.frame), notes.map(\.frame))
        XCTAssertEqual(result.performanceScore.pitch.matching, result.performanceScore.pitch.compared)
        XCTAssertLessThan(result.score.pitch.share, result.performanceScore.pitch.share)
        XCTAssertEqual(result.notes.filter { $0.pitchSlides != nil }.count, 2)
        let sound = try XCTUnwrap(result.sounds.first)
        let plain = try XCTUnwrap(SIDSoundAudition(sound: sound, settings: result.settings).fitted)
        let performed = try XCTUnwrap(SIDSoundAudition(sound: sound, settings: result.settings, includesPerformanceSlides: true).fitted)
        XCTAssertEqual(Set(plain.frames.dropFirst(SIDSoundAudition.leadCalls).map { $0.voice(0).frequency }).count, 1)
        XCTAssertGreaterThan(Set(performed.frames.dropFirst(SIDSoundAudition.leadCalls).map { $0.voice(0).frequency }).count, 1)
    }

    func testAnInstrumentSlideWithoutASteadyCounterexampleIsNotStripped() throws {
        let capture = try XCTUnwrap(SIDReperformance.capture(
            notes: [.init(frame: 0, voice: 0, instrument: 0, midiNote: 60,
                          pitchSlides: [.init(firstCall: 1, calls: 24, rate: -4)])],
            instruments: [instrument], settings: settings, frames: 50
        ))
        XCTAssertTrue(SIDSoundImport(capture: capture).notes.allSatisfy { $0.pitchSlides == nil })
    }

    func testFrequencyLinearAndAlternatingLayersAreMeasuredSeparately() throws {
        let ordinary = (0..<80).map { 10_000 - $0 * 24 }
        let alternating = (0..<80).map { $0 % 2 == 0 ? 20_000 - $0 * 100 : 20_000 }
        for (frequencies, kind) in [(ordinary, SIDPitchGestureStudy.Kind.frequencyLinear), (alternating, .alternating)] {
            let capture = try XCTUnwrap(SIDReperformance.capture(
                notes: [.init(frame: 0, voice: 0, instrument: 0, midiNote: 60)],
                instruments: [instrument], settings: settings, frames: 80
            ))
            let modified = SIDRegisterCapture(calls: capture.calls.enumerated().map { index, writes in
                writes.map { write in
                    var copy = write
                    if copy.register == SIDRegister.frequencyLow { copy.value = UInt8(truncatingIfNeeded: frequencies[index]) }
                    if copy.register == SIDRegister.frequencyHigh { copy.value = UInt8(truncatingIfNeeded: frequencies[index] >> 8) }
                    return copy
                }
            })
            XCTAssertEqual(SIDPitchGestureStudy(capture: modified).observations.first?.kind, kind)
        }
    }


    func testTruncationIsReportedButAnExactThirtyTwoStepLoopIsNot() throws {
        let table = SIDFrequencyTable(clockHz: SIDTargetProfile.c64PAL.clockHz)
        for loops in [false, true] {
            let capture = try XCTUnwrap(SIDReperformance.capture(
                notes: [.init(frame: 0, voice: 0, instrument: 0, midiNote: 40)],
                instruments: [instrument], settings: settings, frames: 80
            ))
            let modified = SIDRegisterCapture(calls: capture.calls.enumerated().map { index, writes in
                let frequency = table.frequency(forPitch: (20 + (loops ? index % 32 : index)) * 256)
                return writes.map { write in
                    var copy = write
                    if copy.register == SIDRegister.frequencyLow { copy.value = UInt8(truncatingIfNeeded: frequency) }
                    if copy.register == SIDRegister.frequencyHigh { copy.value = UInt8(truncatingIfNeeded: frequency >> 8) }
                    return copy
                }
            })
            let result = SIDSoundImport(capture: modified)
            XCTAssertEqual(result.sounds.first?.hasTruncatedSequence, !loops)
            XCTAssertEqual(result.remarks.contains(.sequencesTruncated(sounds: 1)), !loops)
        }
    }

    func testShortGateGapsWithAttackZeroAreNotAloneLegatoEvidence() throws {
        let capture = try XCTUnwrap(SIDReperformance.capture(
            notes: [
                .init(frame: 0, voice: 0, instrument: 0, midiNote: 60, releaseFrame: 20),
                .init(frame: 23, voice: 0, instrument: 0, midiNote: 64, releaseFrame: 43),
            ], instruments: [instrument], settings: settings, frames: 50
        ))
        XCTAssertTrue(SIDPitchGestureStudy(capture: capture).observations.allSatisfy { !$0.legatoCandidate })
        XCTAssertEqual(SIDSoundImport(capture: capture).notes.count, 2)
    }

    func testLinearPitchAfterANoiseAttackIsStillMeasured() throws {
        let capture = try XCTUnwrap(SIDReperformance.capture(
            notes: [.init(frame: 0, voice: 0, instrument: 0, midiNote: 60)],
            instruments: [instrument], settings: settings, frames: 60
        ))
        let modified = SIDRegisterCapture(calls: capture.calls.enumerated().map { index, writes in
            writes.map { write in
                var copy = write
                let frequency = 10_000 - index * 24
                if copy.register == SIDRegister.frequencyLow { copy.value = UInt8(truncatingIfNeeded: frequency) }
                if copy.register == SIDRegister.frequencyHigh { copy.value = UInt8(truncatingIfNeeded: frequency >> 8) }
                if copy.register == SIDRegister.control, index < 3 { copy.value = 0x81 }
                return copy
            }
        })
        let measured = try XCTUnwrap(SIDPitchGestureStudy(capture: modified).observations.first)
        XCTAssertEqual(measured.kind, .frequencyLinear)
        XCTAssertEqual(measured.segments.first?.firstCall, 3)
    }

    func testLegacyNotesStillDecodeWithoutArticulation() throws {
        let data = Data(#"{"frame":0,"voice":0,"instrument":0,"midiNote":60}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(SIDReperformance.Note.self, from: data).pitchSlides)
    }
}
