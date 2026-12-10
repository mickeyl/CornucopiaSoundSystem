import XCTest
@testable import PaulincheCore

/// A SID song counts player calls of the C64 frame; the ProTracker tempo has
/// no say in it. An OCS song keeps the clocks it always had.
final class SIDPlaybackTimingTests: XCTestCase {
    private let callSeconds = 19_656.0 / 985_248.0

    func testASIDTickIsOnePlayerCallWhateverTheTempo() {
        var song = SIDSongFixture.song(instruments: [], speed: 6)
        song.tempo = 90

        XCTAssertEqual(PlaybackTiming.tickSeconds(of: song), callSeconds, accuracy: 1e-12)
        XCTAssertEqual(
            PlaybackTiming.playbackRowSeconds(soundTarget: .commodoreSID, tempo: 90, baseSpeed: 6, groove: [], rowStreamIndex: 0),
            6 * callSeconds,
            accuracy: 1e-12
        )
        XCTAssertEqual(
            PlaybackTiming.playbackRowSeconds(soundTarget: .commodoreSID, tempo: 90, baseSpeed: 6, groove: [7, 5], rowStreamIndex: 1),
            5 * callSeconds,
            accuracy: 1e-12
        )
        XCTAssertEqual(PlaybackTiming.playerFrameRate(soundTarget: .commodoreSID), 985_248.0 / 19_656.0, accuracy: 1e-9)
    }

    func testAnOCSSongKeepsItsTwoClocks() {
        var song = PaulincheSong()
        song.tempo = 100
        XCTAssertEqual(PlaybackTiming.tickSeconds(of: song), 0.025, accuracy: 1e-12)
        song.groove = [7, 5]
        XCTAssertEqual(PlaybackTiming.tickSeconds(of: song), 0.02, accuracy: 1e-12)

        XCTAssertEqual(
            PlaybackTiming.playbackRowSeconds(soundTarget: .amigaOCS, tempo: 100, baseSpeed: 6, groove: [], rowStreamIndex: 0),
            PlaybackTiming.playbackRowSeconds(tempo: 100, baseSpeed: 6, groove: [], rowStreamIndex: 0)
        )
        XCTAssertEqual(PlaybackTiming.playerFrameRate(soundTarget: .amigaOCS), 50)
    }

    func testThePatternRowTimelineFollowsTheTarget() {
        var song = SIDSongFixture.song(instruments: [], speed: 4)
        song.tempo = 200
        let timeline = PatternRowTimeline(rowCount: 16, song: song)

        XCTAssertEqual(timeline.seconds(atRowPosition: 8), 32 * callSeconds, accuracy: 1e-9)
        XCTAssertEqual(timeline.rowPosition(atSeconds: 2 * callSeconds), 0.5, accuracy: 1e-9)
    }
}
