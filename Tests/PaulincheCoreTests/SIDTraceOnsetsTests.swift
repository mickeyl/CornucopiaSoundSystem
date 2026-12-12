import XCTest
@testable import PaulincheCore

final class SIDTraceOnsetsTests: XCTestCase {
    private func phaseTone(loop: Bool = false) -> SIDInstrument {
        SIDInstrument(name: "Phase pulse", baseWaveform: .pulse,
            sequence: .init(steps: [.init(waveform: [], test: true), .init(pitch: .relative(semitones: 2)),
                .init(pitch: .relative(semitones: 0))], loopStart: loop ? 0 : 2))
    }

    /// Keep a generated note's TEST attack but remove only its gate-off
    /// preamble, as a player that restarts the oscillator with gate held.
    private func keepingGate(_ capture: SIDRegisterCapture, at starts: Set<Int>, voice: Int = 0) -> SIDRegisterCapture {
        .init(calls: capture.calls.enumerated().map { frame, writes in
            guard starts.contains(frame) else { return writes }
            return writes.filter { !($0.register == UInt8(voice * 7 + 4) && $0.value & 1 == 0) }
        })
    }

    func testKnownTESTAttacksSplitAnUnrepresentablePhraseAtOpenGate() throws {
        let tone = phaseTone()
        let notes: [SIDReperformance.Note] = [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60),
            .init(frame: 40, voice: 0, instrument: 0, midiNote: 64),
            .init(frame: 90, voice: 0, instrument: 0, midiNote: 67),
            .init(frame: 10, voice: 1, instrument: 0, midiNote: 48),
            .init(frame: 60, voice: 1, instrument: 0, midiNote: 52)
        ]
        let source = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [tone],
            settings: .init(hardRestart: .off), frames: 140))
        let capture = keepingGate(source, at: [40, 90])
        XCTAssertFalse(capture.opensGate(voice: 0, frame: 40))
        XCTAssertFalse(capture.opensGate(voice: 0, frame: 90))
        XCTAssertEqual(SIDTraceSegmenter.performances(in: capture, voice: 0).map(\.startFrame), [0, 40, 90])
        let imported = SIDSoundImport(capture: capture)
        XCTAssertEqual(imported.notes.count, notes.count)
        XCTAssertEqual(imported.sounds.count, 1)
        XCTAssertEqual(imported.score.whole.share, 1)
    }

    func testCompactTESTLoopRemainsOneInstrumentPerGateOpening() throws {
        let tone = phaseTone(loop: true)
        let source = try XCTUnwrap(SIDReperformance.capture(notes: [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60),
            .init(frame: 1100, voice: 0, instrument: 0, midiNote: 64)
        ], instruments: [tone], settings: .init(hardRestart: .off), frames: 2200))
        XCTAssertEqual(SIDTraceSegmenter.performances(in: source).map(\.startFrame), [0, 1100])
        XCTAssertEqual(SIDSoundImport(capture: source).sounds.count, 1)
    }

    func testKnownEnvelopeAndWaveformChangeSplitsWithoutGateOpening() throws {
        let pulse = SIDInstrument(name: "Pulse", adsr: .init(attack: 0, decay: 0, sustain: 12, release: 14), baseWaveform: .pulse)
        let noise = SIDInstrument(name: "Noise", adsr: .init(attack: 0, decay: 8, sustain: 8, release: 6), baseWaveform: .noise)
        let source = try XCTUnwrap(SIDReperformance.capture(notes: [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60),
            .init(frame: 20, voice: 0, instrument: 1, midiNote: 84),
            .init(frame: 0, voice: 1, instrument: 1, midiNote: 84),
            .init(frame: 50, voice: 1, instrument: 1, midiNote: 84)
        ], instruments: [pulse, noise], settings: .init(hardRestart: .off), frames: 80))
        let capture = keepingGate(source, at: [20])
        XCTAssertFalse(capture.opensGate(voice: 0, frame: 20))
        XCTAssertEqual(SIDTraceSegmenter.performances(in: capture, voice: 0).map(\.startFrame), [0, 20])
        let imported = SIDSoundImport(capture: capture)
        XCTAssertEqual(imported.sounds.count, 2)
        XCTAssertEqual(imported.score.envelope.share, 1)
    }

    func testEnvelopeMovementAloneDoesNotCreateAnotherNote() throws {
        let tone = SIDInstrument(name: "Pulse", adsr: .init(sustain: 8, release: 6), baseWaveform: .pulse)
        let other = SIDInstrument(name: "Other pulse", adsr: .init(sustain: 9, release: 8), baseWaveform: .pulse)
        let source = try XCTUnwrap(SIDReperformance.capture(notes: [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60),
            .init(frame: 50, voice: 0, instrument: 0, midiNote: 64),
            .init(frame: 0, voice: 1, instrument: 1, midiNote: 60),
            .init(frame: 50, voice: 1, instrument: 1, midiNote: 64)
        ], instruments: [tone, other], settings: .init(hardRestart: .off), frames: 100))
        let calls = source.calls.enumerated().map { frame, writes in
            writes + [.init(register: 6, value: frame >= 20 && frame < 50 ? 0x98 : 0x86)]
        }
        XCTAssertEqual(SIDTraceSegmenter.performances(in: .init(calls: calls), voice: 0).map(\.startFrame), [0, 50])
    }

    func testTESTResetsWithoutRepeatedKnownAttacksRemainUnsplit() throws {
        let source = try XCTUnwrap(SIDReperformance.capture(notes: [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60),
            .init(frame: 40, voice: 0, instrument: 0, midiNote: 64),
            .init(frame: 90, voice: 0, instrument: 0, midiNote: 67),
            .init(frame: 0, voice: 1, instrument: 1, midiNote: 60),
            .init(frame: 70, voice: 1, instrument: 1, midiNote: 64)
        ], instruments: [phaseTone(), SIDInstrument(name: "Saw", baseWaveform: .sawtooth)],
            settings: .init(hardRestart: .off), frames: 140))
        let capture = keepingGate(source, at: [40, 90])
        XCTAssertEqual(SIDTraceSegmenter.performances(in: capture, voice: 0).map(\.startFrame), [0])
    }
}
