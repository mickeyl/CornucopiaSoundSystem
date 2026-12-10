import XCTest
@testable import PaulincheCore

final class SIDSampleVoiceTests: XCTestCase {
    private let clockHz = SIDTargetProfile.c64PAL.clockHz

    private func sample(
        frames: [Float],
        sampleRate: Double = 8_010,
        loop: SampleLoop? = nil,
        outputLevel: Double = 1
    ) -> SampleInstrument {
        SampleInstrument(
            name: "Test",
            metadata: SampleMetadata(frameCount: frames.count, sampleRate: sampleRate, channelCount: 1),
            frames: frames,
            outputLevel: outputLevel,
            loop: loop
        )
    }

    private func values(of packed: SIDSamplePacker.Packed) -> [UInt8] {
        packed.data.flatMap { [$0 >> 4, $0 & 0x0f] }
    }

    private func sine(count: Int, period: Double, level: Double = 1) -> [Float] {
        (0..<count).map { Float(level * sin(Double($0) * 2 * .pi / period)) }
    }

    func testPeriodsFollowTheNoteFromTheRootDownAndTwoSemitonesUp() {
        XCTAssertEqual(SIDSampleVoice.period(midiNote: 60, rootMIDINote: 60), 123)
        XCTAssertEqual(SIDSampleVoice.period(midiNote: 48, rootMIDINote: 60), 246)
        XCTAssertEqual(SIDSampleVoice.period(midiNote: 62, rootMIDINote: 60), 110)
        XCTAssertEqual(SIDSampleVoice.period(midiNote: 24, rootMIDINote: 60), 984)
        XCTAssertEqual(SIDSampleVoice.periods.count, 39)
        XCTAssertEqual(SIDSampleVoice.periods, SIDSampleVoice.periods.sorted(by: >))
    }

    func testANoteOutsideTheRangePlaysAtItsEnd() {
        XCTAssertEqual(SIDSampleVoice.period(midiNote: 80, rootMIDINote: 60), 110)
        XCTAssertEqual(SIDSampleVoice.period(midiNote: 0, rootMIDINote: 60), 984)
        XCTAssertEqual(SIDSampleVoice.noteRange(rootMIDINote: 60), 24...62)
    }

    func testTheFastestNoteLeavesRoomForABadlineInItsHandler() {
        let badline = 43
        let fastest = try! XCTUnwrap(SIDSampleVoice.periods.last)
        XCTAssertGreaterThan(fastest, 55 + badline)
    }

    func testASampleIsStoredAtTheRateOfItsRootNote() {
        let storageRate = SIDSampleVoice.storageRate(clockHz: clockHz)
        XCTAssertEqual(storageRate, 8_010, accuracy: 1)

        let atStorageRate = SIDSamplePacker.pack(sample(frames: sine(count: 800, period: 40)), clockHz: clockHz, masterVolume: 15)
        let atDoubleRate = SIDSamplePacker.pack(
            sample(frames: sine(count: 1_600, period: 80), sampleRate: 16_020), clockHz: clockHz, masterVolume: 15
        )

        XCTAssertEqual(atStorageRate.data.count, 400)
        XCTAssertEqual(atDoubleRate.data.count, 400)
        // The same tone at twice the rate packs to the same values, give or
        // take the rounding of the filter.
        let difference = zip(values(of: atStorageRate), values(of: atDoubleRate)).map { abs(Int($0) - Int($1)) }
        XCTAssertLessThanOrEqual(difference.max() ?? 0, 1)
    }

    func testValuesHangFromTheMasterVolumeAndReturnToIt() {
        let loud = values(of: SIDSamplePacker.pack(sample(frames: sine(count: 2_000, period: 50)), clockHz: clockHz, masterVolume: 15))
        XCTAssertEqual(loud.prefix(1_000).max(), 15)
        XCTAssertEqual(loud.prefix(1_000).min(), 0)
        XCTAssertEqual(loud.last, 15, "a sample that plays once ends where the register rests")

        // A quiet sample moves the register only as far as it needs.
        let quiet = values(of: SIDSamplePacker.pack(
            sample(frames: sine(count: 2_000, period: 50, level: 0.25)), clockHz: clockHz, masterVolume: 15
        ))
        XCTAssertEqual(quiet.max(), 15)
        XCTAssertGreaterThanOrEqual(quiet.min() ?? 0, 11)

        let lowered = values(of: SIDSamplePacker.pack(sample(frames: sine(count: 2_000, period: 50)), clockHz: clockHz, masterVolume: 9))
        XCTAssertEqual(lowered.max(), 9)
    }

    func testOutputLevelScalesTheSwing() {
        let half = values(of: SIDSamplePacker.pack(
            sample(frames: sine(count: 2_000, period: 50), outputLevel: 0.5), clockHz: clockHz, masterVolume: 15
        ))
        XCTAssertEqual(half.prefix(1_000).max(), 15)
        XCTAssertEqual(half.prefix(1_000).min(), 8)
    }

    func testALoopStartsAndEndsOnAByte() {
        let packed = SIDSamplePacker.pack(
            sample(frames: sine(count: 301, period: 30), loop: SampleLoop(startFrame: 91, endFrame: 241)),
            clockHz: clockHz,
            masterVolume: 15
        )

        // The frames behind the loop's end are never played, and the loop
        // keeps its 150 values although it starts one earlier.
        XCTAssertEqual(packed.loopStartByte, 45)
        XCTAssertEqual(packed.data.count, 120)
        // No tail: a loop does not return to rest.
        XCTAssertLessThan(values(of: packed).suffix(30).min() ?? 15, 4)
    }

    func testAnEmptySampleRestsForOneByte() {
        let packed = SIDSamplePacker.pack(sample(frames: []), clockHz: clockHz, masterVolume: 12)
        XCTAssertEqual(packed, SIDSamplePacker.Packed(data: [0xcc], loopStartByte: nil))
    }

    func testTuningMovesTheStoredPitch() {
        var tuned = sample(frames: sine(count: 800, period: 40))
        tuned.fineTuneCents = 1_200
        let packed = SIDSamplePacker.pack(tuned, clockHz: clockHz, masterVolume: 15)
        XCTAssertEqual(packed.data.count, 200, "an octave up reads the frames twice as fast")
    }
}
