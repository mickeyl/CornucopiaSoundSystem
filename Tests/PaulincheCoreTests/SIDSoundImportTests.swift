import XCTest
@testable import PaulincheCore

final class SIDSoundImportTests: XCTestCase {
    private static let plan: [(note: Int, held: Int, pause: Int)] = [
        (48, 70, 12), (55, 40, 6), (60, 90, 10), (52, 24, 4), (64, 130, 20),
    ]

    /// A tune of one instrument: notes of different pitch and length with
    /// pauses between, as the kernel plays them.
    private func tune(of instrument: SIDInstrument) -> SIDRegisterCapture {
        var notes: [SIDReperformance.Note] = []
        var frame = 4
        for entry in Self.plan {
            notes.append(SIDReperformance.Note(
                frame: frame, voice: 1, instrument: 0, midiNote: entry.note, releaseFrame: frame + entry.held
            ))
            frame += entry.held + entry.pause
        }
        return SIDReperformance.capture(
            notes: notes, instruments: [instrument], settings: SIDSongSettings(hardRestart: .off), frames: frame
        )!
    }

    private func factoryInstrument(_ name: String) -> SIDInstrument {
        SIDFactoryLibrary.entries.first { $0.instrument.name == name }!.instrument
    }

    func testDriftingChordLoopsAfterAttackButPlainSweepDoesNot() throws {
        func fit(_ chord: [Int], drift: Int) -> SIDSoundImport {
            var calls: [[SIDRegisterWrite]] = []
            for frame in 0..<90 {
                let frequency = chord[frame % chord.count] + frame * drift
                calls.append([
                    .init(register: SIDRegister.frequencyLow, value: UInt8(truncatingIfNeeded: frequency)),
                    .init(register: SIDRegister.frequencyHigh, value: UInt8(frequency >> 8)),
                    .init(register: SIDRegister.control, value: frame == 0 ? 0x11 : 0x21),
                    .init(register: SIDRegister.sustainRelease, value: 0xf6),
                ])
            }
            return SIDSoundImport(capture: .init(calls: calls))
        }

        for drift in [-16, 16] {
            let result = fit([8200, 6200, 5100, 4100, 4100], drift: drift)
            let sequence = try XCTUnwrap(result.sounds.first?.instrument.sequence)
            let loop = try XCTUnwrap(sequence.loopStart)
            XCTAssertGreaterThan(loop, 0)
            XCTAssertEqual(sequence.steps.count - loop, 5)
            let played = try XCTUnwrap(result.playback())
            let tail = played.frames.suffix(20).map { $0.voice(0).frequency }
            XCTAssertGreaterThanOrEqual(Set(tail).count, 3)
            XCTAssertEqual(Array(tail.prefix(15)), Array(tail.suffix(15)))
        }
        XCTAssertNil(fit([5000], drift: 32).sounds.first?.instrument.sequence.loopStart)
    }

    func testEveryFactoryInstrumentComesBackAsOneSoundThatRepeatsEveryCall() {
        for entry in SIDFactoryLibrary.entries where entry.instrument.sequence.opensGate {
            let result = SIDSoundImport(capture: tune(of: entry.instrument))

            XCTAssertEqual(result.sounds.count, 1, entry.instrument.name)
            XCTAssertEqual(result.score.whole.matching, result.score.whole.compared, entry.instrument.name)
            XCTAssertGreaterThan(result.score.whole.compared, 200, entry.instrument.name)
        }
    }

    func testCompactRestartingPulseLoopBeatsTruncatedCrossNoteRun() throws {
        let table = SIDPulseTable(segments: [
            .move(delta: 0, calls: 22), .move(delta: 7, calls: 1),
            .move(delta: 23, calls: 1), .move(delta: -41, calls: 1), .move(delta: 12, calls: 1),
        ], loopStart: 1)
        let tones = [1000, 1008, 1016].map {
            SIDInstrument(name: "Restarting pulse", adsr: .init(attack: 0, decay: 0, sustain: 12, release: 0),
                          baseWaveform: .pulse, pulseWidth: $0, pulseTable: table)
        }
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: [
            .init(frame: 0, voice: 0, instrument: 0, midiNote: 60),
            .init(frame: 131, voice: 0, instrument: 1, midiNote: 64),
            .init(frame: 242, voice: 0, instrument: 2, midiNote: 67),
        ], instruments: tones, settings: SIDSongSettings(hardRestart: .off), frames: 395))
        let result = SIDSoundImport(capture: capture)
        XCTAssertEqual(result.sounds.count, 1)
        let fitted = try XCTUnwrap(result.sounds.first?.instrument.pulseTable)
        XCTAssertFalse(fitted.continuesAcrossNotes)
        XCTAssertNotNil(fitted.loopStart)
        XCTAssertLessThan(fitted.segments.count, 64)
        XCTAssertEqual(result.score.pulseWidth.share, 1)
        let audition = try XCTUnwrap(SIDSoundAudition(sound: result.sounds[0], settings: result.settings).fitted)
        let widths = audition.frames.dropFirst(SIDSoundAudition.leadCalls + 100).map { $0.voice(0).pulseWidth }
        XCTAssertGreaterThan(Set(widths).count, 1)
    }

    func testTheNotesAreTheOnesTheTunePlayed() {
        for name in ["Saw Lead", "Major Chord", "Octave Blip Lead"] {
            let result = SIDSoundImport(capture: tune(of: factoryInstrument(name)))

            XCTAssertEqual(result.notes.map(\.midiNote), Self.plan.map(\.note), name)
            XCTAssertEqual(result.notes.map(\.voice), [1, 1, 1, 1, 1], name)
        }
    }

    func testAnInstrumentComesBackWithItsParts() throws {
        let lead = try XCTUnwrap(SIDSoundImport(capture: tune(of: factoryInstrument("Saw Lead"))).sounds.first)
        XCTAssertEqual(lead.instrument.adsr, factoryInstrument("Saw Lead").adsr)
        XCTAssertEqual(lead.instrument.baseWaveform, .sawtooth)
        let vibrato = try XCTUnwrap(lead.instrument.vibrato)
        let original = try XCTUnwrap(factoryInstrument("Saw Lead").vibrato)
        XCTAssertEqual(vibrato.delayCalls, original.delayCalls)
        XCTAssertEqual(vibrato.halfPeriodCalls, original.halfPeriodCalls)
        XCTAssertEqual(Double(vibrato.step), Double(original.step), accuracy: 1)

        let chord = try XCTUnwrap(SIDSoundImport(capture: tune(of: factoryInstrument("Major Chord"))).sounds.first)
        XCTAssertEqual(chord.instrument.sequence, factoryInstrument("Major Chord").sequence)

        let wobble = try XCTUnwrap(SIDSoundImport(capture: tune(of: factoryInstrument("Wobble Bass"))).sounds.first)
        XCTAssertEqual(wobble.instrument.filterProgram?.table?.continuesAcrossNotes, true)
        XCTAssertNotNil(wobble.instrument.filterProgram?.table?.loopStart)
        XCTAssertTrue(wobble.instrument.filterRouted)

        let free = try XCTUnwrap(SIDSoundImport(capture: tune(of: factoryInstrument("Free PWM Lead"))).sounds.first)
        XCTAssertEqual(free.instrument.pulseTable?.continuesAcrossNotes, true)
    }

    /// A tune of one instrument that is off the note is a tune with a
    /// tuning of its own, so the detuned instrument plays against two
    /// voices that are in tune.
    func testADetunedInstrumentComesBackWithItsFineTune() throws {
        for name in ["Triangle Flute", "Saw Lead", "Major Chord"] {
            for fineTune in [-64, 48] {
                var detuned = factoryInstrument(name)
                detuned.fineTune = fineTune
                var notes: [SIDReperformance.Note] = []
                var frame = 4
                for entry in Self.plan {
                    for voice in 0..<3 {
                        notes.append(SIDReperformance.Note(
                            frame: frame, voice: voice, instrument: voice == 1 ? 1 : 0,
                            midiNote: entry.note + voice * 7, releaseFrame: frame + entry.held
                        ))
                    }
                    frame += entry.held + entry.pause
                }
                let capture = SIDReperformance.capture(
                    notes: notes,
                    instruments: [factoryInstrument("Pulse Bass"), detuned],
                    settings: SIDSongSettings(hardRestart: .off),
                    frames: frame
                )!

                let result = SIDSoundImport(capture: capture)

                XCTAssertEqual(result.tuningOffset, 0, name)
                XCTAssertEqual(result.sounds.map(\.instrument.fineTune), [0, fineTune], name)
                XCTAssertEqual(result.score.whole.matching, result.score.whole.compared, name)
            }
        }
    }

    func testAGateThatClosesAtTheSamePlaceInEveryNoteBelongsToTheInstrument() throws {
        let kick = SIDProjectTemplate.starterInstruments().first { $0.name == "Kick" }!
        let sound = try XCTUnwrap(SIDSoundImport(capture: tune(of: kick)).sounds.first)

        XCTAssertNil(sound.heldCalls)
        XCTAssertEqual(sound.instrument.sequence.steps.last?.gate, false)

        let lead = try XCTUnwrap(SIDSoundImport(capture: tune(of: factoryInstrument("Saw Lead"))).sounds.first)
        XCTAssertEqual(lead.heldCalls, 70)
        XCTAssertTrue(lead.instrument.sequence.steps.allSatisfy(\.gate))
    }

    func testNoiseThatFollowsTheNoteIsOneSoundAndFixedNoiseIsADrum() throws {
        let wind = try XCTUnwrap(SIDSoundImport(capture: tune(of: factoryInstrument("Wind"))).sounds.first)
        XCTAssertTrue(wind.instrument.sequence.steps.allSatisfy {
            if case .relative = $0.pitch { true } else { false }
        })

        let hat = SIDProjectTemplate.starterInstruments().first { $0.name == "Hat" }!
        let imported = try XCTUnwrap(SIDSoundImport(capture: tune(of: hat)).sounds.first)
        XCTAssertEqual(imported.instrument.sequence.steps.first?.pitch, .absolute(midiNote: 104))
    }

    func testATuneWithItsOwnTuningIsMeasuredAgainstThatTuning() {
        let capture = tune(of: factoryInstrument("Triangle Flute"))
        let sharp = capture.retuned(byCents: 40)

        let result = SIDSoundImport(capture: sharp)

        XCTAssertEqual(Double(result.tuningOffset), 0.4 * 256, accuracy: 12)
        XCTAssertTrue(result.remarks.contains { if case .tuning = $0 { true } else { false } })
        XCTAssertEqual(result.notes.map(\.midiNote), Self.plan.map(\.note))
        XCTAssertGreaterThan(result.score.pitch.share, 0.95)
    }

    func testATuneThatFiltersNoVoiceLeavesItsRestingFilterToTheSong() {
        let resting = SIDFilterSetting(cutoff: 0, resonance: 0, mode: [])
        let capture = SIDReperformance.capture(
            notes: [SIDReperformance.Note(frame: 4, voice: 0, instrument: 0, midiNote: 57, releaseFrame: 40)],
            instruments: [factoryInstrument("Saw Lead")],
            settings: SIDSongSettings(hardRestart: .off, idleFilter: resting),
            frames: 80
        )!

        let result = SIDSoundImport(capture: capture)

        XCTAssertEqual(result.settings.idleFilter, resting)
        XCTAssertEqual(result.playback()?.frames.last?.filter, capture.frames.last?.filter)
    }

    func testTheSongHoldsTheInstrumentsAndPlaysEachOnce() throws {
        let result = SIDSoundImport(capture: tune(of: factoryInstrument("Filter Bass")), namePrefix: "Tune")
        let song = result.song(title: "Tune (sounds)")

        XCTAssertEqual(song.instruments.count, result.sounds.count)
        XCTAssertEqual(song.patterns.count, result.sounds.count)
        XCTAssertEqual(song.instruments.first?.name, "Tune 01")
        let compilation = SIDProgramCompiler.compile(song: song)
        XCTAssertNotNil(compilation.program)
        XCTAssertTrue(compilation.errors.isEmpty)
        let cell = song.patterns[0].rows[0].cells[1]
        XCTAssertEqual(cell.note?.midiNote, result.sounds[0].note)
        XCTAssertEqual(cell.instrument, 0)
    }

    func testANoteHeldLongerThanASoundIsFollowedIsComparedAsFarAsItIsKnown() {
        let held = SIDTraceSegmenter.longestSound + 150
        let notes = [
            SIDReperformance.Note(frame: 4, voice: 0, instrument: 0, midiNote: 57, releaseFrame: 4 + held),
            SIDReperformance.Note(frame: 30 + held, voice: 0, instrument: 0, midiNote: 60, releaseFrame: 60 + held),
        ]
        let capture = SIDReperformance.capture(
            notes: notes,
            instruments: [factoryInstrument("Triangle Flute")],
            settings: SIDSongSettings(hardRestart: .off),
            frames: 100 + held
        )!

        let result = SIDSoundImport(capture: capture)

        XCTAssertEqual(result.sounds.count, 1)
        XCTAssertEqual(result.score.whole.compared, SIDTraceSegmenter.longestSound + 30)
        XCTAssertEqual(result.score.whole.matching, result.score.whole.compared)
    }

    func testTwoInstrumentsOfATuneStayTwoSounds() {
        let instruments = [factoryInstrument("Saw Lead"), factoryInstrument("Pulse Bass")]
        var notes: [SIDReperformance.Note] = []
        for index in 0..<8 {
            notes.append(SIDReperformance.Note(
                frame: 2 + index * 40, voice: index % 2, instrument: index % 2,
                midiNote: 40 + index * 3, releaseFrame: 30 + index * 40
            ))
        }
        let capture = SIDReperformance.capture(
            notes: notes, instruments: instruments, settings: SIDSongSettings(hardRestart: .off), frames: 340
        )!

        let result = SIDSoundImport(capture: capture)

        XCTAssertEqual(result.sounds.count, 2)
        XCTAssertEqual(result.sounds.map(\.occurrences), [4, 4])
        XCTAssertEqual(result.score.whole.matching, result.score.whole.compared)
    }
}

private extension SIDRegisterCapture {
    /// The same writes with every frequency moved by `cents`.
    func retuned(byCents cents: Double) -> SIDRegisterCapture {
        let factor = pow(2, cents / 1_200)
        return SIDRegisterCapture(calls: calls.map { writes in
            var writes = writes
            for voice in 0..<SIDVoiceLayout.chipVoiceCount {
                let low = UInt8(voice) * SIDRegister.voiceStride + SIDRegister.frequencyLow
                guard let lowIndex = writes.lastIndex(where: { $0.register == low }),
                      let highIndex = writes.lastIndex(where: { $0.register == low + 1 }) else { continue }
                let frequency = Double(UInt16(writes[lowIndex].value) | UInt16(writes[highIndex].value) << 8)
                let moved = UInt16((frequency * factor).rounded())
                writes[lowIndex].value = UInt8(truncatingIfNeeded: moved)
                writes[highIndex].value = UInt8(truncatingIfNeeded: moved >> 8)
            }
            return writes
        })
    }
}
