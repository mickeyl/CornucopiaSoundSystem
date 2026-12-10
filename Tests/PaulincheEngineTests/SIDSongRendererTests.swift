import XCTest
import PaulincheCore
@testable import PaulincheEngine

/// A chip that keeps the nominal sample ratio and plays a constant, so a
/// render shows the renderer's own doing and nothing of an emulation.
private struct SteadyChip: SIDChipEmulation {
    static let sample: Int16 = 16_384

    let cyclesPerSample: Double
    let level: Int16
    /// Silent until the player has written its volume register, so a test
    /// sees whether a chip that took over received the player's state.
    private var hasVolume = false
    private var phase = 0.0

    init(sampleRate: Double, level: Int16 = SteadyChip.sample) {
        cyclesPerSample = Double(SIDTargetProfile.c64PAL.clockHz) / sampleRate
        self.level = level
    }

    mutating func reset() {
        hasVolume = false
    }

    mutating func write(register: UInt8, value: UInt8) {
        guard register == 0x18 else { return }
        hasVolume = true
    }

    mutating func clock(cycles: Int, into buffer: UnsafeMutableBufferPointer<Int16>) -> Int {
        phase += Double(cycles)
        var produced = 0
        while phase >= cyclesPerSample {
            phase -= cyclesPerSample
            buffer[produced] = hasVolume ? level : 0
            produced += 1
        }
        return produced
    }
}

final class SIDSongRendererTests: XCTestCase {
    private let sampleRate = 48_000.0
    /// Samples of one player call at 48 kHz, rounded up.
    private let callSamples = 958

    private let lead = SIDInstrument(
        name: "Lead",
        adsr: SIDADSR(attack: 0, decay: 9, sustain: 10, release: 8),
        baseWaveform: .pulse,
        pulseWidth: 0x0800
    )

    private func song(speed: Int = 2, rows: Int = 8, orders: Int = 1) -> PaulincheSong {
        var song = PaulincheSong(
            title: "Renderer",
            speed: speed,
            orders: (0..<orders).map { OrderEntry(patternID: $0) },
            patterns: (0..<orders).map { Pattern(id: $0, rowCount: rows) },
            instruments: [SIDSongFixtureInstruments.sample, .sid(lead)],
            soundTarget: .commodoreSID
        )
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 1)
        song.patterns[0].rows[0].cells[2] = PatternCell(note: Note(.g, octave: 4), instrument: 1)
        return song
    }

    private func renderer(
        _ song: PaulincheSong,
        startOrder: Int = 0,
        startRow: Int = 0,
        endOrderExclusive: Int? = nil,
        loopMode: LoopMode = .off,
        mutedChannels: Set<Int> = [],
        soloedChannels: Set<Int> = []
    ) throws -> SIDSongRenderer<SteadyChip> {
        let compilation = SIDProgramCompiler.compile(song: song)
        return SIDSongRenderer(
            program: try XCTUnwrap(compilation.program, "\(compilation.errors)"),
            chip: SteadyChip(sampleRate: sampleRate),
            sampleRate: sampleRate,
            startOrder: startOrder,
            startRow: startRow,
            endOrderExclusive: endOrderExclusive,
            loopMode: loopMode,
            mutedChannels: mutedChannels,
            soloedChannels: soloedChannels
        )
    }

    @discardableResult
    private func render(_ renderer: SIDSongRenderer<SteadyChip>, samples: Int) -> [RealtimeStereoSample] {
        (0..<samples).map { _ in renderer.renderStereoOne() }
    }

    func testPositionAndRowProgressFollowTheSong() throws {
        let renderer = try renderer(song(speed: 2), startRow: 3)
        XCTAssertEqual(renderer.position, PlaybackPosition(order: 0, row: 3))
        XCTAssertEqual(renderer.rowProgress, 0)
        XCTAssertEqual(renderer.referenceOrigin, PlaybackPosition(order: 0, row: 3))

        render(renderer, samples: callSamples + callSamples / 2)
        XCTAssertEqual(renderer.position, PlaybackPosition(order: 0, row: 3))
        XCTAssertEqual(renderer.rowProgress, 0.75, accuracy: 0.05)

        render(renderer, samples: callSamples)
        XCTAssertEqual(renderer.position, PlaybackPosition(order: 0, row: 4))
        XCTAssertEqual(renderer.rowProgress, 0.25, accuracy: 0.05)
        XCTAssertEqual(renderer.referenceElapsedSeconds, Double(2 * callSamples + callSamples / 2) / sampleRate, accuracy: 1e-9)
    }

    func testOutputIsTheChipAtHalfScaleOnBothSides() throws {
        let renderer = try renderer(song())
        // The player reaches its volume write some cycles into the first call.
        let samples = render(renderer, samples: callSamples).suffix(64)

        XCTAssertTrue(samples.allSatisfy { $0.left == 0.25 && $0.right == 0.25 })
    }

    func testWithoutLoopTheSongFinishesAfterItsLastCallAndFallsSilent() throws {
        let renderer = try renderer(song(speed: 2, rows: 8))
        let calls = 16
        let nominal = SIDOfflineRenderer.sampleCount(calls: calls, profile: .c64PAL, sampleRate: sampleRate)

        render(renderer, samples: nominal - 2)
        XCTAssertFalse(renderer.isFinished)
        XCTAssertEqual(renderer.position, PlaybackPosition(order: 0, row: 7))

        let tail = render(renderer, samples: 8)
        XCTAssertTrue(renderer.isFinished)
        XCTAssertEqual(tail.last, RealtimeStereoSample())
        XCTAssertEqual(render(renderer, samples: 4), Array(repeating: RealtimeStereoSample(), count: 4))
    }

    func testArrangementLoopRestartsTheReferenceClock() throws {
        let renderer = try renderer(song(speed: 1, rows: 4, orders: 2), startOrder: 1, endOrderExclusive: 2, loopMode: .arrangement)

        render(renderer, samples: 3 * callSamples)
        XCTAssertEqual(renderer.position, PlaybackPosition(order: 1, row: 3))
        let before = renderer.referenceElapsedSeconds

        render(renderer, samples: callSamples + 100)
        XCTAssertEqual(renderer.position, PlaybackPosition(order: 1, row: 0))
        XCTAssertEqual(renderer.referenceOrigin, PlaybackPosition(order: 1, row: 0))
        XCTAssertLessThan(renderer.referenceElapsedSeconds, before)
        XCTAssertFalse(renderer.isFinished)
    }

    func testLoopModeAndRangeMayChangeWhilePlaying() throws {
        let renderer = try renderer(song(speed: 1, rows: 4, orders: 2), loopMode: .arrangement)
        render(renderer, samples: 2 * callSamples)

        renderer.setPlaybackRange(startOrder: 0, endOrderExclusive: 1)
        render(renderer, samples: 3 * callSamples)
        XCTAssertEqual(renderer.position.order, 0)

        renderer.setLoopMode(.off)
        render(renderer, samples: 5 * callSamples)
        XCTAssertTrue(renderer.isFinished)
    }

    func testLevelsAndTonesReportTheGatedVoices() throws {
        let renderer = try renderer(song(speed: 6))
        renderer.beginMeteringInterval()
        XCTAssertEqual(renderer.levels, [0, 0, 0, 0])
        XCTAssertEqual(renderer.activeTones, [])

        render(renderer, samples: 2 * callSamples)

        XCTAssertGreaterThan(renderer.levels[0], 0.3)
        XCTAssertEqual(renderer.levels[1], 0)
        XCTAssertGreaterThan(renderer.levels[2], 0.3)
        XCTAssertEqual(renderer.levels[3], 0)
        XCTAssertEqual(renderer.activeTones, [
            RealtimePlaybackTone(channel: 0, midiNote: Note(.c, octave: 4).midiNote, instrumentIndex: 1),
            RealtimePlaybackTone(channel: 2, midiNote: Note(.g, octave: 4).midiNote, instrumentIndex: 1),
        ])

        // A new window starts at the standing level, not at silence.
        renderer.beginMeteringInterval()
        XCTAssertGreaterThan(renderer.levels[0], 0.3)
    }

    func testMuteAndSoloSilenceMetersAndTones() throws {
        let muted = try renderer(song(speed: 6), mutedChannels: [0])
        render(muted, samples: 2 * callSamples)
        XCTAssertEqual(muted.levels[0], 0)
        XCTAssertGreaterThan(muted.levels[2], 0.3)
        XCTAssertEqual(muted.activeTones.map(\.channel), [2])

        let soloed = try renderer(song(speed: 6), soloedChannels: [0])
        render(soloed, samples: 2 * callSamples)
        XCTAssertGreaterThan(soloed.levels[0], 0.3)
        XCTAssertEqual(soloed.levels[2], 0)

        soloed.setChannelMix(mutedChannels: [], soloedChannels: [])
        render(soloed, samples: 2 * callSamples)
        XCTAssertGreaterThan(soloed.levels[2], 0.3)
    }

    func testMetronomeClicksOnBeatRowsOnly() throws {
        let silent = try renderer(song(speed: 1, rows: 8))
        var heard = false
        for _ in 0..<(2 * callSamples) {
            silent.renderStereoOne()
            if silent.nextMetronomeSample() != 0 { heard = true }
        }
        XCTAssertFalse(heard)

        let clicking = try renderer(song(speed: 1, rows: 8))
        clicking.isMetronomeEnabled = true
        var clickedRows: Set<Int> = []
        for _ in 0..<(8 * callSamples - 10) {
            clicking.renderStereoOne()
            if clicking.nextMetronomeSample() != 0 { clickedRows.insert(clicking.position.row) }
        }
        // A click lasts 18 ms, a row 20 ms here.
        XCTAssertEqual(clickedRows, [0, 4])
    }

    func testAnEditedProgramTakesOverInPlace() throws {
        var song = song(speed: 1, rows: 8)
        let renderer = try renderer(song, loopMode: .arrangement)
        render(renderer, samples: 3 * callSamples)
        XCTAssertEqual(renderer.position.row, 3)

        song.patterns[0].rows[4].cells[1] = PatternCell(note: Note(.e, octave: 4), instrument: 1)
        renderer.updateProgram(try XCTUnwrap(SIDProgramCompiler.compile(song: song).program))
        render(renderer, samples: callSamples + 200)

        XCTAssertEqual(renderer.position.row, 4)
        XCTAssertTrue(renderer.activeTones.contains { $0.channel == 1 && $0.midiNote == Note(.e, octave: 4).midiNote })
    }

    func testAChipThatTakesOverKeepsThePositionAndReceivesThePlayerState() throws {
        let song = song(speed: 1, rows: 8)
        let renderer = try renderer(song, loopMode: .arrangement)
        render(renderer, samples: 3 * callSamples)

        renderer.updateProgram(
            try XCTUnwrap(SIDProgramCompiler.compile(song: song).program),
            chip: SteadyChip(sampleRate: sampleRate, level: 8_192)
        )
        let samples = render(renderer, samples: 2 * callSamples)

        XCTAssertEqual(renderer.position.row, 5)
        XCTAssertEqual(samples.last?.left, 0.125)
    }

    func testTheRealChipPlaysTheSameSamplesAsTheOfflineRender() throws {
        let fixture = try XCTUnwrap(SIDPlayerParityFixtures.all().first { $0.id == "sid-parity-modulation" })
        let offline = try SIDOfflineRenderer.render(song: fixture.song, sampleRate: sampleRate)
        let renderer = try SIDSongRenderer<ResidfpChip>(song: fixture.song, sampleRate: sampleRate, loopMode: .off)

        var peak: Float = 0
        for index in 0..<min(offline.count, 24_000) {
            let sample = renderer.renderStereoOne()
            XCTAssertEqual(sample.left, offline[index] * 0.5)
            XCTAssertEqual(sample.right, sample.left)
            peak = max(peak, abs(sample.left))
        }
        XCTAssertGreaterThan(peak, 0.02)
        XCTAssertLessThan(peak, 0.5)
    }

    func testASongThatDoesNotCompileIsRefused() {
        var broken = song()
        broken.patterns[0].rows[1].cells[0] = PatternCell(effect: EffectCommand(code: "7", argument: 0x44))

        XCTAssertThrowsError(try SIDSongRenderer<ResidfpChip>(song: broken, sampleRate: sampleRate)) { error in
            guard case SIDPlaybackError.compilationFailed = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
    }
}

enum SIDSongFixtureInstruments {
    static let sample = Instrument.sample(SampleInstrument(
        name: "Kick",
        metadata: SampleMetadata(frameCount: 4, sampleRate: 8_000, channelCount: 1),
        frames: [0.5, -0.5, 0.25, -0.25]
    ))
}
