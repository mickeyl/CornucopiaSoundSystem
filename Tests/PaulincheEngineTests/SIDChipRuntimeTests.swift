import XCTest
import PaulincheCore
@testable import PaulincheEngine

/// A chip that plays nothing and remembers when it was written to. Its
/// samples carry the number of writes so far, so a render reflects the write
/// schedule.
private struct RecordingChip: SIDChipEmulation {
    struct Write: Equatable {
        var cycle: Int
        var register: UInt8
        var value: UInt8
    }

    let cyclesPerSample: Double
    var writes: [Write] = []
    var cycle = 0
    var resets = 0
    private var phase = 0.0

    init(sampleRate: Double, clockHz: Int = SIDTargetProfile.c64PAL.clockHz) {
        cyclesPerSample = Double(clockHz) / sampleRate
    }

    mutating func reset() {
        resets += 1
    }

    mutating func write(register: UInt8, value: UInt8) {
        writes.append(Write(cycle: cycle, register: register, value: value))
    }

    mutating func clock(cycles: Int, into buffer: UnsafeMutableBufferPointer<Int16>) -> Int {
        precondition(cycles > 0)
        cycle += cycles
        phase += Double(cycles)
        var produced = 0
        while phase >= cyclesPerSample {
            phase -= cyclesPerSample
            precondition(produced < buffer.count, "the runtime's sample buffer is too small")
            buffer[produced] = Int16(truncatingIfNeeded: writes.count)
            produced += 1
        }
        return produced
    }
}

final class SIDChipRuntimeTests: XCTestCase {
    private func program(_ id: String) throws -> SIDCompiledProgram {
        let fixture = try XCTUnwrap(SIDPlayerParityFixtures.all().first { $0.id == id })
        return try XCTUnwrap(SIDProgramCompiler.compile(song: fixture.song).program)
    }

    private func run(
        _ program: SIDCompiledProgram,
        calls: Int,
        sampleRate: Double = 48_000,
        mutedVoices: UInt8 = 0
    ) -> RecordingChip {
        var runtime = SIDChipRuntime(program: program, chip: RecordingChip(sampleRate: sampleRate), sampleRate: sampleRate)
        runtime.mutedVoices = mutedVoices
        let count = SIDOfflineRenderer.sampleCount(calls: calls, profile: program.profile, sampleRate: sampleRate)
        for _ in 0..<count { _ = runtime.nextSample() }
        return runtime.chip
    }

    func testWritesReachTheChipOnTheCyclesOfTheReferenceTrace() throws {
        let program = try program("sid-parity-hard-restart")
        let calls = 20
        let reference = SIDPlaybackReferencePlayer.trace(program: program, calls: calls)
        var expected: [RecordingChip.Write] = []
        for (index, call) in reference.calls.enumerated() {
            var cycle = index * program.profile.cyclesPerPlayerCall
            for write in call.writes {
                cycle += Int(write.delayCyclesBefore)
                expected.append(RecordingChip.Write(cycle: cycle, register: write.register, value: write.value))
            }
        }

        let chip = run(program, calls: calls)

        XCTAssertEqual(chip.resets, 1)
        XCTAssertEqual(Array(chip.writes.prefix(expected.count)), expected)
        XCTAssertTrue(expected.contains { $0.cycle % program.profile.cyclesPerPlayerCall == 300 })
    }

    func testRenderLengthFollowsTheChipClockAtEverySampleRate() throws {
        let program = try program("sid-parity-modulation")
        for sampleRate in [8_000.0, 44_100.0, 48_000.0, 192_000.0] {
            let samples = SIDOfflineRenderer.render(
                program: program,
                chip: RecordingChip(sampleRate: sampleRate),
                sampleRate: sampleRate,
                calls: 50
            )
            // 50 calls are 982,800 cycles of the 985,248 Hz clock.
            XCTAssertEqual(samples.count, Int((982_800 * sampleRate / 985_248).rounded()), "\(sampleRate)")
        }
    }

    func testRepeatedRendersAreIdentical() throws {
        let program = try program("sid-parity-modulation")
        let render = {
            SIDOfflineRenderer.render(program: program, chip: RecordingChip(sampleRate: 44_100), sampleRate: 44_100, calls: 40)
        }

        let first = render()
        XCTAssertEqual(first, render())
        XCTAssertGreaterThan(first.last ?? 0, first.first ?? 0)
    }

    func testMutingRemovesTheWaveformOfThatVoiceOnly() throws {
        let program = try program("sid-parity-hard-restart")
        let open = run(program, calls: 16)
        let muted = run(program, calls: 16, mutedVoices: 0b010)

        XCTAssertEqual(open.writes.count, muted.writes.count)
        for (plain, monitored) in zip(open.writes, muted.writes) {
            XCTAssertEqual(plain.cycle, monitored.cycle)
            XCTAssertEqual(plain.register, monitored.register)
            let isSecondVoiceControl = plain.register == SIDRegister.voiceStride + SIDRegister.control
            XCTAssertEqual(monitored.value, isSecondVoiceControl ? plain.value & 0x0f : plain.value)
        }
        XCTAssertTrue(open.writes.contains { $0.register == SIDRegister.voiceStride + SIDRegister.control && $0.value & 0xf0 != 0 })
    }
}
