import XCTest
@testable import PaulincheCore

final class SIDSoundAuditionTests: XCTestCase {
    private static let plan: [(note: Int, held: Int, pause: Int)] = [
        (48, 70, 12), (55, 40, 6), (60, 90, 10), (52, 24, 4), (64, 130, 20),
    ]
    private static let voice = 1
    private static let lead = SIDSoundAudition.leadCalls

    /// A tune of one instrument: notes of different pitch and length with
    /// pauses between, as the kernel plays them.
    private static func tune(of instrument: SIDInstrument) -> SIDRegisterCapture {
        var notes: [SIDReperformance.Note] = []
        var frame = 4
        for entry in plan {
            notes.append(SIDReperformance.Note(
                frame: frame, voice: voice, instrument: 0, midiNote: entry.note, releaseFrame: frame + entry.held
            ))
            frame += entry.held + entry.pause
        }
        return SIDReperformance.capture(
            notes: notes, instruments: [instrument], settings: SIDSongSettings(hardRestart: .off), frames: frame
        )!
    }

    /// Every factory instrument that sounds, and two starter drums, one of
    /// which closes its gate itself.
    private static let imports: [(name: String, result: SIDSoundImport)] = {
        var instruments = SIDFactoryLibrary.entries.map(\.instrument).filter(\.sequence.opensGate)
        instruments += SIDProjectTemplate.starterInstruments().filter { ["Kick", "Hat"].contains($0.name) }
        return instruments.map { ($0.name, SIDSoundImport(capture: tune(of: $0))) }
    }()

    private typealias Check = (
        _ name: String, _ sound: SIDSoundImport.Sound, _ result: SIDSoundImport, _ audition: SIDSoundAudition
    ) throws -> Void

    private func forEverySound(_ body: Check) rethrows {
        for (name, result) in Self.imports {
            XCTAssertFalse(result.sounds.isEmpty, name)
            for sound in result.sounds {
                try body(name, sound, result, SIDSoundAudition(sound: sound, settings: result.settings))
            }
        }
    }

    func testTheRecordedCaptureRepeatsTheExampleAfterTheLead() {
        forEverySound { name, sound, result, audition in
            let example = sound.example
            let frames = audition.recorded.frames
            XCTAssertEqual(frames.count, Self.lead + example.frames.count, name)
            guard frames.count == Self.lead + example.frames.count else { return }

            for (call, captured) in example.frames.enumerated() {
                let frame = frames[Self.lead + call]
                XCTAssertEqual(frame.voice(example.voice), captured.voice, "\(name), call \(call)")
                XCTAssertEqual(frame.filter, captured.filter, "\(name), call \(call)")
                for voice in 0..<SIDVoiceLayout.chipVoiceCount {
                    XCTAssertEqual(
                        frame.isRouted(voice: voice), voice == example.voice && captured.isRouted, "\(name), call \(call)"
                    )
                    guard voice != example.voice else { continue }
                    XCTAssertEqual(frame.voice(voice), SIDRegisterFrame().voice(voice), "\(name), call \(call)")
                }
            }
            XCTAssertEqual(Set(frames.map(\.masterVolume)), [result.settings.masterVolume], name)
        }
    }

    func testBothSidesRestThroughTheLeadAndOpenTheGateAfterIt() throws {
        try forEverySound { name, sound, result, audition in
            let fitted = try XCTUnwrap(audition.fitted, name)
            XCTAssertEqual(fitted.frames.count, audition.recorded.frames.count, name)

            for capture in [audition.recorded, fitted] {
                for call in 0..<Self.lead {
                    let frame = capture.frames[call]
                    XCTAssertEqual(capture.gateOpenings[call], 0, "\(name), call \(call)")
                    for voice in 0..<SIDVoiceLayout.chipVoiceCount {
                        XCTAssertFalse(frame.voice(voice).isGated, "\(name), call \(call)")
                        XCTAssertFalse(frame.isRouted(voice: voice), "\(name), call \(call)")
                    }
                    XCTAssertEqual(frame.filter, result.settings.idleFilter, "\(name), call \(call)")
                    XCTAssertEqual(frame.masterVolume, result.settings.masterVolume, "\(name), call \(call)")
                }
                XCTAssertTrue(capture.opensGate(voice: sound.example.voice, frame: Self.lead), name)
            }
        }
    }

    /// The two sides are compared as the import compares them, not register
    /// for register: the import leaves alone what cannot be heard, such as
    /// the pulse width of a voice that plays no pulse, and a pitch may be a
    /// little off (`SIDFitScore.pitchTolerance`).
    func testTheFittedSideRepeatsTheRecordedOneOverTheCallsTheImportCompares() throws {
        try forEverySound { name, sound, result, audition in
            let fitted = try XCTUnwrap(audition.fitted, name)
            let example = sound.example
            let voice = example.voice
            let compared = sound.heldCalls == nil
                ? example.frames.count
                : min(example.heldFrames, example.frames.count)

            var score = SIDFitScore()
            for call in 0..<compared {
                let recorded = audition.recorded.frames[Self.lead + call]
                let played = fitted.frames[Self.lead + call]
                score.count(
                    captured: CapturedSIDPerformance.Frame(
                        voice: recorded.voice(voice), filter: recorded.filter, isRouted: recorded.isRouted(voice: voice)
                    ),
                    played: played.voice(voice),
                    playedFilter: played.filter,
                    playedRouted: played.isRouted(voice: voice),
                    tuningOffset: result.tuningOffset,
                    profile: .c64PAL
                )
            }

            XCTAssertEqual(score.whole.compared, compared, name)
            XCTAssertEqual(score.control.matching, score.control.compared, name)
            XCTAssertEqual(score.envelope.matching, score.envelope.compared, name)
            XCTAssertEqual(score.pitch.matching, score.pitch.compared, name)
            // A table that carries on across notes is where the tune's
            // earlier notes left it when the example starts; alone on the
            // chip it starts at its head, so its course is not compared.
            if sound.instrument.pulseTable?.continuesAcrossNotes != true {
                XCTAssertEqual(score.pulseWidth.matching, score.pulseWidth.compared, name)
            }
            if sound.instrument.filterProgram?.table?.continuesAcrossNotes != true {
                XCTAssertEqual(score.filter.matching, score.filter.compared, name)
            }
        }
    }

    func testTheFittedNoteIsReleasedWhereTheTuneReleasedIt() throws {
        let lead = try XCTUnwrap(Self.imports.first { $0.name == "Saw Lead" }).result
        let sound = try XCTUnwrap(lead.sounds.first)
        let fitted = try XCTUnwrap(SIDSoundAudition(sound: sound, settings: lead.settings).fitted)

        XCTAssertEqual(sound.example.heldFrames, 130)
        XCTAssertTrue(fitted.frames[Self.lead + 129].voice(Self.voice).isGated)
        XCTAssertFalse(fitted.frames[Self.lead + 130].voice(Self.voice).isGated)
    }

    func testAnExampleHeldToItsEndIsNotReleased() throws {
        let result = try XCTUnwrap(Self.imports.first { $0.name == "Saw Lead" }).result
        var sound = try XCTUnwrap(result.sounds.first)
        // The tune's next note cut the sound off before its gate closed.
        sound.example.frames = Array(sound.example.frames.prefix(sound.example.heldFrames))

        let fitted = try XCTUnwrap(SIDSoundAudition(sound: sound, settings: result.settings).fitted)

        XCTAssertEqual(fitted.frames.count, Self.lead + sound.example.heldFrames)
        XCTAssertEqual(fitted.frames.last?.voice(sound.example.voice).isGated, true)
    }

    func testTheExampleNoteIsTheNoteTheExamplePlays() throws {
        forEverySound { name, sound, result, _ in
            let played = result.notes.first { $0.frame == sound.example.startFrame && $0.voice == sound.example.voice }
            XCTAssertEqual(sound.exampleNote, played?.midiNote, name)
        }
        // The longest note of the plan is its last.
        for name in ["Saw Lead", "Major Chord", "Octave Blip Lead"] {
            let result = try XCTUnwrap(Self.imports.first { $0.name == name }).result
            XCTAssertEqual(result.sounds.first?.exampleNote, 64, name)
        }
    }

    func testTheFittedSidePlaysWithoutHardRestart() throws {
        let result = try XCTUnwrap(Self.imports.first { $0.name == "Saw Lead" }).result
        let sound = try XCTUnwrap(result.sounds.first)
        var restarting = result.settings
        restarting.hardRestart = .short300

        XCTAssertEqual(
            SIDSoundAudition(sound: sound, settings: restarting).fitted,
            SIDSoundAudition(sound: sound, settings: result.settings).fitted
        )
    }

    func testTheLimitsNameWhatASoundAloneCannotRepeat() throws {
        var limitsOfInstrument: [String: [SIDSoundAudition.Limit]] = [:]
        forEverySound { name, sound, _, _ in
            limitsOfInstrument[name, default: []] += SIDSoundAudition.limits(of: sound)
        }

        XCTAssertEqual(limitsOfInstrument["Saw Lead"], [])
        XCTAssertEqual(limitsOfInstrument["Free PWM Lead"], [.tablesStartOver])
        XCTAssertEqual(limitsOfInstrument["Wobble Bass"], [.tablesStartOver])
        let ringOrSync = SIDFactoryLibrary.entries.map(\.instrument).filter { instrument in
            instrument.sequence.opensGate && instrument.sequence.steps.contains { $0.ring || $0.sync }
        }
        XCTAssertFalse(ringOrSync.isEmpty)
        for instrument in ringOrSync {
            XCTAssertEqual(limitsOfInstrument[instrument.name]?.contains(.partnerVoiceMissing), true, instrument.name)
        }
    }

    func testAnInstrumentThatDoesNotCompileLeavesTheRecordedSideAlone() throws {
        let result = try XCTUnwrap(Self.imports.first { $0.name == "Saw Lead" }).result
        var sound = try XCTUnwrap(result.sounds.first)
        let whole = SIDSoundAudition(sound: sound, settings: result.settings)
        sound.instrument.fineTune = SIDInstrument.fineTuneRange.upperBound + 1

        let audition = SIDSoundAudition(sound: sound, settings: result.settings)

        XCTAssertNil(audition.fitted)
        XCTAssertEqual(audition.recorded, whole.recorded)
    }
}
