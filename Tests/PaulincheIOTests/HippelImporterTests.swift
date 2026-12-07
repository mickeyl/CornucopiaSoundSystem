import XCTest
import PaulincheCore
@testable import PaulincheIO

final class HippelImporterTests: XCTestCase {
    func testConversionHonoursCancellation() async throws {
        let data = makeCOSO()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try HippelImporter.convert(data)
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // Expected: the replay stops before completing the conversion.
        }
    }

    func testRecognisesHippelFileNames() {
        XCTAssertTrue(HippelImporter.hasHippelFileName(URL(fileURLWithPath: "/music/hip.Cybernoid II")))
        XCTAssertTrue(HippelImporter.hasHippelFileName(URL(fileURLWithPath: "/music/Astaroth.hipc")))
        XCTAssertTrue(HippelImporter.hasHippelFileName(URL(fileURLWithPath: "/music/game.HIP")))
        XCTAssertTrue(HippelImporter.hasHippelFileName(URL(fileURLWithPath: "/music/Amberstar intro.hip7")))
        XCTAssertTrue(HippelImporter.hasHippelFileName(URL(fileURLWithPath: "/music/hip7.Amberstar")))
        XCTAssertFalse(HippelImporter.hasHippelFileName(URL(fileURLWithPath: "/music/hipster.mod")))
        XCTAssertEqual(HippelImporter.title(for: URL(fileURLWithPath: "/music/hip.Cybernoid II")), "Cybernoid II")
        XCTAssertEqual(HippelImporter.title(for: URL(fileURLWithPath: "/music/cybernoid 2.hip")), "cybernoid 2")
        XCTAssertEqual(HippelImporter.title(for: URL(fileURLWithPath: "/music/hip7.Amberstar")), "Amberstar")
    }

    func testRefusesDataThatIsNotHippel() {
        XCTAssertThrowsError(try HippelImporter.convert(Data(repeating: 0, count: 4_096))) { error in
            XCTAssertEqual(error as? HippelImportError, .notHippelModule)
        }
        XCTAssertFalse(HippelImporter.isHippelModule(Data(repeating: 0x4e, count: 4_096)))
    }

    func testRefusesAtariSTCOSOModules() {
        XCTAssertThrowsError(try HippelImporter.convert(makeCOSO(sampleCount: 0))) { error in
            XCTAssertEqual(error as? HippelImportError, .atariSTModule)
        }
    }

    func testImportsSyntheticCOSOModule() throws {
        let data = makeCOSO()
        XCTAssertTrue(HippelImporter.isHippelModule(data))
        XCTAssertEqual(try HippelImporter.subSongCount(of: data), 1)

        let conversion = try HippelImporter.convert(data, fallbackTitle: "Synthetic")
        let song = conversion.song
        XCTAssertEqual(song.title, "Synthetic")
        XCTAssertEqual(song.channelCount, 4)
        XCTAssertEqual(song.tempo, 125)
        XCTAssertEqual(song.speed, 3)
        XCTAssertEqual(song.orders.map(\.patternID), [0, 1])
        XCTAssertEqual(song.patterns.map(\.rows.count), [16, 16])
        XCTAssertEqual(song.instruments.count, 2)

        // A fixed-pitch drum and a looped tone whose frequency sequence
        // cycles 0, 4, 7: the tracker arpeggio 047.
        guard case let .sample(drum) = song.instruments[0], case let .sample(tone) = song.instruments[1] else {
            return XCTFail("expected sample instruments")
        }
        XCTAssertNil(drum.loop)
        // Paula steps the volume once a tick: each change is a pair of points.
        XCTAssertEqual(drum.volumeEnvelope?.points.map(\.value), [64, 64, 48, 48, 32, 32, 16, 16, 0])
        XCTAssertEqual(drum.volumeEnvelope?.points.map(\.tick), [0, 1, 1, 2, 2, 3, 3, 4, 4])
        XCTAssertEqual(tone.loop, SampleLoop(startFrame: 0, endFrame: 32))
        XCTAssertEqual(tone.volumeEnvelope?.points.map(\.value), [64, 64, 56, 56, 48])
        XCTAssertEqual(tone.metadata.sampleRate, HippelModule.paulaClock / 214, accuracy: 0.001)

        let first = song.patterns[0].rows
        XCTAssertEqual(first[0].cells[0].note, Note(.c, octave: 4))
        XCTAssertEqual(first[0].cells[0].amigaPeriod, 214)
        XCTAssertEqual(first[0].cells[0].instrument, 0)
        XCTAssertEqual(first[0].cells[1].note, Note(.c, octave: 2))
        XCTAssertEqual(first[0].cells[1].amigaPeriod, 856)
        XCTAssertEqual(first[0].cells[1].instrument, 1)
        XCTAssertEqual(first[0].cells[1].effect, EffectCommand(code: "0", argument: 0x47))
        XCTAssertEqual(first[1].cells[1].effect, EffectCommand(code: "0", argument: 0x47))
        XCTAssertEqual(first[2].cells[0].note, Note(.c, octave: 4))
        // Four-row positions break to the next order after their last row.
        XCTAssertEqual(first[3].cells[0].effect, EffectCommand(code: "D", argument: 0))

        // The second position transposes by two, fades channel 2 to 48 %
        // and switches to speed 4 from the row after it starts.
        let second = song.patterns[1].rows
        XCTAssertEqual(second[0].cells[1].note, Note(.d, octave: 2))
        XCTAssertEqual(second[0].cells[1].amigaPeriod, 762)
        XCTAssertEqual(second[0].cells[1].volume, 31)
        XCTAssertEqual(second[0].cells[0].note, Note(.c, octave: 4), "fixed-pitch notes ignore the transpose")
        XCTAssertEqual(second[1].cells[0].effect, EffectCommand(code: "F", argument: 4))
        XCTAssertTrue(conversion.report.contains { $0.contains("COSO module") })
    }

    func testARestCutsAProgramStillSoundingAtTheEndOfItsLongestNote() throws {
        // A held tone for two rows, then a note whose envelope is silent:
        // Hippel's rest. The tone is traced as long as its longest note and
        // still sounds there, so the rest has to cut it.
        let data = makeCOSO(
            envelopes: [
                [1, 0, 0, 0, 0, 0x40, 0x30, 0x20, 0x10, 0x00, 0xe1, 0x00],
                [1, 1, 0, 0, 0, 0x40, 0x38, 0x30, 0xe1, 0x00],
                [1, 1, 0, 0, 0, 0x00, 0xe1, 0x00],
            ],
            tracks: [
                [0xfe, 0x01, 0x18, 0x00, 0x18, 0x00, 0xff, 0x00],
                [0xfe, 0x01, 0x0c, 0x01, 0x0c, 0x02, 0xff, 0x00], // the tone, then the rest
                [0xfd, 0x03, 0xff, 0x00],
            ],
            positions: [
                [0, 0, 0, 1, 0, 0, 2, 0, 0, 2, 0, 0],
                [0, 0, 0, 1, 0, 0, 2, 0, 0, 2, 0, 0],
            ])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Rest")
        let rows = conversion.song.patterns[0].rows
        let rest = 6 / conversion.song.speed  // the rest comes 6 ticks in
        XCTAssertEqual(rows[0].cells[1].instrument, 1)
        XCTAssertEqual(rows[rest].cells[1].effect, .noteCut())
        XCTAssertNil(rows[rest].cells[1].note)
        XCTAssertTrue(conversion.report.contains { $0.contains("EC0 note cuts") }, conversion.report.joined(separator: "\n"))
    }

    func testATieFadesTheRunningSampleWithItsOwnVolumeSequence() throws {
        // A tone at full volume for one row, then a program that starts no
        // sample: Hippel carries the tone on at the new program's volumes,
        // 48 32 16 8 4 0, one a tick.
        let data = makeCOSO(
            frequencies: [
                [0xe2, 0x00, 0xa4, 0xe1],
                [0xe2, 0x01, 0x00, 0x04, 0x07, 0xe0, 0x02, 0x00],
                [0x00, 0xe1],
            ],
            envelopes: [
                [1, 0, 0, 0, 0, 0x40, 0x30, 0x20, 0x10, 0x00, 0xe1, 0x00],
                [1, 1, 0, 0, 0, 0x40, 0xe1, 0x00],
                [1, 2, 0, 0, 0, 0x30, 0x20, 0x10, 0x08, 0x04, 0x00, 0xe1, 0x00],
            ],
            tracks: [
                [0xfe, 0x01, 0x18, 0x00, 0x18, 0x00, 0xff, 0x00],
                [0xfe, 0x00, 0x0c, 0x01, 0xfe, 0x02, 0x0c, 0x02, 0xff, 0x00], // the tone, then the tie
                [0xfd, 0x03, 0xff, 0x00],
            ],
            positions: [
                [0, 0, 0, 1, 0, 0, 2, 0, 0, 2, 0, 0],
                [0, 0, 0, 1, 0, 0, 2, 0, 0, 2, 0, 0],
            ])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Tie")
        let song = conversion.song
        XCTAssertEqual(song.speed, 3)
        let cells = song.patterns[0].rows.map { $0.cells[1] }
        XCTAssertEqual(cells[0].instrument, 1)
        XCTAssertNil(cells[0].volume)
        XCTAssertEqual(cells[1].effect, .legato())
        let fading = try XCTUnwrap(cells[1].volume)
        let fadingMore = try XCTUnwrap(cells[2].volume)
        XCTAssertTrue((20...48).contains(fading), "\(fading)")
        XCTAssertTrue((1..<20).contains(fadingMore), "\(fadingMore)")
        XCTAssertEqual(cells[3].volume, 0)
        XCTAssertTrue(conversion.report.contains { $0.contains("carry the running sample on") }, conversion.report.joined(separator: "\n"))
    }

    func testTFMXPortamentoBecomesExactGlides() throws {
        let song = try HippelImporter.convert(makeTFMXModule(), fallbackTitle: "Glide", subSong: 0).song
        XCTAssertEqual(song.speed, 6, "rows that only ever hold notes on even rows are merged")
        XCTAssertEqual(song.orders.count, 1, "the -128 envelope transpose stops the song")
        guard case let .sample(wave) = song.instruments.first else { return XCTFail("expected a sample instrument") }
        XCTAssertEqual(wave.name, "WAVE")

        let rows = song.patterns[0].rows.map { $0.cells[0] }
        XCTAssertEqual(rows[0].note, Note(.c, octave: 3))
        XCTAssertEqual(rows[0].amigaPeriod, 428)
        // The portamento note starts on its own period; Hippel slides 8/32
        // of a period per tick, which the next rows reproduce as glides
        // towards where the slide stands when the legato note arrives.
        XCTAssertEqual(rows[1].amigaPeriod, 381)
        XCTAssertNil(rows[1].effect)
        XCTAssertEqual(rows[2].amigaPeriod, 377)
        XCTAssertEqual(rows[2].effect?.code, "G")
        XCTAssertEqual(rows[2].effect?.tonePortamentoRate ?? 0, 0.6, accuracy: 1e-9)
        XCTAssertNil(rows[3].note)
        XCTAssertEqual(rows[3].effect?.tonePortamentoRate ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertEqual(rows[4].effect, .legato())
        XCTAssertEqual(rows[4].amigaPeriod, 339)
        XCTAssertNil(rows[4].instrument)
        XCTAssertTrue(rows[5...].allSatisfy { $0.effect == nil || $0.effect?.code == "D" })
    }

    func testVolumeSequenceBecomesLoopingEnvelope() throws {
        XCTAssertNil(HippelInstrumentMapper.volumeEnvelope([64, 64, 64]))

        // Every change holds the old value up to its tick and steps there.
        let held = try XCTUnwrap(HippelInstrumentMapper.volumeEnvelope([64, 48, 32, 32, 32]))
        XCTAssertEqual(held.points.map(\.tick), [0, 1, 1, 2, 2])
        XCTAssertEqual(held.points.map(\.value), [64, 64, 48, 48, 32])
        XCTAssertNil(held.loop)

        let tremolo = try XCTUnwrap(HippelInstrumentMapper.volumeEnvelope([64, 40, 20, 40, 20, 40, 20, 40, 20, 40]))
        XCTAssertEqual(tremolo.points.map(\.value), [64, 64, 40, 40, 20, 20, 40])
        XCTAssertEqual(tremolo.loop, SampleVolumeEnvelopeLoop(startPoint: 2, endPoint: 6))
    }

    func testReferenceReplayCoversTheSong() throws {
        let channels = try HippelReferenceRenderer.renderChannels(makeCOSO(), sampleRate: 8_000)
        XCTAssertEqual(channels.count, 4)
        // 7 rows of 3 ticks, one of 4 after the speed change and one more
        // of 4: 27 ticks of 160 frames.
        XCTAssertTrue(channels.allSatisfy { $0.count == 27 * 160 })
        XCTAssertGreaterThan(channels[0].map(abs).max() ?? 0, 0.1)
        XCTAssertGreaterThan(channels[1].map(abs).max() ?? 0, 0.1)
        XCTAssertEqual(channels[2].map(abs).max(), 0)
        let stereo = HippelReferenceRenderer.stereoMix(channels)
        XCTAssertEqual(stereo.left.count, channels[0].count)
    }

    func testConvertedSongSurvivesTheProjectCodec() throws {
        let song = try HippelImporter.convert(makeCOSO(), fallbackTitle: "Round Trip").song
        XCTAssertEqual(try PaulincheProjectCodec.decode(PaulincheProjectCodec.encode(song)), song)
    }

    func testVersion3VibratoScalesWithThePeriod() throws {
        // The default COSO player's vibrato swings the period by depth/2
        // parts in 1024 each way, a full cycle every 2 * depth / speed ticks.
        // A drum on every row keeps the grid at speed 3.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x01, 0x00, 0xe1], [0xe2, 0x00, 0xa4, 0xe1]],
            envelopes: [
                [1, 0, 4, 24, 0, 0x40, 0xe1], // vibrato speed 4, depth 24, no delay
                [1, 1, 0, 0, 0, 0x40, 0x00, 0xe1],
            ],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00], // C-3 held for 16 rows
                [0xfe, 0x00] + Array(repeating: [0x18, 0x01], count: 16).flatMap { $0 } + [0xff, 0x00],
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 2, 0, 0, 2, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Vibrato")
        let song = conversion.song
        XCTAssertEqual(song.speed, 3)
        let held = song.patterns[0].rows.map { $0.cells[0] }
        XCTAssertEqual(held[0].note, Note(.c, octave: 3))
        XCTAssertEqual(held[0].amigaPeriod, 428)
        // 12/1024 of period 428 is 5 periods each way: tracker depth 3. The
        // 12-tick cycle advances over two of each row's three ticks: speed 8.
        // Read as version 2 (24 periods over 24 ticks) it would be 4C.
        for row in 1..<16 {
            XCTAssertEqual(held[row].effect, EffectCommand(code: "4", argument: 0x83), "row \(row)")
        }
    }

    func testAVibratoHoldingStillDetunesTheInstrument() throws {
        // The version 3 vibrato starts at the top of its swing, half its
        // depth in 1024 above the period table; at speed 0 it stays there.
        // Depth 80 adds 16 periods to C-3's 428: 64 cents flat.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x01, 0x00, 0xe1]],
            envelopes: [[1, 0, 0, 80, 0, 0x40, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00], // C-3 held for 16 rows
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Held vibrato")
        guard case let .sample(instrument) = conversion.song.instruments.first else {
            return XCTFail("expected a sample instrument")
        }
        XCTAssertEqual(instrument.rootNote, Note(.c, octave: 4))
        XCTAssertEqual(instrument.fineTuneCents, -64)
        XCTAssertTrue(conversion.report.contains { $0.contains("a vibrato of speed 0 holds it 64 cents flat") },
                      conversion.report.joined(separator: "\n"))
        // Nothing swings, so no row carries a vibrato effect.
        XCTAssertFalse(conversion.song.patterns[0].rows.contains { $0.cells[0].effect?.code == "4" })
    }

    func testARunningVibratoCentresWhereTheReplayRoundsIt() throws {
        // Speed 4, depth 20 swings the period by -10..+10 / 1024 of itself
        // around the table, but the replay rounds each offset down: at C-4
        // (period 214) the swing averages half a period low, 4 cents sharp.
        // The instrument is tuned there; the tracker vibrato swings evenly.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x01, 0x00, 0xe1]],
            envelopes: [[1, 0, 4, 20, 0, 0x40, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x24, 0x00, 0xff, 0x00], // C-4 held for 16 rows
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Running vibrato")
        guard case let .sample(instrument) = conversion.song.instruments.first else {
            return XCTFail("expected a sample instrument")
        }
        XCTAssertEqual(instrument.rootNote, Note(.c, octave: 4))
        XCTAssertEqual(instrument.fineTuneCents, 4)
        XCTAssertTrue(conversion.report.contains { $0.contains("its vibrato centres 4 cents sharp") },
                      conversion.report.joined(separator: "\n"))
        XCTAssertTrue(conversion.song.patterns[0].rows.contains { $0.cells[0].effect?.code == "4" })
    }

    func testASampleIsTunedToPaulasPeriodRatherThanEqualTemperament() throws {
        // The host plays D-4 at its equal-tempered pitch, 190.66 periods,
        // where Paula plays the table's 190: 3 cents flat brings it back.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x00, 0xa6, 0xe1]], // sample 0 at the fixed note D-4
            envelopes: [[1, 0, 0, 0, 0, 0x40, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00],
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Paula tuning")
        guard case let .sample(instrument) = conversion.song.instruments.first else {
            return XCTFail("expected a sample instrument")
        }
        XCTAssertEqual(conversion.song.patterns[0].rows[0].cells[0].note, Note(.d, octave: 4))
        XCTAssertEqual(instrument.fineTuneCents, -3)
        XCTAssertTrue(conversion.report.contains { $0.contains("3 cents flat to match Paula's period table") },
                      conversion.report.joined(separator: "\n"))
    }

    func testAVibratoAfterAOneShotHasEndedLeavesTheTuningAlone() throws {
        // The 64-byte drum ends within the first tick; the vibrato starts on
        // the third. Paula never plays it, so it moves nothing.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x00, 0x00, 0xe1]],
            envelopes: [[1, 0, 4, 20, 2, 0x40, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x24, 0x00, 0xff, 0x00], // C-4 for 16 rows
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Unheard vibrato")
        guard case let .sample(instrument) = conversion.song.instruments.first else {
            return XCTFail("expected a sample instrument")
        }
        XCTAssertEqual(instrument.fineTuneCents, 0)
        XCTAssertFalse(conversion.report.contains { $0.contains("vibrato centres") }, conversion.report.joined(separator: "\n"))
    }

    func testNotesThatReachADelayedVibratoPlayACopyTunedWhereItCentres() throws {
        // Two notes of six ticks end before the vibrato starts on tick 8; a
        // note of 48 ticks swings for 40, centred half a period sharp at C-4.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x01, 0x00, 0xe1]],
            envelopes: [[1, 0, 4, 20, 8, 0x40, 0xe1]],
            tracks: [
                [0xfe, 0x01, 0x24, 0x00, 0x24, 0x00, 0xfe, 0x0f, 0x24, 0x00, 0xff, 0x00],
                [0xfd, 0x13, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Long notes")
        let song = conversion.song
        XCTAssertEqual(song.instruments.count, 2)
        guard case let .sample(short) = song.instruments[0], case let .sample(long) = song.instruments[1] else {
            return XCTFail("expected two sample instruments")
        }
        XCTAssertEqual(short.fineTuneCents, 0)
        XCTAssertEqual(long.fineTuneCents, 3)
        XCTAssertTrue(long.name.hasSuffix("Vibrato"), long.name)
        let triggers = song.patterns[0].rows.compactMap { $0.cells[0].note == nil ? nil : $0.cells[0].instrument }
        XCTAssertEqual(triggers, [0, 0, 1])
        XCTAssertTrue(conversion.report.contains {
            $0.contains("notes longer than 8 ticks reach its vibrato, which centres 3 cents sharp: instrument 2 plays them")
        }, conversion.report.joined(separator: "\n"))
    }

    func testAnArpeggioAtSpeedTwoSwapsItsNotesToFollowTheCycle() throws {
        // The cycle 0, 4, 7 runs on from the trigger; the tracker arpeggio
        // restarts on its base note every row. At speed 2 the rows start
        // on 0, 7 and 4 of the cycle: 047, 074 and 074 (0 7 played as 0 7,
        // 4 7 as 0 7), so the 7 sounds instead of never.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x01, 0x00, 0x04, 0x07, 0xe0, 0x02, 0x00]],
            envelopes: [[1, 0, 0, 0, 0, 0x40, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00], // C-3 for 16 rows
                [0xfd, 0x00, 0xfe, 0x0e, 0x18, 0x00, 0xff, 0x00], // a note on row 1 keeps the grid at speed 2
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 2])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Arpeggio at speed 2")
        let rows = conversion.song.patterns[0].rows
        XCTAssertEqual(conversion.song.speed, 2)
        XCTAssertEqual(rows.prefix(6).map { $0.cells[0].effect?.argument },
                       [0x47, 0x74, 0x74, 0x47, 0x74, 0x74])
        XCTAssertTrue(rows.prefix(16).allSatisfy { $0.cells[0].effect?.code == "0" })
        XCTAssertTrue(conversion.report.contains { $0.contains("with x and y swapped to follow its running cycle") },
                      conversion.report.joined(separator: "\n"))
    }

    func testAFastPitchCycleOnALongSampleBecomesAChord() throws {
        // A seven-tick cycle 14 11 7 14 11 7 19 on a 4096-byte loop: no
        // arpeggio plays it exactly and no wavetable frame holds the loop,
        // so it becomes the arpeggio of its notes, 19 folded onto 7: 047
        // above transpose 7.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x01, 0x0e, 0x0b, 0x07, 0x0e, 0x0b, 0x07, 0x13, 0xe0, 0x02]],
            envelopes: [[1, 0, 0, 0, 0, 0x40, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00], // C-3 for 16 rows
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3],
            samples: [
                COSOSample(data: Array(repeating: 0, count: 64)),
                COSOSample(data: (0..<4_096).map { UInt8(bitPattern: Int8(truncatingIfNeeded: ($0 * 5) % 160 - 80)) },
                           loopLengthWords: 2_048),
            ])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Chord")
        guard case .sample = conversion.song.instruments.first else {
            return XCTFail("expected a sample instrument, got \(conversion.report)")
        }
        XCTAssertTrue(conversion.report.contains { $0.contains("a 7-tick pitch cycle approximated as the arpeggio 047") },
                      conversion.report.joined(separator: "\n"))
        let cell = conversion.song.patterns[0].rows[0].cells[0]
        XCTAssertEqual(cell.note, Note(.g, octave: 3), "C-3 plus the cycle's lowest transpose, 7")
        XCTAssertEqual(cell.effect?.code, "0")
        XCTAssertEqual(cell.effect?.argument, 0x47)
    }

    func testSampleSlidesBecomeWindowBanks() throws {
        let conversion = try HippelImporter.convert(makeSlidingCOSO(), fallbackTitle: "Slides")
        let song = conversion.song
        XCTAssertEqual(song.instruments.count, 2)
        guard case let .wavetable(slide) = song.instruments[0], case let .wavetable(struck) = song.instruments[1] else {
            return XCTFail("expected wavetable instruments, got \(song.instruments)")
        }
        XCTAssertEqual(slide.name, "Sample 00 Scan V00 F00")
        XCTAssertEqual(struck.name, "Sample 00 Scan V01 F01")

        // One 32-byte frame per tick. E5 queues the first window on the tick
        // it mutes the voice, then moves on 16 bytes a tick until the next
        // window would run past the end of the sample.
        let windows = Array(stride(from: 0, through: 224, by: 16))
        XCTAssertEqual(slide.windowBank?.frameOffsets, windows)
        XCTAssertEqual(slide.frameSize, 32)
        XCTAssertEqual(slide.frameCount, windows.count)
        XCTAssertEqual(slide.waveform, .custom)
        XCTAssertNil(slide.attack)
        XCTAssertEqual(slide.synthProgram.timbreSweep, WavetableTimbreSweep(
            isEnabled: true, startPosition: 0, endPosition: 1, duration: 14.0 / 50, loopMode: .holdEnd))
        let macro = WavetableMacroCompiler.compile(slide)
        XCTAssertEqual((0..<17).map { macro.entry(atTick: $0).frameIndex }, Array(0...14) + [14, 14])

        // A 32-byte loop at period 214 sounds 18 cents below C-5.
        XCTAssertEqual(slide.octaveOffset, 1)
        XCTAssertEqual(slide.fineTuneCents, -18)

        // The step sequence carries the volume sequence. E5 mutes the voice
        // and starts the window in the same tick, as Hippel's replay switches
        // DMA back on before the frame ends: the first tick sounds.
        let sequence = slide.synthProgram.stepSequence
        XCTAssertTrue(sequence.isEnabled)
        XCTAssertEqual(sequence.ticksPerStep, 1)
        XCTAssertNil(sequence.loopStart)
        XCTAssertEqual(sequence.steps.map(\.volume), [64, 48, 32])
        XCTAssertTrue(sequence.steps.allSatisfy { $0.pitch == 0 })
        XCTAssertEqual((0..<4).map { macro.entry(atTick: $0).volumeScale }, [64, 48, 32, 32])

        // The second program first hits sample 1 for two ticks at period 428:
        // 64 bytes of one-shot, then silence. An attack follows the cell's
        // pitch, so this fixed-pitch one is tuned for the note the song plays
        // the program at. Tuned for the trace note C-4 instead, the rate
        // would be clock/428.
        XCTAssertEqual(struck.windowBank?.frameOffsets, windows)
        XCTAssertEqual(struck.synthProgram.stepSequence, sequence)
        let attack = try XCTUnwrap(struck.attack)
        XCTAssertEqual(attack.name, "Sample 01")
        XCTAssertEqual(attack.metadata.sampleRate, HippelModule.paulaClock / 214, accuracy: 0.001)
        XCTAssertEqual(attack.frames.count, 331)
        XCTAssertEqual(Array(attack.frames.prefix(16)), (0..<16).map { $0 % 16 < 8 ? 0.625 : -0.625 })
        XCTAssertTrue(attack.frames.dropFirst(64).allSatisfy { $0 == 0 })
        XCTAssertEqual(attack.rootNote, Note(.c, octave: 5), "root and fine tune cancel the bank's tuning")
        XCTAssertEqual(attack.fineTuneCents, 18)
        XCTAssertEqual(attack.crossfadeCycles, 0)

        // The cells keep their notes and exact periods.
        let row = song.patterns[0].rows[0]
        XCTAssertEqual(row.cells[0].note, Note(.c, octave: 4))
        XCTAssertEqual(row.cells[0].amigaPeriod, 214)
        XCTAssertEqual(row.cells[0].instrument, 0)
        XCTAssertEqual(row.cells[1].note, Note(.c, octave: 3))
        XCTAssertEqual(row.cells[1].amigaPeriod, 428)
        XCTAssertEqual(row.cells[1].instrument, 1)
        XCTAssertTrue(conversion.report.contains { $0.contains("window bank of sample 0") && $0.contains("15 frames") })
        XCTAssertTrue(conversion.report.contains { $0.contains("at a fixed pitch, exact for C-3") })
        XCTAssertFalse(conversion.report.contains { $0.contains("fixed-pitch attack dropped") },
                       "the PCM attack plays the fixed-pitch ticks")
        XCTAssertEqual(try PaulincheProjectCodec.decode(PaulincheProjectCodec.encode(song)), song)
    }

    func testWaveformProgramsBecomeTickTables() throws {
        // One program alternates two looped 32-byte waveforms, the second an
        // octave up, played at C-3 on channel 1 and C-4 on channel 2. At C-4
        // the octave runs into the period table's clamp at 113.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x01, 0x00, 0xe2, 0x02, 0x0c, 0xe0, 0x00]],
            envelopes: [[1, 0, 0, 0, 0, 0x40, 0x30, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00], // C-3 for 16 rows
                [0xfe, 0x0f, 0x24, 0x00, 0xff, 0x00], // C-4
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 2, 0, 0, 2, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3],
            samples: [
                COSOSample(data: [UInt8](repeating: 0, count: 16)),
                COSOSample(data: (0..<32).map { UInt8(bitPattern: Int8($0 < 16 ? 96 : -96)) }, loopLengthWords: 16),
                COSOSample(data: (0..<32).map { UInt8(bitPattern: Int8($0 * 6 - 96)) }, loopLengthWords: 16),
            ])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Tables")
        let song = conversion.song
        XCTAssertEqual(song.instruments.count, 2)
        guard case let .wavetable(low) = song.instruments[0], case let .wavetable(high) = song.instruments[1] else {
            return XCTFail("expected wavetable instruments, got \(song.instruments)")
        }
        XCTAssertEqual(low.name, "Sample 01+Sample 02 Table C-3")
        XCTAssertEqual(high.name, "Sample 01+Sample 02 Table C-4")

        // Both waveforms, each repeated to a 64-byte frame, tuned like a
        // 64-byte window: 18 cents down, the octave left to the table.
        XCTAssertEqual(low.frameCount, 2)
        XCTAssertEqual(low.frameSize, 64)
        XCTAssertEqual(low.windowBank?.frameOffsets, [0, 64])
        XCTAssertEqual(Array(low.frames[0..<32]), Array(low.frames[32..<64]))
        XCTAssertEqual(low.frames[0], 0.75)
        XCTAssertEqual(low.frames[64], -0.75)
        XCTAssertEqual(low.octaveOffset, 0)
        XCTAssertEqual(low.fineTuneCents, -18)
        XCTAssertNil(low.attack)

        // Per tick: the waveform, the period over the cell's, the volume.
        // The octave halves the period: 214 over 428 at C-3, but only to the
        // clamp, 113 over 214, at C-4. E2 restarts the volume sequence with
        // every waveform, so the volume stays at its first value.
        let table = try XCTUnwrap(low.synthProgram.tickTable)
        XCTAssertEqual(table.entries, [
            .init(frame: 0, periodScale: 256, volume: 64),
            .init(frame: 1, periodScale: 128, volume: 64),
        ])
        XCTAssertEqual(table.loopStart, 0)
        XCTAssertEqual(high.synthProgram.tickTable?.entries.map(\.periodScale), [256, 135])
        XCTAssertEqual(WavetableMacroCompiler.compile(low).entries.map(\.frameIndex), [0, 1])

        // The cells carry the exact periods and pick the note's variant;
        // the table plays what the tracker arpeggio approximated.
        let row = song.patterns[0].rows[0]
        XCTAssertEqual(row.cells[0].note, Note(.c, octave: 3))
        XCTAssertEqual(row.cells[0].amigaPeriod, 428)
        XCTAssertEqual(row.cells[0].instrument, 0)
        XCTAssertEqual(row.cells[1].amigaPeriod, 214)
        XCTAssertEqual(row.cells[1].instrument, 1)
        XCTAssertTrue(song.patterns[0].rows.allSatisfy { $0.cells[0].effect == nil || $0.cells[0].effect?.code == "D" })
        XCTAssertTrue(conversion.report.contains { $0.contains("instruments 1, 2: tick table") && $0.contains("2 note variants") },
                      conversion.report.joined(separator: "\n"))
        XCTAssertEqual(try PaulincheProjectCodec.decode(PaulincheProjectCodec.encode(song)), song)
    }

    func testASampleHitBeforeTheWaveformsBecomesTheAttack() throws {
        // A 64-byte one-shot at the fixed pitch 0x98 (period 428) for one
        // tick, then a looped waveform at the note's pitch.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x00, 0x98, 0xe2, 0x01, 0x00, 0xe1]],
            envelopes: [[1, 0, 0, 0, 0, 0x40, 0x30, 0x20, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x24, 0x00, 0xff, 0x00], // C-4 for 16 rows
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3],
            samples: [
                COSOSample(data: (0..<64).map { UInt8(bitPattern: Int8($0 % 16 < 8 ? 80 : -80)) }),
                COSOSample(data: (0..<32).map { UInt8(bitPattern: Int8($0 < 16 ? 96 : -96)) }, loopLengthWords: 16),
            ])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Attack")
        guard case let .wavetable(wave) = conversion.song.instruments.first else {
            return XCTFail("expected a wavetable, got \(conversion.song.instruments)")
        }
        XCTAssertEqual(wave.frameCount, 1)
        let attack = try XCTUnwrap(wave.attack)
        XCTAssertEqual(attack.name, "Sample 00")
        // One tick at clock/428, a few frames short; the cell's period 214
        // plays it at that rate.
        let rate = (HippelModule.paulaClock / 428).rounded()
        XCTAssertEqual(attack.frames.count, Int(rate / 50) - 4)
        XCTAssertEqual(attack.metadata.sampleRate, rate * 214 / 214, accuracy: 0.001)
        XCTAssertEqual(Array(attack.frames.prefix(8)), Array(repeating: 0.625, count: 8))
        XCTAssertEqual(attack.rootNote, Note(.c, octave: 4))
        XCTAssertEqual(attack.fineTuneCents, 18, "cancels the frames' tuning")
        XCTAssertEqual(attack.crossfadeCycles, 0)
        // The table starts with the waveform on the program's second tick,
        // whose E2 restarts the volume sequence; the last volume holds.
        XCTAssertEqual(wave.synthProgram.tickTable?.entries, [
            .init(frame: 0, periodScale: 256, volume: 64),
            .init(frame: 0, periodScale: 256, volume: 48),
            .init(frame: 0, periodScale: 256, volume: 32),
        ])
        XCTAssertNil(wave.synthProgram.tickTable?.loopStart)
        XCTAssertTrue(conversion.report.contains { $0.contains("1-tick attack from Sample 00") },
                      conversion.report.joined(separator: "\n"))
    }

    func testWindowLengthsTuneByOctavesCentsAndSemitones() {
        typealias Tuning = HippelSlideMapper.Tuning
        XCTAssertEqual(HippelSlideMapper.frameTuning(windowLength: 64), Tuning(octaves: 0, cents: -18, semitones: 0))
        XCTAssertEqual(HippelSlideMapper.frameTuning(windowLength: 32), Tuning(octaves: 1, cents: -18, semitones: 0))
        XCTAssertEqual(HippelSlideMapper.frameTuning(windowLength: 256), Tuning(octaves: -2, cents: -18, semitones: 0))
        XCTAssertEqual(HippelSlideMapper.frameTuning(windowLength: 48), Tuning(octaves: 0, cents: -20, semitones: 5))
        XCTAssertNil(HippelSlideMapper.frameTuning(windowLength: 4_096))
    }

    func testVolumeSequencesFitTheStepSequence() {
        let held = HippelSlideMapper.volumeSequence([0, 64, 48, 32, 32, 32], pitch: 0, loops: true)
        XCTAssertEqual(held.sequence.steps.map(\.volume), [0, 64, 48, 32])
        XCTAssertNil(held.sequence.loopStart)

        let tremolo = HippelSlideMapper.volumeSequence([64, 40, 20, 40, 20, 40, 20, 40, 20, 40], pitch: 0, loops: true)
        XCTAssertEqual(tremolo.sequence.steps.map(\.volume), [64, 40, 20])
        XCTAssertEqual(tremolo.sequence.loopStart, 1)

        let slow = HippelSlideMapper.volumeSequence([64, 64, 32, 32, 16, 16, 0], pitch: 3, loops: true)
        XCTAssertEqual(slow.sequence.ticksPerStep, 2)
        XCTAssertEqual(slow.sequence.steps.map(\.volume), [64, 32, 16, 0])
        XCTAssertTrue(slow.sequence.steps.allSatisfy { $0.pitch == 3 })

        let fade = HippelSlideMapper.volumeSequence((0..<40).map { 64 - $0 }, pitch: 0, loops: true)
        XCTAssertLessThanOrEqual(fade.sequence.steps.count, InstrumentStepSequence.maxSteps)
        XCTAssertTrue(fade.summary.contains("approximated"), fade.summary)

        XCTAssertFalse(HippelSlideMapper.volumeSequence([64, 64], pitch: 0, loops: true).sequence.isEnabled)
    }

    func testAWindowStartedOnAMutedVoiceSoundsInTheSameTick() {
        // Hippel's replays switch a channel's DMA off (at period 4) and on
        // again before the frame ends: Paula starts the region queued after
        // the mute within the tick, not with the next one.
        let samples = [HippelModule.Sample(name: "S", data: (0..<64).map { Int8($0 % 8 < 4 ? 64 : -64) },
                                           loopStart: 0, loopLength: 64)]
        var paula = HippelPaulaVoice()
        paula.apply([.play(sample: 0, start: 0, length: 64)])
        paula.apply([.mute, .queue(sample: 0, start: 16, length: 32), .loop(start: 16, length: 32)])
        XCTAssertEqual(paula.playing?.sample, 0)
        XCTAssertEqual(paula.playing?.position, 16)
        XCTAssertEqual(paula.upcomingWindow, .init(sample: 0, start: 16, length: 32))
        var output: [Float] = []
        paula.render(frameCount: 8, period: 214, volume: 64, rate: HippelModule.paulaClock / 214,
                     samples: samples, into: &output)
        XCTAssertEqual(output.first, 0.5)
    }

    func testRowEffectsDisplaceAHeldVibratoRatherThanATie() {
        // A position shorter than a bar ends with D00. With every channel's
        // effect taken, it replaces a vibrato going on under a held note:
        // losing a tie would restart the note.
        var cells = [
            PatternCell(effect: EffectCommand(code: "4", argument: 0x91)),
            PatternCell(note: Note(.c, octave: 4), effect: .legato()),
            PatternCell(effect: EffectCommand(code: "4", argument: 0x91)),
            PatternCell(note: Note(.c, octave: 4), effect: .legato()),
        ]
        XCTAssertFalse(HippelSongBuilder.place(EffectCommand(code: "D", argument: 0), in: &cells))
        XCTAssertEqual(cells.map { $0.effect?.code }, ["4", "L", "D", "L"])

        var free = [PatternCell(note: Note(.c, octave: 4), effect: .legato()), PatternCell()]
        XCTAssertTrue(HippelSongBuilder.place(EffectCommand(code: "D", argument: 0), in: &free))
        XCTAssertEqual(free.map { $0.effect?.code }, ["L", "D"])
    }

    func testRenderedProgramsGetARenderingPerNote() throws {
        // A one-tick hit of sample 0, then a long one-shot tone: no waveform
        // loops, so the program is rendered. A rendering ties the program's
        // timing to the pitch it was made at, so C-3 and C-4 each get their
        // own, which their cells play at its rate.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x00, 0x00, 0xe2, 0x01, 0x00, 0xe1]],
            envelopes: [[1, 0, 0, 0, 0, 0x40, 0x30, 0x20, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00], // C-3 for 16 rows
                [0xfe, 0x0f, 0x24, 0x00, 0xff, 0x00], // C-4
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 2, 0, 0, 2, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3],
            samples: [
                COSOSample(data: (0..<64).map { UInt8(bitPattern: Int8(truncatingIfNeeded: ($0 * 37) % 200 - 100)) }),
                COSOSample(data: (0..<2_048).map { UInt8(bitPattern: Int8($0 % 32 < 16 ? 90 : -90)) }),
            ])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Renderings")
        let song = conversion.song
        XCTAssertEqual(song.instruments.count, 2)
        guard case let .sample(low) = song.instruments[0], case let .sample(high) = song.instruments[1] else {
            return XCTFail("expected sample instruments, got \(song.instruments)")
        }
        XCTAssertEqual(low.name, "Sample 00+Sample 01 C-3")
        XCTAssertEqual(high.name, "Sample 00+Sample 01 C-4")
        XCTAssertEqual(low.metadata.sampleRate, (HippelModule.paulaClock / 428).rounded(), accuracy: 0.5)
        XCTAssertEqual(high.metadata.sampleRate, (HippelModule.paulaClock / 214).rounded(), accuracy: 0.5)
        let row = song.patterns[0].rows[0]
        XCTAssertEqual(row.cells[0].instrument, 0)
        XCTAssertEqual(row.cells[0].note, Note(.c, octave: 4), "a rendering plays at its own rate at C-4")
        XCTAssertEqual(row.cells[1].instrument, 1)
        XCTAssertEqual(row.cells[1].note, Note(.c, octave: 4))
        XCTAssertTrue(conversion.report.contains { $0.contains("note-relative pitch, for 2 notes") },
                      conversion.report.joined(separator: "\n"))
    }

    func testASampleHitBeforeAStillWindowKeepsTheHit() throws {
        // A one-tick hit of sample 1 at a fixed pitch, then E5 holds a
        // window of sample 0 still (delta 0).
        func convert(windowWords: Int) throws -> HippelImporter.Conversion {
            let window: [UInt8] = [0xe5, 0x00, 0x00, 0x00, UInt8(windowWords >> 8), UInt8(windowWords & 0xff),
                                   0x00, 0x00, 0x00, 0x00]
            let data = makeCOSO(
                frequencies: [[0xe2, 0x01, 0xb9] + window + [0xe1]],
                envelopes: [[1, 0, 0, 0, 0, 0x40, 0xe1]],
                tracks: [
                    [0xfe, 0x07, 0x18, 0x00, 0xff, 0x00], // C-3 for 8 rows
                    [0xfd, 0x07, 0xff, 0x00],
                ],
                positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
                subSong: [0, 0, 0, 0, 0, 3],
                samples: [
                    COSOSample(data: (0..<16_384).map { UInt8(bitPattern: Int8($0 % 64 < 32 ? 60 : -60)) }),
                    COSOSample(data: (0..<64).map { UInt8(bitPattern: Int8(truncatingIfNeeded: ($0 * 37) % 200 - 100)) }),
                ])
            return try HippelImporter.convert(data, fallbackTitle: "Hit and window")
        }

        // An 8192-byte window is too long to tune as a wavetable frame or to
        // hold in a tick table, and the window alone would drop the hit.
        // Like any other chain of samples, the program is rendered.
        let long = try convert(windowWords: 4_096)
        let longReport = long.report.joined(separator: "\n")
        XCTAssertEqual(long.song.instruments.count, 1, longReport)
        guard case let .sample(rendered) = long.song.instruments[0] else {
            return XCTFail("expected a sample instrument, got \(long.song.instruments)")
        }
        XCTAssertEqual(rendered.name, "Sample 01+Sample 00")
        XCTAssertTrue(long.report.contains { $0.contains("rendered") && $0.contains("samples 1, 0") }, longReport)
        XCTAssertFalse(longReport.contains("attack dropped"), longReport)
        // The hit sounds first: the rendering opens with sample 1's bytes,
        // not the window's steady ±60.
        let opening = rendered.frames.prefix(16).map { ($0 * 128).rounded() }
        XCTAssertTrue(opening.contains { abs($0) != 60 && $0 != 0 }, "\(opening)")

        // A 1024-byte window tunes: it becomes a one-frame bank with the hit
        // as its attack.
        let short = try convert(windowWords: 512)
        let shortReport = short.report.joined(separator: "\n")
        guard case let .wavetable(bank) = short.song.instruments.first else {
            return XCTFail("expected a wavetable instrument, got \(short.song.instruments)")
        }
        XCTAssertEqual(bank.windowBank?.frameOffsets, [0], shortReport)
        XCTAssertEqual(bank.frameSize, 1_024)
        XCTAssertEqual(try XCTUnwrap(bank.attack).name, "Sample 01")
        XCTAssertFalse(shortReport.contains("attack dropped"), shortReport)
    }

    func testARenderingThatEndsOnALoopLoopsIt() throws {
        // A one-tick hit of sample 0, then sample 1 looping all its 2048
        // bytes, too long for a wavetable frame: the program is rendered. It
        // holds still from its second tick, so it renders at twice C-3's
        // rate (period 428), two frames per byte, and loops one repetition
        // of sample 1 at the volume it ends on, which it holds: no envelope
        // is left.
        let tone = (0..<2_048).map { UInt8(bitPattern: Int8(truncatingIfNeeded: ($0 * 7) % 180 - 90)) }
        let data = makeCOSO(
            frequencies: [[0xe2, 0x00, 0x00, 0xe2, 0x01, 0x00, 0xe1]],
            envelopes: [[1, 0, 0, 0, 0, 0x40, 0x30, 0x20, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00], // C-3 for 16 rows
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3],
            samples: [
                COSOSample(data: (0..<64).map { UInt8(bitPattern: Int8(truncatingIfNeeded: ($0 * 37) % 200 - 100)) }),
                COSOSample(data: tone, loopLengthWords: 1_024),
            ])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Held loop")
        guard case let .sample(instrument) = conversion.song.instruments.first else {
            return XCTFail("expected a rendered sample instrument")
        }
        XCTAssertEqual(instrument.metadata.sampleRate, 2 * HippelModule.paulaClock / 428, accuracy: 1e-6)
        let loop = try XCTUnwrap(instrument.loop)
        XCTAssertEqual(loop.endFrame, instrument.frames.count)
        XCTAssertEqual(loop.endFrame - loop.startFrame, 4_096)
        // The loop is sample 1 at volume 32, each byte twice, from some byte
        // and half of it on.
        let looped = Array(instrument.frames[loop.startFrame..<loop.endFrame])
        let matches = (0..<2_048).contains { byte in
            (0..<2).contains { half in
                looped.indices.allSatisfy {
                    looped[$0] == Float(Int8(bitPattern: tone[(byte + ($0 + half) / 2) % 2_048])) / 128 * 0.5
                }
            }
        }
        XCTAssertTrue(matches, "the loop repeats sample 1")
        XCTAssertNil(instrument.volumeEnvelope)
        XCTAssertTrue(conversion.report.contains { $0.contains("looping the loop it holds") },
                      conversion.report.joined(separator: "\n"))
    }

    func testARenderingHandsTheVolumeOnToAnEnvelopePastItsRenderedTicks() throws {
        // The same held loop under a 320-tick note whose volume steps 64,
        // 48, 32 every 130 ticks. The rendering covers 250 ticks with the
        // volume in it, so the step to 48 is in the frames; the loop sounds
        // at 48, and the step to 32 past the rendered ticks becomes an
        // envelope: 32 of 48 is 43 of 64.
        let tone = (0..<2_048).map { UInt8(bitPattern: Int8(truncatingIfNeeded: ($0 * 7) % 180 - 90)) }
        let data = makeCOSO(
            frequencies: [[0xe2, 0x00, 0x00, 0xe2, 0x01, 0x00, 0xe1]],
            envelopes: [[130, 0, 0, 0, 0, 0x40, 0x30, 0x20, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00], // C-3 for 16 rows
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 20],
            samples: [
                COSOSample(data: (0..<64).map { UInt8(bitPattern: Int8(truncatingIfNeeded: ($0 * 37) % 200 - 100)) }),
                COSOSample(data: tone, loopLengthWords: 1_024),
            ])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Held loop, long note")
        guard case let .sample(instrument) = conversion.song.instruments.first else {
            return XCTFail("expected a rendered sample instrument")
        }
        let loop = try XCTUnwrap(instrument.loop)
        let framesPerTick = instrument.metadata.sampleRate / 50
        func peak(_ ticks: Range<Int>) -> Float {
            let range = Int(Double(ticks.lowerBound) * framesPerTick)..<Int(Double(ticks.upperBound) * framesPerTick)
            guard range.upperBound <= instrument.frames.count else {
                XCTFail("the rendering ends at frame \(instrument.frames.count), before tick \(ticks.upperBound)")
                return 0
            }
            return instrument.frames[range].map(abs).max() ?? 0
        }
        XCTAssertEqual(peak(10..<100), 90.0 / 128, accuracy: 1e-6)
        XCTAssertEqual(peak(140..<230), 90.0 / 128 * 0.75, accuracy: 1e-6)
        XCTAssertEqual(instrument.frames[loop.startFrame..<loop.endFrame].map(abs).max() ?? 0, 90.0 / 128 * 0.75, accuracy: 1e-6)
        let envelope = try XCTUnwrap(instrument.volumeEnvelope)
        XCTAssertEqual(envelope.points.map(\.value), [64, 64, 43])
        XCTAssertEqual(envelope.points[1].tick, envelope.points[2].tick)
        XCTAssertGreaterThan(envelope.points[1].tick, 250)
    }

    func testATickTableThatFallsSilentHoldsSilence() throws {
        // A waveform whose pitch steps 0, 3, 0, 7, three ticks each, has no
        // arpeggio a cell can carry, so it becomes a tick table. Its volume
        // sequence dies away within a 16-row note: the table ends silent
        // rather than holding its last audible tick.
        let data = makeCOSO(
            frequencies: [[0xe2, 0x01, 0, 0, 0, 3, 3, 3, 0, 0, 0, 7, 7, 7, 0xe0, 0x02]],
            envelopes: [[5, 0, 0, 0, 0, 0x30, 0x20, 0x10, 0x00, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00], // C-3 for 16 rows
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Silent tail")
        guard case let .wavetable(instrument) = conversion.song.instruments.first,
              let table = instrument.synthProgram.tickTable
        else { return XCTFail("expected a tick table, got \(conversion.report)") }
        XCTAssertNil(table.loopStart)
        XCTAssertEqual(table.entries.last?.volume, 0)
        XCTAssertTrue(table.entries.dropLast().allSatisfy { $0.volume > 0 })
    }

    func testASlideAcrossSamplesBecomesATickTable() throws {
        // Two ticks of a 32-byte window of sample 0, then one of sample 1: a
        // window bank slides through one sample, a tick table replays both.
        let window: (UInt8) -> [UInt8] = { [0xe5, $0, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00] }
        let data = makeCOSO(
            frequencies: [window(0) + [0x00, 0x00] + window(1) + [0x00, 0xe1]],
            envelopes: [[1, 0, 0, 0, 0, 0x40, 0xe1]],
            tracks: [
                [0xfe, 0x0f, 0x18, 0x00, 0xff, 0x00], // C-3 for 16 rows
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3],
            samples: [
                COSOSample(data: (0..<64).map { UInt8(bitPattern: Int8(truncatingIfNeeded: ($0 * 37) % 200 - 100)) }),
                COSOSample(data: (0..<64).map { UInt8(bitPattern: Int8($0 % 16 < 8 ? 80 : -80)) }),
            ])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Two samples")
        guard case let .wavetable(instrument) = conversion.song.instruments.first,
              let table = instrument.synthProgram.tickTable
        else { return XCTFail("expected a tick table, got \(conversion.report)") }
        XCTAssertEqual(instrument.frameCount, 2)
        XCTAssertEqual(table.entries.prefix(3).map(\.frame), [0, 0, 1])
        XCTAssertTrue(conversion.report.contains { $0.contains("tick table") && $0.contains("several samples") },
                      conversion.report.joined(separator: "\n"))
    }

    func testANoteOnTheRunningSampleCarriesItOnFromWherePaulaIs() throws {
        // E7 starts sample 0 only when it is not the one playing: the second
        // C-4 restarts the volume sequence but not the sample, which has
        // played six ticks at period 214 by then. 9xx starts the cell there.
        let data = makeCOSO(
            frequencies: [[0xe7, 0x00, 0x00, 0xe1]],
            envelopes: [[1, 0, 0, 0, 0, 0x40, 0x30, 0xe1]],
            tracks: [
                [0xfe, 0x01, 0x24, 0x00, 0x24, 0x00, 0xff, 0x00], // C-4 twice, two rows each
                [0xfd, 0x03, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3],
            samples: [COSOSample(data: (0..<4_096).map { UInt8(bitPattern: Int8($0 % 32 < 16 ? 90 : -90)) })])
        let conversion = try HippelImporter.convert(data, fallbackTitle: "Carry On")
        let song = conversion.song
        let notes = song.patterns[0].rows.map { $0.cells[0] }.filter { $0.note != nil }
        XCTAssertEqual(notes.count, 2)
        XCTAssertNil(notes.first?.effect)
        XCTAssertEqual(notes.last?.instrument, 0)
        XCTAssertEqual(notes.last?.effect?.code, "9")
        XCTAssertEqual(song.speed, 6, "notes only on even rows merge them")
        let played = Int(6 * HippelModule.paulaClock / 214 / 50)
        XCTAssertEqual(notes.last?.effect?.exactSampleOffsetFrame, played)
        XCTAssertTrue(conversion.report.contains { $0.contains("carry the running sample on") },
                      conversion.report.joined(separator: "\n"))
    }

    func testRefusesSampleBanksAndModulesWithoutTheirSamples() {
        var bank = makeCOSO()
        bank.replaceSubrange(12..<16, with: [0, 0, 0, 0]) // no tracks
        XCTAssertThrowsError(try HippelModule(data: bank)) { XCTAssertEqual($0 as? HippelImportError, .noSong) }

        var external = makeCOSO()
        let size = external.count
        external.replaceSubrange(28..<32, with: [UInt8(size >> 24), UInt8(size >> 16 & 0xff), UInt8(size >> 8 & 0xff),
                                                 UInt8(size & 0xff)]) // sample data at the end of the file
        XCTAssertThrowsError(try HippelModule(data: external)) {
            XCTAssertEqual($0 as? HippelImportError, .externalSampleData)
        }
    }

    func testACutShortSamplePlaysItsMissingBytesAsSilence() throws {
        let tone = COSOSample(data: (0..<1_600).map { UInt8(bitPattern: Int8($0 % 32 < 16 ? 96 : -96)) },
                              loopLengthWords: 800)
        let whole = makeCOSO(samples: [COSOSample(data: [UInt8](repeating: 0x40, count: 64)), tone])
        let data = whole.prefix(whole.count - 100)
        let module = try HippelModule(data: Data(data))
        XCTAssertEqual(module.missingSampleBytes, [1: 100])
        XCTAssertEqual(module.samples[1].data.count, 1_600)
        XCTAssertTrue(module.samples[1].data.suffix(100).allSatisfy { $0 == 0 })
        let conversion = try HippelImporter.convert(Data(data), fallbackTitle: "Cut")
        XCTAssertTrue(conversion.report.contains { $0.contains("sample 1's last 100 of 1600 bytes are missing") },
                      conversion.report.joined(separator: "\n"))
    }

    func testSevenVoiceCOSOModulesKeepTheirVoicesAndTempo() throws {
        let data = makeSevenVoiceCOSO(tempo: 0)
        let module = try HippelModule(data: data)
        XCTAssertEqual(module.voiceCount, 7)
        XCTAssertEqual(module.positions.first?.count, 7)
        // The player's timer: clock / ((tempo + 256) * 14318) * 50 Hz.
        XCTAssertEqual(module.tickRate, HippelModule.paulaClock / Double(256 * 14_318) * 50, accuracy: 1e-9)

        let conversion = try HippelImporter.convert(data, fallbackTitle: "Seven")
        let song = conversion.song
        XCTAssertEqual(song.channelCount, 7)
        XCTAssertEqual(song.tempo, 121, "48.38 Hz ticks at 2.5 BPM per Hz")
        XCTAssertEqual(song.patterns[0].rows[0].cells.count, 7)
        XCTAssertEqual(song.patterns[0].rows[0].cells[0].note, Note(.c, octave: 4))
        XCTAssertEqual(song.patterns[0].rows[0].cells[6].note, Note(.e, octave: 4))
        XCTAssertTrue(conversion.report.contains { $0.contains("Seven voices") }, conversion.report.joined(separator: "\n"))
    }

    // MARK: - Fixtures

    /// A seven-voice COSO module: positions of four bytes per voice (track,
    /// note transpose, envelope transpose, command; voice 1's envelope
    /// transpose of the first position is the tempo), eight-byte sub-songs
    /// and eight bytes of padding before the sample table. Voice 1 plays
    /// C-4, voice 7 E-4 and the others rest.
    private func makeSevenVoiceCOSO(tempo: Int8) -> Data {
        var file = [UInt8](repeating: 0, count: 64)
        func bigEndian(_ value: Int, bytes: Int) -> [UInt8] {
            (0..<bytes).map { UInt8((value >> (8 * (bytes - 1 - $0))) & 0xff) }
        }
        func appendTable(_ entries: [[UInt8]]) -> Int {
            let table = file.count
            file += [UInt8](repeating: 0, count: entries.count * 2)
            for (index, entry) in entries.enumerated() {
                file.replaceSubrange((table + index * 2)..<(table + index * 2 + 2), with: bigEndian(file.count, bytes: 2))
                file += entry
            }
            return table
        }
        let frequencyTable = appendTable([[0xe2, 0x00, 0x00, 0xe1]])
        let envelopeTable = appendTable([[1, 0, 0, 0, 0, 0x40, 0xe1]])
        let trackTable = appendTable([
            [0xfe, 0x0f, 0x24, 0x00, 0xff, 0x00], // C-4 for 16 rows
            [0xfd, 0x0f, 0xff, 0x00],
            [0xfe, 0x0f, 0x28, 0x00, 0xff, 0x00], // E-4
        ])
        let positionOffset = file.count
        file += [0, 0, UInt8(bitPattern: tempo), 0]
        for _ in 1..<6 { file += [1, 0, 0, 0] }
        file += [2, 0, 0, 0]
        let subSongOffset = file.count
        file += [0, 0, 0, 0, 0, 0, 0, 3] + [UInt8](repeating: 0, count: 8)
        let sampleInfoOffset = file.count
        file += bigEndian(0, bytes: 4) + bigEndian(16, bytes: 2) + bigEndian(0, bytes: 2) + bigEndian(16, bytes: 2)
        let sampleDataOffset = file.count
        file += (0..<32).map { UInt8(bitPattern: Int8($0 < 16 ? 96 : -96)) }
        file += [UInt8](repeating: 0, count: max(64, 1_100 - file.count))

        file.replaceSubrange(0..<4, with: Array("COSO".utf8))
        for (index, offset) in [frequencyTable, envelopeTable, trackTable, positionOffset, subSongOffset,
                                sampleInfoOffset, sampleDataOffset].enumerated()
        {
            file.replaceSubrange((4 + index * 4)..<(8 + index * 4), with: bigEndian(offset, bytes: 4))
        }
        file.replaceSubrange(32..<36, with: Array("TFMX".utf8))
        file.replaceSubrange(36..<44, with: bigEndian(0, bytes: 2) + bigEndian(0, bytes: 2) + bigEndian(2, bytes: 2)
            + bigEndian(0, bytes: 2))
        file.replaceSubrange(48..<52, with: bigEndian(1, bytes: 2) + bigEndian(1, bytes: 2))
        return Data(file)
    }

    private struct COSOSample {
        var data: [UInt8]
        var loopStartWords = 0
        /// One word marks a one-shot sample.
        var loopLengthWords = 1
    }

    /// A four-voice COSO module laid out like the real thing: section offset
    /// table, "TFMX" counts, packed frequency and envelope sequences, tracks
    /// with row-speed bytes, two positions and two samples. Its checksum
    /// selects the default (latest) player variant.
    private func makeCOSO(
        sampleCount: Int? = nil,
        frequencies: [[UInt8]] = [
            [0xe2, 0x00, 0xa4, 0xe1], // drum: sample 0 at the fixed note 0x24
            [0xe2, 0x01, 0x00, 0x04, 0x07, 0xe0, 0x02, 0x00], // chord: 0, 4, 7 forever
        ],
        envelopes: [[UInt8]] = [
            [1, 0, 0, 0, 0, 0x40, 0x30, 0x20, 0x10, 0x00, 0xe1, 0x00],
            [1, 1, 0, 0, 0, 0x40, 0x38, 0x30, 0xe1, 0x00],
        ],
        tracks: [[UInt8]] = [
            [0xfe, 0x01, 0x18, 0x00, 0x18, 0x00, 0xff, 0x00], // two drum hits, two rows each
            [0xfe, 0x03, 0x0c, 0x01, 0xff, 0x00], // one chord, four rows
            [0xfd, 0x03, 0xff, 0x00], // four rows of rest
        ],
        positions: [[UInt8]] = [
            [0, 0, 0, 1, 0, 0, 2, 0, 0, 2, 0, 0],
            [0, 2, 0, 1, 2, 0xf8, 2, 0, 0xe4, 2, 0, 0], // transpose, fade, speed
        ],
        subSong: [UInt8] = [0, 0, 0, 1, 0, 3],
        samples: [COSOSample] = [
            COSOSample(data: (0..<64).map { UInt8(bitPattern: Int8(truncatingIfNeeded: ($0 * 37) % 200 - 100)) }),
            COSOSample(data: (0..<32).map { UInt8(bitPattern: Int8($0 < 16 ? 96 : -96)) }, loopLengthWords: 16),
        ]
    ) -> Data {
        var file = [UInt8](repeating: 0, count: 64)
        func appendTable(_ entries: [[UInt8]]) -> Int {
            let table = file.count
            file += [UInt8](repeating: 0, count: entries.count * 2)
            for (index, entry) in entries.enumerated() {
                file[table + index * 2] = UInt8(file.count >> 8)
                file[table + index * 2 + 1] = UInt8(file.count & 0xff)
                file += entry
            }
            return table
        }
        func bigEndian(_ value: Int, bytes: Int) -> [UInt8] {
            (0..<bytes).map { UInt8((value >> (8 * (bytes - 1 - $0))) & 0xff) }
        }
        let frequencyTable = appendTable(frequencies)
        let envelopeTable = appendTable(envelopes)
        let trackTable = appendTable(tracks)
        let positionOffset = file.count
        file += positions.flatMap { $0 }
        let subSongOffset = file.count
        file += subSong + [UInt8](repeating: 0, count: 6)
        let sampleInfoOffset = file.count
        var dataOffset = 0
        for sample in samples {
            file += bigEndian(dataOffset, bytes: 4) + bigEndian(sample.data.count / 2, bytes: 2)
                + bigEndian(sample.loopStartWords, bytes: 2) + bigEndian(sample.loopLengthWords, bytes: 2)
            dataOffset += sample.data.count
        }
        let sampleDataOffset = file.count
        file += samples.flatMap(\.data)
        file += [UInt8](repeating: 0, count: max(0, 1_100 - file.count))

        func put(_ value: Int, bytes: Int, at offset: Int) {
            file.replaceSubrange(offset..<(offset + bytes), with: bigEndian(value, bytes: bytes))
        }
        file.replaceSubrange(0..<4, with: Array("COSO".utf8))
        for (index, offset) in [frequencyTable, envelopeTable, trackTable, positionOffset, subSongOffset,
                                sampleInfoOffset, sampleDataOffset].enumerated()
        {
            put(offset, bytes: 4, at: 4 + index * 4)
        }
        file.replaceSubrange(32..<36, with: Array("TFMX".utf8))
        put(frequencies.count - 1, bytes: 2, at: 36)
        put(envelopes.count - 1, bytes: 2, at: 38)
        put(tracks.count - 1, bytes: 2, at: 40)
        put(positions.count - 1, bytes: 2, at: 42)
        put(1, bytes: 2, at: 48)
        put(sampleCount ?? samples.count, bytes: 2, at: 50)
        return Data(file)
    }

    /// Two programs that slide a 32-byte window through a 256-byte sample,
    /// 16 bytes a tick, on channels 1 and 2. The first starts with the slide
    /// at C-4; the second, played at C-3, hits a 64-byte sample for two ticks
    /// at the fixed pitch 0x98 (period 428) before it.
    private func makeSlidingCOSO() -> Data {
        // E5: sample 0, window at word 0, 16 words long, 8 words further on
        // every tick (speed 0), then the transpose byte for the same tick.
        let slide: [UInt8] = [0xe5, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x08, 0x00, 0x00]
        return makeCOSO(
            frequencies: [slide + [0xe1], [0xe2, 0x01, 0x98, 0x98] + slide + [0xe1]],
            envelopes: [
                [1, 0, 0, 0, 0, 0x40, 0x30, 0x20, 0xe1],
                [1, 1, 0, 0, 0, 0x40, 0x30, 0x20, 0xe1],
            ],
            tracks: [
                [0xfe, 0x0f, 0x24, 0x00, 0xff, 0x00], // C-4 for 16 rows
                [0xfe, 0x0f, 0x18, 0x01, 0xff, 0x00], // C-3
                [0xfd, 0x0f, 0xff, 0x00],
            ],
            positions: [[0, 0, 0, 1, 0, 0, 2, 0, 0, 2, 0, 0]],
            subSong: [0, 0, 0, 0, 0, 3],
            samples: [
                COSOSample(data: (0..<256).map { UInt8(bitPattern: Int8(truncatingIfNeeded: ($0 * 5) % 200 - 100)) }),
                COSOSample(data: (0..<64).map { UInt8(bitPattern: Int8($0 % 16 < 8 ? 80 : -80)) }),
            ])
    }

    /// A TFMX module as the parser would produce it from a Cybernoid II style
    /// player: muting triggers, vibrato and portamento version 1.
    private func makeTFMXModule() -> HippelModule {
        var variant = HippelPlayerVariant()
        variant.muteOnTrigger = true
        variant.resetSustain = true
        for command in [2, 3, 7, 8] { variant.effects[command] = 1 }
        func padded(_ bytes: [UInt8]) -> [UInt8] { bytes + [UInt8](repeating: 0, count: 64 - bytes.count) }
        var rows = [UInt8](repeating: 0, count: 32)
        rows.replaceSubrange(0..<2, with: [0x18, 0x00]) // C-3
        rows.replaceSubrange(2..<4, with: [0x00, 0x08]) // its info byte is the next note's slide speed
        rows.replaceSubrange(4..<6, with: [0x1a, 0x20]) // D-3 with portamento
        rows.replaceSubrange(16..<18, with: [0x9c, 0x00]) // legato E-3
        let silent = HippelModule.PositionVoice(track: 1, noteTranspose: 0, envelopeTranspose: 0)
        return HippelModule(
            format: .tfmx,
            variant: variant,
            frequencies: [padded([0xe2, 0x00, 0x00, 0xe1])],
            envelopes: [HippelModule.Envelope(speed: 1, frequencyNumber: 0, vibratoSpeed: 0, vibratoDepth: 0,
                                              vibratoDelay: 0, table: Array(padded([0x40, 0x38, 0x30, 0xe1]).prefix(59)))],
            tracks: [rows, [UInt8](repeating: 0, count: 32)],
            positions: [
                [HippelModule.PositionVoice(track: 0, noteTranspose: 0, envelopeTranspose: 0), silent, silent, silent],
                [HippelModule.PositionVoice(track: 1, noteTranspose: 0, envelopeTranspose: -128), silent, silent, silent],
            ],
            subSongs: [HippelModule.SubSong(startPosition: 0, lastPosition: 2, speed: 3)],
            samples: [HippelModule.Sample(name: "DF0:WAVE.D20", data: (0..<32).map { Int8($0 * 8 - 128) },
                                          loopStart: 0, loopLength: 32)])
    }
}
