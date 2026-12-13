import XCTest
@testable import PaulincheCore

final class SIDWriteFramerTests: XCTestCase {
    private let period = SIDTargetProfile.c64PAL.cyclesPerPlayerCall

    /// A player that writes three registers in a short stretch of each call.
    private func writes(calls: Int, period: Int, start: Int = 12_345, callsPerPeriod: Int = 1) -> [SIDTimedWrite] {
        (0..<calls * callsPerPeriod).flatMap { call -> [SIDTimedWrite] in
            let cycle = start + call * period / callsPerPeriod
            return [
                SIDTimedWrite(cycle: cycle, register: 0, value: UInt8(call & 0xff)),
                SIDTimedWrite(cycle: cycle + 40, register: 1, value: 0x10),
                SIDTimedWrite(cycle: cycle + 340, register: 4, value: call % 4 == 0 ? 0x41 : 0x40),
            ]
        }
    }

    func testTimerConversionKeepsOriginalCyclesAndDoesNotSplitRegisterPairs() throws {
        let source = writes(calls: 400, period: 16_421)
        let result = try SIDVolumeDigiImport.record(writes: source)
        XCTAssertEqual(result.original.calls.count, result.melodic.calls.count)
        XCTAssertTrue(result.melodic.calls.allSatisfy { $0.count.isMultiple(of: 3) })
        var cycles: [Int] = []
        for (frame, call) in result.original.calls.enumerated() {
            var cycle = frame * period
            for write in call {
                cycle += Int(write.delayCyclesBefore)
                cycles.append(cycle)
            }
        }
        XCTAssertEqual(cycles.map { $0 - cycles[0] }, source.map { $0.cycle - source[0].cycle })
        XCTAssertThrowsError(try SIDVolumeDigiImport.record(writes: writes(calls: 200, period: period, callsPerPeriod: 2)))
        XCTAssertThrowsError(try SIDVolumeDigiImport.record(writes: writes(calls: 200, period: 13_500)))
    }

    func testNTSCClockConvertsTimeAndPitchAndKeepsTheOriginalRecording() throws {
        let source = SIDTargetProfile.ntscRecording
        let stream = writes(calls: 600, period: source.cyclesPerPlayerCall)
        let result = try SIDVolumeDigiImport.record(writes: stream, profile: source)
        XCTAssertEqual(result.original.calls.count, 600)
        XCTAssertEqual(result.original.calls.flatMap { $0.map(\.value) }, stream.map(\.value))
        let seconds = Double(result.melodic.calls.count) / SIDTargetProfile.c64PAL.playerCallsPerSecond
        XCTAssertEqual(seconds, 600 / source.playerCallsPerSecond, accuracy: 0.02)
        let original = try XCTUnwrap(result.original.frames.last).voice(0).frequency
        let projected = try XCTUnwrap(result.melodic.frames.last).voice(0).frequency
        XCTAssertEqual(Int(projected) * SIDTargetProfile.c64PAL.clockHz,
                       Int(original) * source.clockHz, accuracy: SIDTargetProfile.c64PAL.clockHz / 2)
    }

    func testSparseTimerUpdatesMaySkipTicksButCannotRunAtDoubleSpeed() throws {
        let source = SIDTargetProfile.ntscRecording
        let stream = writes(calls: 80, period: 12 * 17_046)
        let result = try SIDVolumeDigiImport.record(writes: stream, profile: source)
        XCTAssertEqual(result.melodic.gateOpenings.filter { $0 != 0 }.count, 20)
        XCTAssertThrowsError(try SIDVolumeDigiImport.record(
            writes: writes(calls: 80, period: source.cyclesPerPlayerCall, callsPerPeriod: 2), profile: source))
    }

    func testEveryCallOfATuneBecomesOneFrame() throws {
        let capture = try SIDWriteFramer.capture(writes: writes(calls: 20, period: period))

        let played = capture.calls.filter { !$0.isEmpty }
        XCTAssertEqual(played.count, 20)
        XCTAssertTrue(played.allSatisfy { $0.map(\.register) == [0, 1, 4] })
        XCTAssertEqual(played[3].map(\.value), [3, 0x10, 0x40])
        XCTAssertEqual(played[3].dropFirst().map(\.delayCyclesBefore), [40, 300])
    }

    func testACallThatRunsEarlyOrLateStaysInItsFrame() throws {
        var jittered = writes(calls: 20, period: period)
        for index in jittered.indices where (index / 3) % 2 == 1 { jittered[index].cycle += 900 }

        let capture = try SIDWriteFramer.capture(writes: jittered)

        XCTAssertEqual(capture.calls.filter { !$0.isEmpty }.count, 20)
        XCTAssertTrue(capture.calls.allSatisfy { $0.count <= 3 })
    }

    func testTheFramesHoldTheRegistersAndTheGateOpenings() throws {
        let capture = try SIDWriteFramer.capture(writes: writes(calls: 9, period: period))
        let first = try XCTUnwrap(capture.calls.firstIndex { !$0.isEmpty })

        XCTAssertEqual(capture.frames[first].voice(0).control, 0x41)
        XCTAssertEqual(capture.frames[first + 1].voice(0).control, 0x40)
        XCTAssertEqual(capture.frames[first + 2].voice(0).frequency, 0x1002)
        XCTAssertEqual((0..<9).map { capture.opensGate(voice: 0, frame: first + $0) }, [
            true, false, false, false, true, false, false, false, true,
        ])
    }

    func testAGateClosedAndOpenedInOneCallCountsAsAnOpening() {
        let capture = SIDRegisterCapture(calls: [
            [SIDRegisterWrite(register: 4, value: 0x41)],
            [SIDRegisterWrite(register: 4, value: 0x41)],
            [SIDRegisterWrite(register: 4, value: 0x08), SIDRegisterWrite(register: 4, value: 0x41)],
        ])

        XCTAssertEqual(capture.gateOpenings, [1, 0, 1])
        XCTAssertEqual(SIDTraceSegmenter.performances(in: capture).map(\.startFrame), [0, 2])
    }

    func testATuneCalledTwiceAFrameIsRefused() {
        XCTAssertThrowsError(try SIDWriteFramer.capture(writes: writes(calls: 20, period: period, callsPerPeriod: 2))) {
            guard case SIDWriteFramer.Refusal.notOneCallPerFrame = $0 else { return XCTFail("\($0)") }
        }
    }

    func testATuneWithACallRateOfItsOwnIsRefused() {
        XCTAssertThrowsError(try SIDWriteFramer.capture(writes: writes(calls: 200, period: 16_421))) {
            guard case SIDWriteFramer.Refusal.notOneCallPerFrame = $0 else { return XCTFail("\($0)") }
        }
    }

    func testWritesToASecondChipAreRefused() {
        let second = writes(calls: 4, period: period) + [SIDTimedWrite(cycle: 99_000, register: 0x24, value: 1)]

        XCTAssertThrowsError(try SIDWriteFramer.capture(writes: second)) {
            XCTAssertEqual($0 as? SIDWriteFramer.Refusal, .secondChip)
        }
        XCTAssertThrowsError(try SIDWriteFramer.capture(writes: [])) {
            XCTAssertEqual($0 as? SIDWriteFramer.Refusal, .noWrites)
        }
    }
}
