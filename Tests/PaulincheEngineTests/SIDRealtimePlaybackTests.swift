import XCTest
import PaulincheCore
@testable import PaulincheEngine

/// SID songs through the realtime engine and the timing helpers around it.
final class SIDRealtimePlaybackTests: XCTestCase {
    private let callSeconds = 19_656.0 / 985_248.0

    private func fixtureSong(_ id: String) throws -> PaulincheSong {
        try XCTUnwrap(SIDPlayerParityFixtures.all().first { $0.id == id }).song
    }

    func testTheEnginePlaysASIDSong() async throws {
        let engine = RealtimePlaybackEngine()
        defer { engine.stop() }
        let song = try fixtureSong("sid-parity-modulation")

        try engine.play(song: song, loopMode: .arrangement)
        try await Task.sleep(for: .milliseconds(250))

        let playing = engine.consumeMeterSnapshot()
        XCTAssertTrue(engine.isPlaying)
        XCTAssertFalse(playing.isFinished)
        XCTAssertEqual(playing.levels.count, SIDVoiceLayout.channelCount)
        XCTAssertGreaterThan(playing.levels.max() ?? 0, 0)
        XCTAssertGreaterThan(playing.referenceElapsedSeconds, 0.1)

        XCTAssertTrue(engine.pause())
        try await Task.sleep(for: .milliseconds(40))
        let paused = engine.currentSnapshot()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(engine.currentSnapshot().referenceElapsedSeconds, paused.referenceElapsedSeconds, accuracy: 1e-9)

        XCTAssertTrue(try engine.resume())
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertGreaterThan(engine.currentSnapshot().referenceElapsedSeconds, paused.referenceElapsedSeconds)
    }

    func testALiveEditReachesThePlayingSIDSong() async throws {
        let engine = RealtimePlaybackEngine()
        defer { engine.stop() }
        var song = try fixtureSong("sid-parity-note-release")
        song.speed = 31
        for row in song.patterns[0].rows.indices {
            song.patterns[0].rows[row].cells = Array(repeating: PatternCell(), count: song.channelCount)
        }

        try engine.play(song: song, loopMode: .pattern)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(engine.currentSnapshot().activeTones, [])

        // The song sits on row 0 for 620 ms; the edit puts a note on row 1.
        song.patterns[0].rows[1].cells[1] = PatternCell(note: Note(.a, octave: 4), instrument: 0)
        engine.updateSong(song)
        try await Task.sleep(for: .milliseconds(700))

        XCTAssertEqual(engine.currentSnapshot().activeTones.map(\.channel), [1])

        // An edit that does not compile leaves the song playing as it was.
        var broken = song
        broken.patterns[0].rows[2].cells[0] = PatternCell(effect: EffectCommand(code: "7", argument: 0x44))
        engine.updateSong(broken)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(engine.isPlaying)
    }

    func testAChangedChipModelTakesOverWhilePlaying() async throws {
        let engine = RealtimePlaybackEngine()
        defer { engine.stop() }
        var song = try fixtureSong("sid-parity-modulation")
        song.sidSettings.chipModel = .mos6581

        try engine.play(song: song, loopMode: .arrangement)
        try await Task.sleep(for: .milliseconds(150))
        let before = engine.currentSnapshot()

        song.sidSettings.chipModel = .csg8580
        engine.updateSong(song)
        try await Task.sleep(for: .milliseconds(250))
        _ = engine.consumeMeterSnapshot()
        try await Task.sleep(for: .milliseconds(150))

        let after = engine.consumeMeterSnapshot()
        XCTAssertTrue(engine.isPlaying)
        XCTAssertGreaterThan(after.referenceElapsedSeconds, before.referenceElapsedSeconds + 0.2)
        XCTAssertGreaterThan(after.levels.max() ?? 0, 0)
        XCTAssertEqual(engine.playingSIDChipModel, .csg8580)
    }

    func testASIDSongThatDoesNotCompileDoesNotStart() throws {
        let engine = RealtimePlaybackEngine()
        defer { engine.stop() }
        var song = try fixtureSong("sid-parity-note-release")
        song.patterns[0].rows[0].cells[0] = PatternCell(effect: EffectCommand(code: "7", argument: 0x44))

        XCTAssertThrowsError(try engine.play(song: song)) { error in
            guard case SIDPlaybackError.compilationFailed = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
        XCTAssertFalse(engine.isTransportActive)
    }

    func testCountInBeatsAndTheTimelineRunOnTheC64Frame() throws {
        var song = try fixtureSong("sid-parity-note-release")
        song.speed = 6
        song.groove = []
        song.tempo = 90

        XCTAssertEqual(MetronomeBeat.seconds(of: song), 24 * callSeconds, accuracy: 1e-12)

        let timeline = PlaybackTimelineBuilder.build(song: song, maxSeconds: 60)
        let first = try XCTUnwrap(timeline.first)
        XCTAssertEqual(first.endTime - first.startTime, 6 * callSeconds, accuracy: 1e-9)
    }

    func testTheRowPreviewStaysSilentForASIDSong() throws {
        let song = try fixtureSong("sid-parity-note-release")

        XCTAssertEqual(PatternRowPreviewRenderer.render(song: song, order: 0, row: 0), [])
    }
}
