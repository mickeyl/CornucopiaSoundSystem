import XCTest
import PaulincheCore
@testable import PaulincheIO

/// The TFMX converter on tiny songs built in memory (`TFMXTestSongs`).
final class TFMXImporterTests: XCTestCase {
    func testConversionHonoursCancellation() async throws {
        let (mdat, _) = Songs.songEnd()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try TFMXImporter.convert(mdat: mdat, smpl: Songs.samples())
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // Expected: the replay stops before completing the conversion.
        }
    }

    private typealias Songs = TFMXTestSongs

    private func convert(_ mdat: Data) throws -> TFMXImporter.Conversion {
        try TFMXImporter.convert(mdat: mdat, smpl: Songs.samples(), title: "Test")
    }

    private func sample(_ song: PaulincheSong, _ cell: PatternCell) throws -> SampleInstrument {
        let index = try XCTUnwrap(cell.instrument)
        guard case let .sample(sample) = song.instruments[index] else {
            XCTFail("instrument \(index) is not a sample")
            throw CancellationError()
        }
        return sample
    }

    /// The cells with notes on `channel`, in the order they play.
    private func notes(_ song: PaulincheSong, channel: Int) -> [PatternCell] {
        let patterns = Dictionary(uniqueKeysWithValues: song.patterns.map { ($0.id, $0) })
        return song.orders.flatMap { patterns[$0.patternID]?.rows.map { $0.cells[channel] } ?? [] }.filter { $0.note != nil }
    }

    func testRecognisesTFMXFileNames() throws {
        XCTAssertTrue(TFMXImporter.hasTFMXFileName(URL(fileURLWithPath: "/music/mdat.Turrican 2")))
        XCTAssertTrue(TFMXImporter.hasTFMXFileName(URL(fileURLWithPath: "/music/MDAT.title")))
        XCTAssertTrue(TFMXImporter.hasTFMXFileName(URL(fileURLWithPath: "/music/apidya.mdat")))
        XCTAssertTrue(TFMXImporter.hasTFMXFileName(URL(fileURLWithPath: "/music/song.tfx")))
        XCTAssertFalse(TFMXImporter.hasTFMXFileName(URL(fileURLWithPath: "/music/smpl.Turrican 2")))
        XCTAssertFalse(TFMXImporter.hasTFMXFileName(URL(fileURLWithPath: "/music/mdat-notes.txt")))
        XCTAssertEqual(TFMXImporter.title(for: URL(fileURLWithPath: "/music/mdat.Turrican 2")), "Turrican 2")
        XCTAssertEqual(TFMXImporter.title(for: URL(fileURLWithPath: "/music/Apidya.mdat")), "Apidya")
    }

    func testFindsTheSamplesNextToTheSong() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tfmx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (mdat, _) = Songs.songEnd()
        for name in ["mdat.one", "Two.mdat", "MDAT.three"] {
            try mdat.write(to: folder.appendingPathComponent(name))
        }
        for name in ["smpl.one", "Two.smpl", "smpl.THREE"] {
            try Songs.samples().write(to: folder.appendingPathComponent(name))
        }
        XCTAssertEqual(TFMXImporter.sampleURL(for: folder.appendingPathComponent("mdat.one"))?.lastPathComponent, "smpl.one")
        XCTAssertEqual(TFMXImporter.sampleURL(for: folder.appendingPathComponent("Two.mdat"))?.lastPathComponent, "Two.smpl")
        // On a case-sensitive volume only the search by name finds it.
        let three = try XCTUnwrap(TFMXImporter.sampleURL(for: folder.appendingPathComponent("MDAT.three")))
        XCTAssertEqual(three.lastPathComponent.lowercased(), "smpl.three")
        XCTAssertTrue(FileManager.default.fileExists(atPath: three.path))
        let song = try TFMXImporter.importSong(from: folder.appendingPathComponent("mdat.one"))
        XCTAssertEqual(song.title, "one")

        try mdat.write(to: folder.appendingPathComponent("mdat.lonely"))
        XCTAssertThrowsError(try TFMXImporter.load(from: folder.appendingPathComponent("mdat.lonely"))) { error in
            XCTAssertEqual(error as? TFMXImportError, .missingSamples("smpl.lonely"))
        }
    }

    func testAHeldNoteLoopsTheBlockPaulaRepeats() throws {
        let conversion = try convert(Songs.one(Songs.note(0) + Songs.rows(8) + Songs.hold, [Songs.sound() + Songs.stop]))
        let song = conversion.song
        XCTAssertEqual(song.channelCount, 4)
        XCTAssertEqual(song.title, "Test")
        let cell = try XCTUnwrap(notes(song, channel: 0).first)
        let sample = try sample(song, cell)
        // One byte a frame at the note's period: the 32-word square wave.
        let loop = try XCTUnwrap(sample.loop)
        XCTAssertEqual(loop.endFrame - loop.startFrame, 64)
        XCTAssertEqual(Set(sample.frames[loop.startFrame..<loop.endFrame]), [0.5, -0.5])
        XCTAssertNil(sample.volumeEnvelope, "the volume holds still")
        XCTAssertEqual(try PaulincheProjectCodec.decode(PaulincheProjectCodec.encode(song)), song)
    }

    func testAVibratoIsBakedInAndLoopsOverWholeCycles() throws {
        let vibrato = Songs.sound() + Songs.long(0x0C, 6, 0, 0x10) + Songs.stop
        let conversion = try convert(Songs.one(Songs.note(0) + Songs.rows(8) + Songs.hold, [vibrato]))
        let sample = try sample(conversion.song, try XCTUnwrap(notes(conversion.song, channel: 0).first))
        let loop = try XCTUnwrap(sample.loop, "a vibrato repeats: the stream loops")
        XCTAssertGreaterThan(loop.endFrame - loop.startFrame, 64)
        XCTAssertFalse(isPeriodic(sample.frames, every: 64), "the pitch changes are in the stream")
        XCTAssertFalse(conversion.report.contains { $0.contains("keep their main pitch") }, conversion.report.joined(separator: "\n"))
    }

    func testALoopReadAtAnotherRateTakesThePassesItNeeds() throws {
        XCTAssertEqual(TFMXInstrumentMapper.loopPasses(bytes: 16, step: 1).passes, 1)
        XCTAssertEqual(TFMXInstrumentMapper.loopPasses(bytes: 16, step: 1).frames, 16)
        // 16 bytes read 422/428 bytes a frame: one pass would be 16.2 frames.
        let step = 422.0 / 428.0
        let (passes, frames) = TFMXInstrumentMapper.loopPasses(bytes: 16, step: step)
        XCTAssertGreaterThan(passes, 1)
        XCTAssertEqual(Double(frames) * step / Double(16 * passes), 1, accuracy: TFMXInstrumentMapper.loopRateTolerance)

        // A short note that ends a semitone above the pitch it mostly plays
        // holds a 16-byte saw: the stream's loop keeps that rate, rather
        // than one pass rounded to whole frames (a third of a semitone off).
        let rise = Songs.sound(begin: 0x44, length: 8) + Songs.wait(2) + Songs.long(0x09, 0x19) + Songs.stop
        let mdat = Songs.one(Songs.note(0) + Songs.rows(6) + Songs.note(1) + Songs.hold, [rise, Songs.sound() + Songs.stop])
        let trace = try TFMXSongTrace(module: TFMXModule(mdat: mdat, smpl: Songs.samples()), subSong: 0)
        let song = try convert(mdat).song
        let cell = try XCTUnwrap(notes(song, channel: 0).first)
        let main = try XCTUnwrap(cell.amigaPeriod)
        let first = try XCTUnwrap(trace.states[0].firstIndex { $0.dma })
        let held = try XCTUnwrap(trace.states[0][first...].prefix { $0.dma }.last?.period)
        XCTAssertNotEqual(Int(main), held, "the note ends at another pitch than it mostly plays")
        let loop = try XCTUnwrap(try sample(song, cell).loop)
        let bytes = Double(loop.endFrame - loop.startFrame) * Double(main) / Double(held)
        XCTAssertEqual(bytes / 16, (bytes / 16).rounded(), accuracy: bytes / 16 * TFMXInstrumentMapper.loopRateTolerance,
                       "the loop holds whole passes of the block at the held rate")
    }

    func testANoteThatStartsHighAboveItsMainPitchGetsMoreFramesPerByte() throws {
        XCTAssertEqual(TFMXInstrumentMapper.scale(period: 428, fastest: 428), 1)
        XCTAssertEqual(TFMXInstrumentMapper.scale(period: 428, fastest: 214), 2)
        XCTAssertEqual(TFMXInstrumentMapper.scale(period: 680, fastest: 240), 3)

        // The square starts an octave up and slides down to the note it then
        // holds: one byte a frame at that note would fold the octave's
        // overtones back into the stream. Two frames a byte carry it, and the
        // sample plays twice as fast; a later note that only turns the volume
        // down goes on where Paula is, at the same pitch.
        let fall = Songs.sound(note: 0x24) + Songs.wait(2) + Songs.long(0x0B, 1, 0, 0x20) + Songs.long(0x09, 0x18) + Songs.stop
        let quieter = Songs.volume(0x20) + Songs.stop
        let conversion = try convert(Songs.one(Songs.note(0) + Songs.rows(16) + Songs.note(1) + Songs.rows(8) + Songs.hold,
                                               [fall, quieter]))
        let report = conversion.report.joined(separator: "\n")
        XCTAssertTrue(report.contains("1 notes that play well above their main pitch get more frames per byte"), report)
        let cells = notes(conversion.song, channel: 0)
        XCTAssertEqual(cells.count, 2)
        let sample = try sample(conversion.song, cells[0])
        XCTAssertEqual(sample.metadata.sampleRate, TFMXInstrumentMapper.rootSampleRate * 2, accuracy: 1e-9)
        let loop = try XCTUnwrap(sample.loop, "the note ends holding the square")
        XCTAssertEqual(loop.endFrame - loop.startFrame, 128, "64 bytes, two frames each")
        let held = Array(sample.frames[loop.startFrame..<loop.endFrame])
        XCTAssertTrue(stride(from: 0, to: held.count, by: 2).allSatisfy { held[$0] == held[$0 + 1] })
        XCTAssertEqual(cells[1].effect?.code, "9")
        XCTAssertEqual(cells[1].instrument, cells[0].instrument)
        XCTAssertEqual(cells[1].amigaPeriod, cells[0].amigaPeriod, "the carried note plays at the pitch Paula holds")
    }

    func testANoteTooLongToBakeRepeatsAStretchOfItsPitchChanges() throws {
        // A vibrato too slow for its cycle (160 ticks) to be looked for, on
        // a note held for 2048 ticks, longer than a stream may be: the
        // stream loops back over a long stretch the note goes on like, its
        // pitch changes kept, rather than playing at the main pitch.
        let slow = Songs.sound() + Songs.long(0x0C, 0x50, 0, 0x01) + Songs.stop
        let conversion = try convert(Songs.one(Songs.note(0) + Songs.hold, [slow], tempo: 15))
        let report = conversion.report.joined(separator: "\n")
        XCTAssertTrue(report.contains("1 notes too long to bake whole repeat a stretch of their pitch changes"), report)
        XCTAssertFalse(report.contains("keep their main pitch"), report)
        let sample = try sample(conversion.song, try XCTUnwrap(notes(conversion.song, channel: 0).first))
        let loop = try XCTUnwrap(sample.loop)
        XCTAssertLessThanOrEqual(sample.frames.count, TFMXInstrumentMapper.maxFrames)
        XCTAssertGreaterThan(loop.endFrame - loop.startFrame, TFMXInstrumentMapper.maxFrames / 4)
        XCTAssertFalse(isPeriodic(sample.frames, every: 64), "the pitch changes are in the stream")
    }

    func testASoundFallingSilentEndsItsStreamEvenWhileThePitchMovesOn() throws {
        // DMA goes off while the vibrato goes on: the registers keep
        // changing, but nothing is heard. The stream ends with the sound, its
        // pitch changes baked in, rather than being flattened.
        let macro = Songs.sound() + Songs.long(0x0C, 2, 0, 0x20) + Songs.wait(10) + Songs.long(0x13) + Songs.stop
        let conversion = try convert(Songs.one(Songs.note(0) + Songs.hold, [macro]))
        let cell = try XCTUnwrap(notes(conversion.song, channel: 0).first)
        let sample = try sample(conversion.song, cell)
        XCTAssertNil(sample.loop)
        XCTAssertFalse(isPeriodic(sample.frames, every: 64))
        let period = Double(try XCTUnwrap(cell.amigaPeriod))
        let framesPerByte = sample.metadata.sampleRate / TFMXInstrumentMapper.rootSampleRate
        let framesPerTick = TFMXPaula.clock / period / 50 * framesPerByte
        XCTAssertLessThan(Double(sample.frames.count), 14 * framesPerTick, "the silence after the sound is left out")
        XCTAssertFalse(conversion.report.contains { $0.contains("keep their main pitch") }, conversion.report.joined(separator: "\n"))
    }

    func testTheEnvelopeFallsSilentAfterANotesLastSound() throws {
        // Both voices play the macro; the first lets go of its key after two
        // rows and is silent from then on. Its envelope must say so, even
        // when its stream stands for the other voice's longer one.
        let macro = Songs.sound() + Songs.long(0x14) + Songs.long(0x13) + Songs.stop
        let pattern = Songs.note(0, 0) + Songs.note(0, 1) + Songs.rows(3) + Songs.long(0xF5, 0, 0) + Songs.rows(8)
            + Songs.long(0xF5, 0, 1) + Songs.hold
        let song = try convert(Songs.one(pattern, [macro], tempo: 2)).song
        let short = try sample(song, try XCTUnwrap(notes(song, channel: 0).first))
        let long = try sample(song, try XCTUnwrap(notes(song, channel: 1).first))
        let envelope = try XCTUnwrap(short.volumeEnvelope)
        XCTAssertEqual(envelope.points.last?.value, 0)
        let fall = try XCTUnwrap(envelope.points.last?.tick)
        XCTAssertLessThan(fall, try XCTUnwrap(long.volumeEnvelope?.points.last?.tick), "the first note falls silent first")
    }

    func testTheVolumeCurvesMostNotesPlayKeepTheirOwnEnvelopes() throws {
        // One sound, released by key-up: twenty short notes held for a row
        // and nine long ones held for 4 to 12 rows make ten volume curves,
        // two more than a sample has envelope variants for. The short notes'
        // curve stays exact; long notes share one held about as long.
        let macro = Songs.sound() + Songs.long(0x14) + Songs.volume(0x06) + Songs.stop
        let short = Songs.note(0) + Songs.rows(1) + Songs.long(0xF5) + Songs.rows(2)
        var pattern = Array(repeating: short, count: 20).flatMap { $0 }
        for held in 4...12 { pattern += Songs.note(0) + Songs.rows(held) + Songs.long(0xF5) + Songs.rows(2) }
        let conversion = try convert(Songs.one(pattern + Songs.hold, [macro], tempo: 3))
        let song = conversion.song
        let cells = notes(song, channel: 0)
        XCTAssertEqual(cells.count, 29)
        func volume(_ cell: PatternCell, at tick: Int) throws -> Int {
            let points = try XCTUnwrap(try sample(song, cell).volumeEnvelope?.points)
            return Int(try XCTUnwrap(points.last { $0.tick <= tick }).value)
        }
        let row = 4  // ticks: tempo 3
        for cell in cells.prefix(20) {
            XCTAssertEqual(try volume(cell, at: 0), 64)
            XCTAssertEqual(try volume(cell, at: row + 1), 8, "a short note is released after its row")
        }
        for cell in cells.suffix(9) {
            XCTAssertEqual(try volume(cell, at: 3 * row), 64, "a long note is still held")
        }
        XCTAssertTrue(conversion.report.contains { $0.contains("nearest of 8 volume envelopes") },
                      conversion.report.joined(separator: "\n"))
    }

    func testANoteOnTheRunningSampleCarriesItOnUnlessItBendsIt() throws {
        let square = Songs.sound() + Songs.stop
        // No DMA: the second note only changes the volume of the square
        // playing, and goes on from where Paula is (9xx).
        let quieter = Songs.volume(0x20) + Songs.stop
        let carried = try convert(Songs.one(Songs.note(0) + Songs.rows(4) + Songs.note(1) + Songs.rows(8) + Songs.hold,
                                            [square, quieter]))
        let carriedNotes = notes(carried.song, channel: 0)
        XCTAssertEqual(carriedNotes.count, 2)
        XCTAssertEqual(carriedNotes.last?.effect?.code, "9")
        XCTAssertEqual(carriedNotes.last?.instrument, carriedNotes.first?.instrument)

        // A portamento bends the square: that note gets a stream of its own.
        let bend = Songs.long(0x0B, 1, 0, 0x10) + Songs.long(0x09, 0x20) + Songs.stop
        let bent = try convert(Songs.one(Songs.note(0) + Songs.rows(4) + Songs.note(1) + Songs.rows(8) + Songs.hold,
                                         [square, bend]))
        let bentNotes = notes(bent.song, channel: 0)
        XCTAssertEqual(bentNotes.count, 2)
        XCTAssertNil(bentNotes.last?.effect)
        XCTAssertNotEqual(bentNotes.last?.instrument, bentNotes.first?.instrument)
        XCTAssertFalse(isPeriodic(try sample(bent.song, try XCTUnwrap(bentNotes.last)).frames, every: 64))
    }

    func testANoteThatSoundsNothingStopsTheNoteBeforeIt() throws {
        // The second note's macro only turns the volume down to 0: it has no
        // sample of its own, but the square must not ring on through it.
        let square = Songs.sound() + Songs.stop
        let mute = Songs.volume(0) + Songs.stop
        let conversion = try convert(Songs.one(Songs.note(0) + Songs.rows(4) + Songs.note(1) + Songs.rows(8) + Songs.hold,
                                               [square, mute]))
        let song = conversion.song
        XCTAssertEqual(notes(song, channel: 0).count, 1)
        let patterns = Dictionary(uniqueKeysWithValues: song.patterns.map { ($0.id, $0) })
        let cells = song.orders.flatMap { patterns[$0.patternID]?.rows.map { $0.cells[0] } ?? [] }
        let sounding = try XCTUnwrap(cells.firstIndex { $0.note != nil })
        let silenced = try XCTUnwrap(cells.firstIndex { $0.note == nil && $0.volume == 0 })
        XCTAssertEqual(silenced - sounding, 4, "the voice falls silent on the second note's row")
        XCTAssertTrue(conversion.report.contains { $0.contains("1 notes sound nothing") }, conversion.report.joined(separator: "\n"))
    }

    func testSevenVoiceSongsGetAChannelPerVoiceAndMixWithoutTheMasterVolume() throws {
        let (mdat, _) = Songs.sevenVoice()
        let song = try convert(mdat).song
        XCTAssertEqual(song.channelCount, 7)
        for channel in [3, 4, 6] {
            XCTAssertFalse(notes(song, channel: channel).isEmpty, "channel \(channel) plays a mixed voice")
        }
        XCTAssertTrue(notes(song, channel: 5).isEmpty, "the mixer skips voice 6's block: it is shorter than 64 bytes")

        // The master volume at 16 quietens the hardware voices; the mixer
        // takes the mixed voices' own volumes.
        let lines = [Songs.command(3, 0xFF00, 0x00EE), Songs.command(4, 0, 0x10), Songs.track(0)]
        let pattern = Songs.note(0, 0) + Songs.note(0, 4) + Songs.rows(8) + Songs.hold
        let faded = try convert(Songs.song(lines, [pattern], [Songs.sound(length: 64) + Songs.stop])).song
        let hardware = try XCTUnwrap(notes(faded, channel: 0).first?.volume)
        let mixed = try XCTUnwrap(notes(faded, channel: 3).first?.volume)
        XCTAssertEqual(Double(mixed) / Double(hardware), 4, accuracy: 0.3)
    }

    func testHardwareVoicesOfSevenVoiceSongsStartLateInTheTick() throws {
        // In 7V the replayer runs after the tick's mixing: Paula starts the
        // hardware voices' samples late in the tick. Their streams start
        // with that silence; a 4-voice song's start at once.
        let pattern = Songs.note(0, 0) + Songs.rows(8) + Songs.hold
        let macros = [Songs.sound(length: 64) + Songs.stop]
        let seven = Songs.song([Songs.command(3, 0xFF00, 0x00EE), Songs.track(0)], [pattern], macros)
        let trace = try TFMXSongTrace(module: TFMXModule(mdat: seven, smpl: Songs.samples()), subSong: 0)
        let started = try XCTUnwrap(trace.states[0].first { $0.dma })
        XCTAssertGreaterThan(started.wait, 0.1)
        XCTAssertLessThan(started.wait, 1)

        let song = try convert(seven).song
        let cell = try XCTUnwrap(notes(song, channel: 0).first)
        let frames = try sample(song, cell).frames
        let quiet = try XCTUnwrap(frames.firstIndex { $0 != 0 })
        let framesPerTick = TFMXPaula.clock / Double(try XCTUnwrap(cell.amigaPeriod)) * 2.5 / Double(song.tempo)
        XCTAssertEqual(Double(quiet), started.wait * framesPerTick, accuracy: 1.5)

        let four = try convert(Songs.one(pattern, macros)).song
        XCTAssertNotEqual(try sample(four, try XCTUnwrap(notes(four, channel: 0).first)).frames.first, 0)
    }

    func testAStutteringNoteLoopsInStepWithTheSong() throws {
        // The macro restarts the square every few ticks with DMA off in
        // between. Whole frames rarely add up to whole ticks: the loop takes
        // as many cycles as it needs to keep in step with the song.
        let stutter = Songs.sound(note: 0x1B) + Songs.wait(1) + Songs.long(0x13) + Songs.wait()
            + Songs.long(0x05, 0, word: 5) + Songs.stop
        let song = try convert(Songs.one(Songs.note(0, number: 0x1B) + Songs.rows(16) + Songs.hold, [stutter])).song
        let cell = try XCTUnwrap(notes(song, channel: 0).first)
        let loop = try XCTUnwrap(try sample(song, cell).loop)
        let framesPerTick = TFMXPaula.clock / Double(try XCTUnwrap(cell.amigaPeriod)) * 2.5 / Double(song.tempo)
        XCTAssertGreaterThan(abs(framesPerTick - framesPerTick.rounded()), 0.02, "a tick is no whole number of frames")
        let ticks = Double(loop.endFrame - loop.startFrame) / framesPerTick
        XCTAssertEqual(ticks, ticks.rounded(), accuracy: ticks * TFMXInstrumentMapper.maxLoopDrift)
    }

    func testMemoryHistoryKeepsEachVersionOfARewrittenStretch() {
        let base: [UInt8] = Array(0..<16)
        let patch = { (range: Range<Int>, bytes: [UInt8]) in TFMXMemoryHistory.Patch(range: range, bytes: bytes) }
        let history = TFMXMemoryHistory(base: base, writes: [
            [],
            [patch(4..<8, [9, 9, 9, 9])],
            [],
            [patch(4..<6, [4, 5])], // half back to the samples
            [patch(6..<8, [6, 7])], // all of it
        ])
        XCTAssertFalse(history.isStatic)
        XCTAssertTrue(TFMXMemoryHistory(base: base).isStatic)
        XCTAssertEqual((0..<5).map { history.byte(at: 4, tick: $0) }, [4, 9, 9, 4, 4])
        XCTAssertEqual((0..<5).map { history.byte(at: 7, tick: $0) }, [7, 9, 9, 9, 7])
        XCTAssertEqual(history.byte(at: 12, tick: 1), 12, "outside the stretch it reads the samples")
        XCTAssertTrue(history.patches(at: 0).isEmpty)
        XCTAssertEqual(history.patches(at: 1).map(\.bytes), [[9, 9, 9, 9]])
        XCTAssertTrue(history.patches(at: 4).isEmpty, "the samples again: no patch")
        // Equal signatures read equal bytes.
        XCTAssertEqual(history.signature([0..<16], at: 1), history.signature([0..<16], at: 2))
        XCTAssertEqual(history.signature([0..<16], at: 0), history.signature([0..<16], at: 4))
        XCTAssertNotEqual(history.signature([0..<16], at: 1), history.signature([0..<16], at: 3))
        XCTAssertTrue(history.signature([10..<16], at: 1).isEmpty, "reads that miss the stretch need no signature")
    }

    func testRefusesSongsItCannotRead() {
        XCTAssertFalse(TFMXImporter.isTFMXModule(Data(repeating: 0, count: 0x800)))
        XCTAssertThrowsError(try TFMXImporter.convert(mdat: Data(repeating: 0, count: 0x800), smpl: Songs.samples()))
        let (mdat, _) = Songs.songEnd()
        XCTAssertThrowsError(try TFMXImporter.convert(mdat: mdat, smpl: Songs.samples(), subSong: 5)) { error in
            XCTAssertEqual(error as? TFMXImportError, .noSubSong(5))
        }
    }

    func testReferenceRendererRejectsUnrepresentableTimesBeforeReadingTheModule() {
        for seconds in [Double.nan, .infinity, -.infinity, -1, 0, Double.greatestFiniteMagnitude] {
            XCTAssertThrowsError(try TFMXReferenceRenderer.render(mdat: Data(), smpl: Data(), maximumSeconds: seconds)) { error in
                XCTAssertEqual(error as? TFMXRenderError, .invalidDuration)
            }
        }
        for rate in [Double.nan, .infinity, -.infinity, -1, 0] {
            XCTAssertThrowsError(try TFMXReferenceRenderer.render(mdat: Data(), smpl: Data(), sampleRate: rate)) { error in
                XCTAssertEqual(error as? TFMXRenderError, .invalidSampleRate)
            }
        }
    }

    func testReferenceRendererClampsTickFramesBeforeIntegerConversion() throws {
        let mdat = Songs.one(Songs.note(0) + Songs.rows(8) + Songs.hold, [Songs.sound() + Songs.stop])
        let rendering = try TFMXReferenceRenderer.render(
            mdat: mdat, smpl: Songs.samples(), sampleRate: 1e300, maximumSeconds: 1e-300)
        XCTAssertEqual(rendering.channels.map(\.count), [1, 1, 1, 1])
    }

    /// The frames repeat exactly every `count`.
    private func isPeriodic(_ frames: [Float], every count: Int) -> Bool {
        let sounding = Array(frames.prefix((frames.lastIndex { $0 != 0 } ?? -1) + 1))
        guard sounding.count > 2 * count else { return false }
        return (count..<sounding.count).allSatisfy { sounding[$0] == sounding[$0 - count] }
    }
}
