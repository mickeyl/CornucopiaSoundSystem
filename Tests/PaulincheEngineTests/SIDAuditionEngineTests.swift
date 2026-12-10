import XCTest
import PaulincheCore
@testable import PaulincheEngine

final class SIDAuditionEngineTests: XCTestCase {
    private let sampleRate = 44_100.0
    private var callSamples: Int { Int(sampleRate * 19_656 / 985_248) + 1 }

    private func engine() -> SIDAuditionEngine {
        SIDAuditionEngine(host: AudioEngineHost(), sampleRate: sampleRate, masterGain: 2, manualRenderingForTesting: true)
    }

    private func peak(_ samples: [Float]) -> Float {
        samples.map(abs).max() ?? 0
    }

    /// The chip's output carries a DC offset even with nothing to hear, so
    /// audibility is judged by how far the signal swings.
    private func swing(_ samples: [Float]) -> Float {
        (samples.max() ?? 0) - (samples.min() ?? 0)
    }

    /// Short release, so the test reaches silence quickly.
    private func song() -> PaulincheSong {
        var song = SIDProjectTemplate.song()
        song.instruments[0] = .sid(SIDInstrument(
            name: "Test",
            adsr: SIDADSR(attack: 0, decay: 0, sustain: 15, release: 0),
            baseWaveform: .sawtooth
        ))
        return song
    }

    func testAHeldNoteSoundsAndItsReleaseReturnsToRest() {
        let engine = engine()
        engine.updateSong(song())
        XCTAssertEqual(peak(engine.renderForTesting(frameCount: 2 * callSamples)), 0)
        XCTAssertTrue(engine.isIdleForTesting)

        XCTAssertTrue(engine.noteOn(midiNote: 57, instrumentIndex: 0, noteID: 57))
        let held = engine.renderForTesting(frameCount: 10 * callSamples)
        XCTAssertGreaterThan(peak(held), 0.1)
        XCTAssertFalse(engine.isIdleForTesting)

        engine.noteOff(noteID: 57)
        _ = engine.renderForTesting(frameCount: 20 * callSamples)
        XCTAssertTrue(engine.isIdleForTesting)
        XCTAssertEqual(peak(engine.renderForTesting(frameCount: callSamples)), 0)
    }

    func testOnlySIDInstrumentsOfTheSongAreAccepted() {
        let engine = engine()
        XCTAssertFalse(engine.noteOn(midiNote: 60, instrumentIndex: 0, noteID: 60))

        var song = song()
        song.instruments.append(SIDSongFixtureInstruments.sample)
        engine.updateSong(song)

        XCTAssertFalse(engine.noteOn(midiNote: 60, instrumentIndex: song.instruments.count - 1, noteID: 60))
        XCTAssertFalse(engine.noteOn(midiNote: 60, instrumentIndex: 99, noteID: 60))
        XCTAssertFalse(engine.noteOn(midiNote: 127, instrumentIndex: 0, noteID: 127))
        XCTAssertTrue(engine.noteOn(midiNote: 60, instrumentIndex: 0, noteID: 60))
    }

    func testAnOCSSongDoesNotReachTheAudition() {
        let engine = engine()
        engine.updateSong(PaulincheSong(instruments: [SIDSongFixtureInstruments.sample]))

        XCTAssertFalse(engine.noteOn(midiNote: 60, instrumentIndex: 0, noteID: 60))
    }

    func testAnInstrumentEditReachesAHeldNote() throws {
        let engine = engine()
        var song = song()
        engine.updateSong(song)
        engine.noteOn(midiNote: 57, instrumentIndex: 0, noteID: 57)
        _ = engine.renderForTesting(frameCount: 6 * callSamples)
        let held = swing(engine.renderForTesting(frameCount: 4 * callSamples))
        XCTAssertGreaterThan(held, 0.1)

        // No waveform: the held note keeps running, the oscillator stops and
        // the chip's output only drifts.
        guard case var .sid(instrument) = song.instruments[0] else { return XCTFail("not a SID instrument") }
        instrument.baseWaveform = []
        song.instruments[0] = .sid(instrument)
        engine.updateSong(song)
        _ = engine.renderForTesting(frameCount: 4 * callSamples)
        let silenced = engine.renderForTesting(frameCount: 4 * callSamples)

        instrument.baseWaveform = .sawtooth
        song.instruments[0] = .sid(instrument)
        engine.updateSong(song)
        _ = engine.renderForTesting(frameCount: 4 * callSamples)
        let restored = engine.renderForTesting(frameCount: 4 * callSamples)

        XCTAssertLessThan(swing(silenced), held / 3)
        XCTAssertEqual(swing(restored), held, accuracy: held / 10)
    }

    func testAChipModelChangeStartsFromSilenceAndPlaysAgain() {
        let engine = engine()
        var song = song()
        engine.updateSong(song)
        engine.noteOn(midiNote: 57, instrumentIndex: 0, noteID: 57)
        _ = engine.renderForTesting(frameCount: 4 * callSamples)

        song.sidSettings.chipModel = .csg8580
        engine.updateSong(song)
        XCTAssertEqual(peak(engine.renderForTesting(frameCount: 4 * callSamples)), 0)
        XCTAssertTrue(engine.isIdleForTesting)

        engine.noteOn(midiNote: 57, instrumentIndex: 0, noteID: 57)
        XCTAssertGreaterThan(peak(engine.renderForTesting(frameCount: 10 * callSamples)), 0.1)
    }

    func testResetReleasesEveryNote() {
        let engine = engine()
        engine.updateSong(song())
        for note in [48, 52, 55] {
            engine.noteOn(midiNote: note, instrumentIndex: 0, noteID: note)
        }
        _ = engine.renderForTesting(frameCount: 4 * callSamples)

        engine.reset()
        _ = engine.renderForTesting(frameCount: 20 * callSamples)

        XCTAssertTrue(engine.isIdleForTesting)
    }

    func testANoteReachesTheSharedAudioHost() async throws {
        let engine = SIDAuditionEngine(host: AudioEngineHost(), sampleRate: sampleRate)
        defer { engine.stop() }
        engine.updateSong(song())

        XCTAssertTrue(engine.noteOn(midiNote: 57, instrumentIndex: 0, noteID: 57))
        try await Task.sleep(for: .milliseconds(300))
        let held = engine.consumeWaveformSnapshot(frameCount: 1_024)
        engine.noteOff(noteID: 57)
        try await Task.sleep(for: .milliseconds(400))

        XCTAssertGreaterThan(swing(held), 0.1)
        XCTAssertEqual(swing(engine.consumeWaveformSnapshot(frameCount: 1_024)), 0)
    }

    func testTheAllocatorKeepsReleaseTailsAndTakesOverTheOldestNote() {
        var allocator = SIDAuditionVoiceAllocator()
        XCTAssertEqual(allocator.voice(startingNote: 60), 0)
        XCTAssertEqual(allocator.voice(startingNote: 64), 1)
        XCTAssertEqual(allocator.voice(startingNote: 60), 0)
        XCTAssertEqual(allocator.voice(startingNote: 67), 2)

        // Every voice held: the oldest note gives way.
        XCTAssertEqual(allocator.voice(startingNote: 72), 1)

        XCTAssertEqual(allocator.voice(endingNote: 67), 2)
        XCTAssertEqual(allocator.voice(endingNote: 60), 0)
        XCTAssertNil(allocator.voice(endingNote: 64))
        // Voice 2 was released first, so its tail has had the most time.
        XCTAssertEqual(allocator.voice(startingNote: 76), 2)
        XCTAssertEqual(allocator.voice(startingNote: 77), 0)
    }
}
