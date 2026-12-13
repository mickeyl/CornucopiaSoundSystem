import XCTest
@testable import PaulincheCore

final class SIDVolumeDigiImportTests: XCTestCase {
    private let profile = SIDTargetProfile.c64PAL

    func source(multispeed: Bool = false) -> [SIDTimedWrite] {
        let tone = SIDFactoryLibrary.entries.first { $0.instrument.name == "Saw Lead" }!.instrument
        let capture = SIDReperformance.capture(notes: [.init(frame: 0, voice: 0, instrument: 0, midiNote: 60)],
            instruments: [tone], settings: .init(hardRestart: .off), frames: 30)!
        var writes: [SIDTimedWrite] = []
        for (frame, call) in capture.calls.enumerated() {
            var cycle = frame * profile.cyclesPerPlayerCall + 1_000
            for write in call {
                cycle += Int(write.delayCyclesBefore) + 10
                writes.append(.init(cycle: cycle, register: write.register, value: write.value))
                if multispeed {
                    writes.append(.init(cycle: cycle + profile.cyclesPerPlayerCall / 2, register: write.register, value: write.value))
                }
            }
        }
        // The frame player's ordinary volume write is withheld while a
        // digi owns D418, as it is in our sample runtime.
        writes.removeAll { write in
            write.register == 24 && [40_000, 140_000].contains { write.cycle >= $0 && write.cycle < $0 + 120 * 147 }
        }
        for start in [40_000, 140_000] {
            for index in 0..<120 {
                writes.append(.init(cycle: start + index * 147, register: 24, value: UInt8((index * 5) & 15)))
            }
            writes.append(.init(cycle: start + 120 * 147, register: 24, value: 31))
        }
        return writes.sorted { $0.cycle < $1.cycle }
    }

    func testNTSCVolumeBurstKeepsDurationAndTriggerSpacingInPALTime() throws {
        let ntsc = SIDTargetProfile.ntscRecording
        let stream = source().map { write in
            var moved = write
            let frame = write.cycle / profile.cyclesPerPlayerCall
            moved.cycle += frame * (ntsc.cyclesPerPlayerCall - profile.cyclesPerPlayerCall)
            return moved
        }
        let recording = try SIDVolumeDigiImport.record(writes: stream, profile: ntsc)
        let digi = try XCTUnwrap(recording.digi)
        XCTAssertEqual(digi.triggers.count, 2)
        let spacing = try XCTUnwrap(digi.triggers.last).cycle - XCTUnwrap(digi.triggers.first).cycle
        let expected = 100_000 + 5 * (ntsc.cyclesPerPlayerCall - profile.cyclesPerPlayerCall)
        XCTAssertEqual(spacing, expected * profile.clockHz / ntsc.clockHz, accuracy: 1)
        let sound = try XCTUnwrap(digi.sounds.first)
        XCTAssertEqual(sound.durationCycles, 120 * 147 * profile.clockHz / ntsc.clockHz, accuracy: 2)
    }

    func testDigiStartsOnItsPALFrameAndCollisionsAreReported() throws {
        let recording = try SIDVolumeDigiImport.record(writes: source())
        var result = SIDSoundImport(capture: recording.melodic)
        var digi = try XCTUnwrap(recording.digi)
        digi.triggers.insert(digi.triggers[0], at: 0)
        result.digi = digi
        let sketch = try SIDSongSketch(imported: result, title: "Digi")
        XCTAssertEqual(sketch.omittedDigiTriggers, 1)
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: sketch.song).program)
        var kernel = SIDPlayerKernel(program: program)
        var buffer = SIDPlayerCallBuffer()
        var starts: [Int] = []
        for frame in sketch.firstFrame..<result.frameCount {
            kernel.advancePlayerCall(into: &buffer)
            if case .start = buffer.transport.sampleCommand { starts.append(frame) }
        }
        XCTAssertEqual(starts, digi.triggers.dropFirst().map { $0.cycle / SIDTargetProfile.c64PAL.cyclesPerPlayerCall })
    }

    func testDigiIsSeparatedDeduplicatedAndOriginalTimingIsPreserved() throws {
        let writes = source()
        let recording = try SIDVolumeDigiImport.record(writes: writes)
        let digi = try XCTUnwrap(recording.digi)
        XCTAssertEqual(digi.sounds.count, 1)
        XCTAssertEqual(digi.triggers.count, 2)
        XCTAssertEqual(digi.sounds[0].occurrences, 2)
        XCTAssertEqual(digi.triggers[1].cycle - digi.triggers[0].cycle, 100_000)
        XCTAssertEqual(recording.original.calls.flatMap { $0 }.count, writes.count)
        XCTAssertEqual(recording.melodic.calls.count, recording.original.calls.count)
        XCTAssertTrue(recording.melodic.frames.allSatisfy { $0.masterVolume == 0 || $0.masterVolume == 15 })
        let sample = digi.sounds[0].instrument
        XCTAssertEqual(sample.metadata.sampleRate, SIDSampleVoice.storageRate(clockHz: profile.clockHz))
        XCTAssertEqual(sample.frames[0], -1, accuracy: 0.0001)
        XCTAssertEqual(sample.frames[1], Float((99.0 * 5 / 123) / 7.5 - 1), accuracy: 0.0001)
        XCTAssertTrue(sample.frames.allSatisfy { $0.isFinite && abs($0) <= 1 })
        let normal = writes.filter { $0.register != 24 }
        let reconstructed = recording.original.calls.enumerated().flatMap { call, events -> [SIDTimedWrite] in
            var cycle = call * profile.cyclesPerPlayerCall
            return events.map { event in
                cycle += Int(event.delayCyclesBefore)
                return .init(cycle: cycle, register: event.register, value: event.value)
            }
        }
        let originalStart = writes[0].cycle
        let recordedStart = reconstructed[0].cycle
        XCTAssertEqual(reconstructed.map { $0.cycle - recordedStart }, writes.map { $0.cycle - originalStart })
        XCTAssertFalse(normal.isEmpty)
    }

    func testOneBitDigiDoesNotPolluteTheMelodicMasterVolume() throws {
        let writes = source().map { write -> SIDTimedWrite in
            var result = write
            if write.register == 24, write.value < 16 { result.value = write.value & 1 == 0 ? 0 : 8 }
            return result
        }
        let recording = try SIDVolumeDigiImport.record(writes: writes)
        XCTAssertEqual(recording.digi?.sounds.count, 1)
        XCTAssertEqual(recording.digi?.triggers.count, 2)
        XCTAssertEqual(recording.melodic.prevailingMasterVolume, 15)
    }

    func testRepeatedBurstGestureKeepsGapsAndFullAttackAsOneSample() throws {
        var writes = source().filter { $0.register != 24 }
        writes.append(.init(cycle: 500, register: 24, value: 15))
        for start in [40_000, 120_000, 200_000, 280_000] {
            for index in 0..<120 {
                writes.append(.init(cycle: start + index * 147, register: 24, value: UInt8((index * 5) & 15)))
            }
            writes.append(.init(cycle: start + 120 * 147, register: 24, value: 15))
        }
        let recording = try SIDVolumeDigiImport.record(writes: writes.sorted { $0.cycle < $1.cycle })
        let digi = try XCTUnwrap(recording.digi)
        XCTAssertEqual(digi.sounds.count, 1)
        XCTAssertEqual(digi.triggers.count, 1)
        let sample = digi.sounds[0].instrument
        XCTAssertTrue(sample.preservesSIDVolume)
        XCTAssertGreaterThan(sample.frames.count, 2000)
        XCTAssertEqual(sample.frames[400], 1, accuracy: 0.001) // Rest between bursts, not stretched audio.
        let decoded = try JSONDecoder().decode(SampleInstrument.self, from: JSONEncoder().encode(sample))
        XCTAssertEqual(decoded, sample)
    }

    func testVolumeEncodingPreservesAllLevelsAndDoesNotFadeShortAttacks() {
        let frames = (0..<16).map { Float($0) / 7.5 - 1 }
        let sample = SampleInstrument(name: "Volume", metadata: .init(frameCount: 16,
            sampleRate: SIDSampleVoice.storageRate(clockHz: profile.clockHz), channelCount: 1),
            frames: frames, preservesSIDVolume: true)
        let packed = SIDSamplePacker.pack(sample, clockHz: profile.clockHz, masterVolume: 15)
        XCTAssertEqual(packed.data, [0x01, 0x23, 0x45, 0x67, 0x89, 0xab, 0xcd, 0xef])
        var quiet = sample
        quiet.outputLevel = 0
        XCTAssertTrue(SIDSamplePacker.pack(quiet, clockHz: profile.clockHz, masterVolume: 15).data.allSatisfy { $0 == 0xff })
    }

    func testDifferentAttackDoesNotDisappearInDeduplication() throws {
        let writes = source().map { write -> SIDTimedWrite in
            var changed = write
            if write.register == 24, (140_000..<144_410).contains(write.cycle) { changed.value = 15 }
            return changed
        }
        let digi = try XCTUnwrap(SIDVolumeDigiImport.record(writes: writes).digi)
        XCTAssertEqual(digi.sounds.count, 2)
        XCTAssertEqual(digi.triggers.count, 2)
    }

    func testDigiDoesNotMakeMultispeedMelodicWritesAcceptable() {
        XCTAssertThrowsError(try SIDVolumeDigiImport.record(writes: source(multispeed: true)))
    }

    func testOrdinaryVolumeChangesRemainOrdinaryAndSecondChipIsRefused() throws {
        let writes = source().filter { $0.register != 24 }
        let normal = try SIDVolumeDigiImport.record(writes: writes)
        XCTAssertNil(normal.digi)
        XCTAssertEqual(normal.original, try SIDWriteFramer.capture(writes: writes))
        XCTAssertThrowsError(try SIDVolumeDigiImport.record(writes: writes + [.init(cycle: 700_000, register: 0x24, value: 1)]))
    }

    func testPackedPlaybackOwnsVolumeAndShowcaseUsesFourthChannel() throws {
        let recording = try SIDVolumeDigiImport.record(writes: source())
        let digi = try XCTUnwrap(recording.digi)
        var result = SIDSoundImport(capture: recording.melodic)
        result.digi = digi
        let played = try XCTUnwrap(result.playback())
        XCTAssertEqual(played.calls.count, recording.melodic.calls.count)
        let packed = SIDSamplePacker.pack(digi.sounds[0].instrument, clockHz: profile.clockHz, masterVolume: result.settings.masterVolume)
        let start = digi.triggers[0].cycle
        var events: [(Int, UInt8)] = []
        for (call, writes) in played.calls.enumerated() {
            var cycle = call * profile.cyclesPerPlayerCall
            for write in writes {
                cycle += Int(write.delayCyclesBefore)
                if write.register == 24, cycle >= start, cycle < start + (packed.data.count * 2 + 1) * SIDSampleVoice.rootPeriodCycles {
                    events.append((cycle, write.value & 15))
                }
            }
        }
        XCTAssertEqual(events.count, packed.data.count * 2)
        for (index, event) in events.enumerated() {
            XCTAssertEqual(event.0, start + (index + 1) * SIDSampleVoice.rootPeriodCycles)
            XCTAssertEqual(event.1, index & 1 == 0 ? packed.data[index / 2] >> 4 : packed.data[index / 2] & 15)
        }
        let song = result.song(title: "Synthetic")
        XCTAssertNotNil(SIDProgramCompiler.compile(song: song).program)
        XCTAssertEqual(song.instruments.count, result.sounds.count + 1)
        XCTAssertNotNil(song.patterns.last?.rows[0].cells[3].note)
        XCTAssertEqual(song.patterns.last?.rows[0].cells[3].instrument, result.sounds.count)
    }
}
