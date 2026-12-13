import XCTest
@testable import PaulincheCore

final class SIDPerformanceLegatoTests: XCTestCase {
    private let settings = SIDSongSettings(hardRestart: .off)
    private var tone: SIDInstrument {
        SIDInstrument(name: "Tone", adsr: .init(attack: 0, decay: 0, sustain: 12, release: 0), baseWaveform: .sawtooth)
    }

    private func phrase(frame: Int = 0, release: Int = 100) -> SIDReperformance.Note {
        .init(frame: frame, voice: 0, instrument: 0, midiNote: 60, releaseFrame: release,
              pitchSlides: [.init(firstCall: 1, calls: 60, rate: -1, stride: 2)],
              legatoNotes: [.init(firstCall: 24, midiNote: 58)])
    }

    func testLongLeadKeepsDelayedVibratoAndInternalMelodyOnTheTrackerGrid() throws {
        var lead = tone
        lead.baseWaveform = .pulse
        lead.vibrato = SIDVibrato(delayCalls: 12, halfPeriodCalls: 6, step: 16)
        let changes = [64, 67, 62, 60].enumerated().map {
            SIDReperformance.LegatoNote(firstCall: 126 + 30 * $0.offset, midiNote: $0.element)
        }
        let notes = [SIDReperformance.Note(frame: 0, voice: 0, instrument: 0, midiNote: 60,
                                          releaseFrame: 228, legatoNotes: changes)]
            + (0..<40).map { SIDReperformance.Note(frame: $0 * 6, voice: 1, instrument: 1, midiNote: 48) }
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: notes, instruments: [lead, tone],
                                                             settings: settings, frames: 240))
        let result = SIDSoundImport(capture: capture)
        let note = try XCTUnwrap(result.notes.first { $0.voice == 0 })
        XCTAssertEqual(note.legatoNotes, changes)
        let fitted = result.sounds[note.instrument].instrument
        XCTAssertEqual(fitted.vibrato?.halfPeriodCalls, 6)
        XCTAssertEqual(fitted.vibrato?.delayCalls, 12)
        let sketch = try SIDSongSketch(imported: result, title: "Lead")
        XCTAssertEqual(sketch.song.speed, 6)
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: sketch.song).program)
        let played = SIDRegisterCapture(program: program, calls: 240)
        for call in 0..<228 {
            XCTAssertEqual(played.frames[call].voice(0).frequency, capture.frames[call].voice(0).frequency, accuracy: 40)
            XCTAssertEqual(played.opensGate(voice: 0, frame: call), call == 0)
        }
    }

    func testHostArticulationMatchesNativeSlideRowsAndLegatoWithoutRetrigger() throws {
        var song = SIDSongFixture.song(instruments: [.sid(tone)], speed: 2, settings: settings)
        for row in 0..<12 {
            song.patterns[0].rows[row].cells[0] = PatternCell(
                note: row == 0 ? Note(.c, octave: 4) : nil, instrument: row == 0 ? 0 : nil,
                effect: .init(code: "2", argument: 1)
            )
        }
        song.patterns[0].rows[12].cells[0] = PatternCell(note: Note(.aSharp, octave: 3), effect: .init(code: "L"))
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)
        let native = SIDRegisterCapture(program: program, calls: 32)
        let host = try XCTUnwrap(SIDReperformance.capture(notes: [phrase()], instruments: [tone], settings: settings, frames: 32))
        XCTAssertEqual(host.frames.map { $0.voice(0) }, native.frames.map { $0.voice(0) })
        XCTAssertFalse(host.opensGate(voice: 0, frame: 24))
        XCTAssertEqual(host.frames[24].voice(0).frequency, host.frames[31].voice(0).frequency)
    }

    func testGlideAndInternalNoteAreRemovedBeforeGroupingWithASteadyCounterexample() throws {
        let capture = try XCTUnwrap(SIDReperformance.capture(
            notes: [phrase(), .init(frame: 120, voice: 0, instrument: 0, midiNote: 65, releaseFrame: 170)],
            instruments: [tone], settings: settings, frames: 190
        ))
        let result = SIDSoundImport(capture: capture)
        XCTAssertEqual(result.sounds.count, 1)
        XCTAssertEqual(result.notes.count, 2)
        XCTAssertEqual(result.notes.first?.legatoNotes, [.init(firstCall: 24, midiNote: 58)])
        XCTAssertEqual(result.notes.first?.pitchSlides?.first?.stride, 2)
        XCTAssertEqual(result.performanceScore.pitch.share, 1)
        XCTAssertLessThan(result.score.pitch.share, result.performanceScore.pitch.share)
        let sound = try XCTUnwrap(result.sounds.first)
        XCTAssertEqual(sound.instrument.sequence.steps.count, 1)
        let audition = try XCTUnwrap(SIDSoundAudition(sound: sound, settings: settings, includesPerformanceSlides: true).fitted)
        XCTAssertEqual(audition.frames[SIDSoundAudition.leadCalls + 24].voice(0).frequency,
                       capture.frames[24].voice(0).frequency)
    }

    func testNoSteadyCounterexampleMeansNoAutomaticSeparation() throws {
        let capture = try XCTUnwrap(SIDReperformance.capture(notes: [phrase()], instruments: [tone], settings: settings, frames: 100))
        XCTAssertTrue(SIDSoundImport(capture: capture).notes.allSatisfy { $0.legatoNotes == nil })
    }

    func testPeriodicTailIsPerformanceAndReplaysAcrossItsWholeHeldDuration() throws {
        for held in [41, 100] {
            var note = phrase(release: held)
            let motif = [32, 64, 32, 0, -16, 0]
            var previous = 0
            for call in 25..<held {
                let offset = motif[(call - 25) % motif.count]
                let rate = (offset - previous) / 16
                if rate != 0 { note.pitchSlides?.append(.init(firstCall: call, calls: 1, rate: rate)) }
                previous = offset
            }
            let capture = try XCTUnwrap(SIDReperformance.capture(
                notes: [note, .init(frame: 120, voice: 0, instrument: 0, midiNote: 65, releaseFrame: 170)],
                instruments: [tone], settings: settings, frames: 190
            ))
            let result = SIDSoundImport(capture: capture)
            XCTAssertEqual(result.sounds.count, 1)
            let performed = try XCTUnwrap(result.notes.first)
            if held == 41 {
                // Less than three periods is evidence of no reusable motif.
                XCTAssertEqual(performed.pitchSlides?.count, 1)
            } else {
                XCTAssertGreaterThan(performed.pitchSlides?.count ?? 0, 1)
                XCTAssertEqual(result.performanceScore.pitch.share, 1)
                let sound = try XCTUnwrap(result.sounds.first)
                XCTAssertNil(sound.instrument.vibrato)
                XCTAssertEqual(sound.instrument.sequence.steps.count, 1)
                let audition = try XCTUnwrap(SIDSoundAudition(sound: sound, settings: settings, includesPerformanceSlides: true).fitted)
                for call in 24..<held {
                    XCTAssertEqual(audition.frames[SIDSoundAudition.leadCalls + call].voice(0).frequency,
                                   capture.frames[call].voice(0).frequency)
                }
            }
        }
    }

    func testDelayedUpwardGlideAndOrnamentRemainOneInstrument() throws {
        var note = SIDReperformance.Note(frame: 0, voice: 0, instrument: 0, midiNote: 60, releaseFrame: 110,
                                        pitchSlides: [.init(firstCall: 25, calls: 23, rate: 2, stride: 3)],
                                        legatoNotes: [.init(firstCall: 48, midiNote: 62)])
        let motif = [0, 32, 64, 32, 0, -16]
        var previous = 0
        for call in 49..<110 {
            let offset = motif[(call - 49) % motif.count]
            let rate = (offset - previous) / 16
            if rate != 0 { note.pitchSlides?.append(.init(firstCall: call, calls: 1, rate: rate)) }
            previous = offset
        }
        let capture = try XCTUnwrap(SIDReperformance.capture(
            notes: [note, .init(frame: 120, voice: 0, instrument: 0, midiNote: 65, releaseFrame: 170)],
            instruments: [tone], settings: settings, frames: 190))
        let result = SIDSoundImport(capture: capture)
        XCTAssertEqual(result.sounds.count, 1)
        XCTAssertEqual(result.notes.first?.legatoNotes, [.init(firstCall: 48, midiNote: 62)])
        XCTAssertEqual(result.notes.first?.pitchSlides?.first?.firstCall, 25)
        XCTAssertEqual(result.notes.first?.pitchSlides?.first?.stride, 3)
        XCTAssertEqual(result.performanceScore.pitch.share, 1)
    }

    func testLaterOnsetAndReleaseCancelPendingInternalNotes() throws {
        for end in [10, 24] {
            let capture = try XCTUnwrap(SIDReperformance.capture(
                notes: [phrase(release: end), .init(frame: 12, voice: 0, instrument: 0, midiNote: 70)],
                instruments: [tone], settings: settings, frames: 40
            ))
            XCTAssertEqual(capture.frames[24].voice(0).frequency, capture.frames[12].voice(0).frequency)
            let release = try XCTUnwrap(SIDReperformance.capture(notes: [phrase(release: end)], instruments: [tone], settings: settings, frames: 40))
            XCTAssertFalse(release.frames[24].voice(0).isGated)
        }
    }

    func testLegacySlideAndNoteDecodeWithoutNewFields() throws {
        let slide = try JSONDecoder().decode(SIDReperformance.PitchSlide.self, from: Data("{\"firstCall\":1,\"calls\":4,\"rate\":2}".utf8))
        XCTAssertNil(slide.stride)
        XCTAssertEqual(slide.offset(at: 4), 128)
        let note = try JSONDecoder().decode(SIDReperformance.Note.self, from: Data("{\"frame\":0,\"voice\":0,\"instrument\":0,\"midiNote\":60}".utf8))
        XCTAssertNil(note.legatoNotes)
    }
}
