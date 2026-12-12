import XCTest
@testable import PaulincheCore

final class SIDLongModulationImportTests: XCTestCase {
    private func importTone(_ tone: SIDInstrument, frames: Int = 900) -> (SIDRegisterCapture, SIDSoundImport) {
        let capture = SIDReperformance.capture(notes: [.init(frame: 0, voice: 0, instrument: 0,
            midiNote: 60, releaseFrame: frames - 50)], instruments: [tone],
            settings: .init(hardRestart: .off), frames: frames)!
        return (capture, SIDSoundImport(capture: capture))
    }

    func testWideVibratoDoesNotBecomeAClippedSemitoneSequence() throws {
        var tone = SIDFactoryLibrary.entries.first { $0.instrument.name == "Saw Lead" }!.instrument
        tone.vibrato = SIDVibrato(delayCalls: 12, halfPeriodCalls: 8, step: 80)
        let (source, imported) = importTone(tone)
        let sound = try XCTUnwrap(imported.sounds.first)
        let vibrato = try XCTUnwrap(sound.instrument.vibrato)
        XCTAssertEqual(vibrato.halfPeriodCalls, 8)
        XCTAssertEqual(vibrato.step, 80, accuracy: 2)
        XCTAssertFalse(sound.hasTruncatedSequence)
        XCTAssertEqual(sound.instrument.sequence.steps.count, 1)
        XCTAssertGreaterThan(imported.score.pitch.share, 0.99)
        let played = try XCTUnwrap(imported.playback())
        let wanted = Array(source.frames[600..<800]).map { $0.voice(0).frequency }
        let actual = Array(played.frames[600..<800]).map { $0.voice(0).frequency }
        XCTAssertGreaterThan(Int(actual.max()!) - Int(actual.min()!), (Int(wanted.max()!) - Int(wanted.min()!)) * 95 / 100)
    }

    func testVibratoStartingAfterCall200IsStillFitted() throws {
        var tone = SIDFactoryLibrary.entries.first { $0.instrument.name == "Saw Lead" }!.instrument
        tone.vibrato = SIDVibrato(delayCalls: 224, halfPeriodCalls: 8, step: 12)
        let (_, imported) = importTone(tone)
        let fitted = try XCTUnwrap(imported.sounds.first?.instrument.vibrato)
        XCTAssertEqual(fitted.delayCalls, 224, accuracy: 1)
        XCTAssertEqual(fitted.step, 12, accuracy: 1)
        XCTAssertGreaterThan(imported.score.pitch.share, 0.99)
    }

    func testDiscreteArpeggioIsNotWideVibrato() {
        let pitches: [Int?] = (0..<300).map { 60 * 256 + [0, 4, 7, 4][$0 / 4 % 4] * 256 }
        XCTAssertNil(SIDVibratoRegion.find(pitches: pitches, held: pitches.count))
    }

    func testWideVibratoFitKeepsDifferentPulseProgramsSeparate() throws {
        var first = SIDFactoryLibrary.entries.first { $0.instrument.name == "Saw Lead" }!.instrument
        first.baseWaveform = .pulse
        first.vibrato = SIDVibrato(delayCalls: 12, halfPeriodCalls: 8, step: 80)
        first.pulseTable = SIDPulseTable(segments: [.move(delta: 0, calls: 9),
            .move(delta: 10, calls: 50), .move(delta: -10, calls: 50)], loopStart: 1)
        var second = first
        second.vibrato?.delayCalls = 24
        second.pulseTable?.segments[0] = .move(delta: 0, calls: 19)
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60, releaseFrame: 550),
            .init(frame: 600, voice: 0, instrument: 1, midiNote: 60, releaseFrame: 1150)
        ], instruments: [first, second], settings: .init(hardRestart: .off), frames: 1200))
        let imported = SIDSoundImport(capture: capture)
        XCTAssertEqual(imported.sounds.count, 2)
        XCTAssertEqual(imported.score.pulseWidth.share, 1)
        XCTAssertGreaterThan(imported.score.pitch.share, 0.99)
    }

    func testNarrowVibratoKeepsItsOriginalNoteCodes() throws {
        var tone = SIDFactoryLibrary.entries.first { $0.instrument.name == "Saw Lead" }!.instrument
        tone.vibrato = SIDVibrato(delayCalls: 12, halfPeriodCalls: 8, step: 12)
        let (source, _) = importTone(tone)
        let performance = try XCTUnwrap(SIDTraceSegmenter.performances(in: source).first)
        let traits = SIDSoundTraits(performance: performance, tuningOffset: 0)
        XCTAssertNil(traits.vibratoRegion)
        XCTAssertEqual(Set(traits.codes.map(\.pitch)).count, 1)
    }

    func testLongPulseLoopIsRecognisedBeyond512Calls() throws {
        let original = SIDPulseTable.triangle(from: 1500, minimum: 500, maximum: 2500, speed: 2)
        let values = [1500] + original.values(from: 1500, calls: 5000)
        let fitted = try XCTUnwrap(SIDPulseTable.fitted(to: SIDPulseTable.changes(between: values)))
        XCTAssertNotNil(fitted.loopStart)
        XCTAssertLessThan(fitted.segments.count, 32)
        let actual = fitted.values(from: 1500, calls: 12000)
        let expected = original.values(from: 1500, calls: 12000)
        XCTAssertNil(zip(actual, expected).enumerated().first { $0.element.0 != $0.element.1 }?.offset)
    }

    func testLongRoundedPWMContourIsCompleteWithinErrorBound() throws {
        let values = (0..<950).map { call in 1600 + Int(220 * sin(Double(call) / 80)) }
        let fitted = try XCTUnwrap(SIDPulseTable.fitted(to: SIDPulseTable.changes(between: values)))
        let actual = [values[0]] + fitted.values(from: values[0], calls: values.count - 1)
        XCTAssertLessThanOrEqual(fitted.segments.count, 64)
        XCTAssertTrue(zip(values, actual).allSatisfy { abs($0 - $1) <= 8 })
        XCTAssertGreaterThan(Set(actual.suffix(100)).count, 30)
    }

    func testALongSweepThatStopsDoesNotBecomeAnEndlessRamp() throws {
        let values = Array(500...1400) + Array(repeating: 1400, count: 800)
        let fitted = try XCTUnwrap(SIDPulseTable.fitted(to: SIDPulseTable.changes(between: values)))
        let actual = fitted.values(from: values[0], calls: 4000)
        XCTAssertEqual(Array(actual.prefix(values.count - 1)), Array(values.dropFirst()))
        XCTAssertEqual(Set(actual.suffix(1000)), [1400])
    }

    func testLongPulseAndFilterSurviveTheCompleteImportAndKernel() throws {
        var tone = SIDFactoryLibrary.entries.first { $0.instrument.name == "Saw Lead" }!.instrument
        tone.baseWaveform = .pulse
        tone.vibrato = nil
        tone.pulseWidth = 1000
        tone.pulseTable = SIDPulseTable(segments: [.move(delta: 1, calls: 255),
            .move(delta: 1, calls: 255), .move(delta: -1, calls: 255)])
        tone.filterRouted = true
        tone.filterProgram = .sweep(from: .init(cutoff: 200, resonance: 10, mode: .lowPass), to: 1800, speed: 2)
        let (_, imported) = importTone(tone)
        XCTAssertEqual(imported.score.pulseWidth.share, 1)
        XCTAssertEqual(imported.score.filter.share, 1)
        let played = try XCTUnwrap(imported.playback())
        XCTAssertEqual(played.frames[800].filter.cutoff, 1800)
        XCTAssertEqual(played.frames[800].voice(0).pulseWidth, 1255)
    }

    func testContinuingPulseFitUsesOnlyCapturedFramesOfLongHeldNotes() throws {
        var tone = SIDFactoryLibrary.entries.first { $0.instrument.name == "Saw Lead" }!.instrument
        tone.baseWaveform = .pulse
        tone.vibrato = nil
        tone.pulseWidth = 1000
        tone.pulseTable = SIDPulseTable.triangle(from: 1000, minimum: 500, maximum: 1500, speed: 5)
            .continuingAcrossNotes()
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60, releaseFrame: 1100),
            .init(frame: 1170, voice: 0, instrument: 0, midiNote: 64, releaseFrame: 2270),
            .init(frame: 2340, voice: 0, instrument: 0, midiNote: 67, releaseFrame: 3440)
        ], instruments: [tone], settings: .init(hardRestart: .off), frames: 3500))
        let performances = SIDTraceSegmenter.performances(in: capture)
        XCTAssertEqual(performances.count, 3)
        XCTAssertTrue(performances.allSatisfy { $0.heldFrames > $0.frames.count })
        XCTAssertEqual(Set(performances.map { $0.frames[0].voice.pulseWidth }).count, 3)

        let imported = SIDSoundImport(capture: capture)
        XCTAssertEqual(imported.sounds.count, 1)
        XCTAssertEqual(imported.score.pulseWidth.share, 1)
        XCTAssertEqual(imported.score.pulseWidth.compared, performances.reduce(0) { $0 + $1.frames.count })
    }

    func testLongFilterKeepsModeAndResonanceAndItsEntireContour() throws {
        let settings = (0..<950).map { call in SIDFilterSetting(cutoff: 900 + Int(300 * sin(Double(call) / 70)),
            resonance: call < 450 ? 7 : 12, mode: call < 450 ? .lowPass : .bandPass) }
        var changes = SIDFilterTable.changes(between: settings.map(\.cutoff))
        changes[449] = .set(settings[450])
        let fitted = try XCTUnwrap(SIDFilterTable.fitted(to: changes))
        let actual = [settings[0].cutoff] + fitted.values(from: settings[0].cutoff, calls: settings.count - 1)
        XCTAssertTrue(zip(settings, actual).allSatisfy { abs($0.cutoff - $1) <= 8 })
        XCTAssertTrue(fitted.segments.contains(.set(settings[450])))
        XCTAssertGreaterThan(Set(actual.suffix(100)).count, 30)
    }
}
