import XCTest
import PaulincheCore
@testable import PaulincheEngine

/// A chip that only remembers the cycle and the value of every write.
private struct WriteLog: SIDChipEmulation {
    struct Write: Equatable {
        var cycle: Int
        var register: UInt8
        var value: UInt8
    }

    static let sampleRate = 48_000.0
    private static let cyclesPerSample = Double(SIDTargetProfile.c64PAL.clockHz) / sampleRate

    var writes: [Write] = []
    var cycle = 0
    private var phase = 0.0

    mutating func reset() {}

    mutating func write(register: UInt8, value: UInt8) {
        writes.append(Write(cycle: cycle, register: register, value: value))
    }

    /// Silence at the host rate: the runtime only moves on for samples.
    mutating func clock(cycles: Int, into buffer: UnsafeMutableBufferPointer<Int16>) -> Int {
        precondition(cycles > 0)
        cycle += cycles
        phase += Double(cycles)
        var produced = 0
        while phase >= Self.cyclesPerSample {
            phase -= Self.cyclesPerSample
            buffer[produced] = 0
            produced += 1
        }
        return produced
    }
}

/// The sample voice on the host: the values the chip runtime puts into the
/// volume register, and when.
final class SIDSampleStreamTests: XCTestCase {
    private let volume = SIDRegister.filterModeVolume
    /// The register at rest: the idle filter's low pass and full volume.
    private let rest: UInt8 = 0x1f
    private let idleMode: UInt8 = 0x10
    private let frame = SIDTargetProfile.c64PAL.cyclesPerPlayerCall
    private let root = Note(.c, octave: 4)

    private func instrument(frames: [Float], loop: SampleLoop? = nil) -> Instrument {
        .sample(SampleInstrument(
            name: "Test",
            metadata: SampleMetadata(frameCount: frames.count, sampleRate: 8_010, channelCount: 1),
            frames: frames,
            loop: loop
        ))
    }

    private func song(_ sample: Instrument, cells: [(row: Int, cell: PatternCell)], speed: Int = 2) -> PaulincheSong {
        let filtered = SIDInstrument(
            name: "Filtered",
            filterRouted: true,
            filterProgram: SIDFilterProgram(start: SIDFilterSetting(cutoff: 900, resonance: 8, mode: [.highPass]))
        )
        var song = PaulincheSong(
            title: "Stream",
            speed: speed,
            orders: [OrderEntry(patternID: 0)],
            patterns: [Pattern(id: 0, name: "Stream", rowCount: 16, channelCount: SIDVoiceLayout.channelCount)],
            instruments: [.sid(filtered), sample],
            soundTarget: .commodoreSID
        )
        for (row, cell) in cells {
            song.patterns[0].rows[row].cells[SIDVoiceLayout.sampleVoiceChannel] = cell
        }
        return song
    }

    /// Volume-register writes of the first `calls` player calls.
    private func volumeWrites(_ song: PaulincheSong, calls: Int, muted: Bool = false) throws -> (program: SIDCompiledProgram, writes: [WriteLog.Write]) {
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)
        var runtime = SIDChipRuntime(program: program, chip: WriteLog(), sampleRate: WriteLog.sampleRate)
        runtime.isSampleVoiceMuted = muted
        while runtime.chip.cycle < calls * frame { _ = runtime.nextSample() }
        return (program, runtime.chip.writes.filter { $0.register == volume && $0.cycle < calls * frame })
    }

    func testASampleThatPlaysOnceTakesTheRegisterAndHandsItBack() throws {
        let frames = (0..<200).map { Float(sin(Double($0) * 0.3)) }
        let (program, writes) = try volumeWrites(song(instrument(frames: frames), cells: [(1, PatternCell(note: root, instrument: 1))]), calls: 6)
        let sample = program.samples[0]
        let start = 2 * frame

        // Rows 0 is silent: the player writes the register itself.
        XCTAssertEqual(writes.prefix(2).map(\.value), [rest, rest])
        let stream = writes.dropFirst(2).prefix(sample.valueCount)
        XCTAssertEqual(stream.map(\.value), (0..<sample.valueCount).map { idleMode | sample.value(at: $0) })
        XCTAssertEqual(stream.map(\.cycle), (1...sample.valueCount).map { start + $0 * 123 })
        // One period after the last value the register rests again; the
        // sample lasted into the fourth call, whose own write is the next.
        let handedBack = writes[2 + sample.valueCount]
        XCTAssertEqual(handedBack, WriteLog.Write(cycle: start + (sample.valueCount + 1) * 123, register: volume, value: rest))
        XCTAssertEqual(writes.dropFirst(3 + sample.valueCount).map(\.value), [rest, rest])
        XCTAssertEqual(writes.count, 2 + sample.valueCount + 1 + 2)
    }

    func testTheNoteSetsThePeriod() throws {
        let frames = (0..<64).map { Float(sin(Double($0) * 0.3)) }
        let cell = PatternCell(note: Note(midiNote: root.midiNote - 12), instrument: 1)
        let (program, writes) = try volumeWrites(song(instrument(frames: frames), cells: [(0, cell)]), calls: 1)

        let stream = writes.prefix(program.samples[0].valueCount)
        XCTAssertEqual(stream.map(\.cycle), (1...program.samples[0].valueCount).map { $0 * 246 })
    }

    func testALoopRunsOnUntilItIsStopped() throws {
        let frames = (0..<32).map { Float(sin(Double($0) * .pi / 8)) }
        let noteOff = PatternCell(effect: EffectCommand(code: EffectCommand.nativeNoteOffCode))
        let looped = instrument(frames: frames, loop: SampleLoop(startFrame: 16, endFrame: 32))
        let (program, writes) = try volumeWrites(song(looped, cells: [(0, PatternCell(note: root, instrument: 1)), (1, noteOff)]), calls: 4)
        let sample = program.samples[0]

        // Two calls of values, then the player's own writes again.
        let values = 2 * frame / 123
        XCTAssertEqual(writes.count, values + 2)
        XCTAssertEqual(sample.loopStartByte, 8)
        for (index, write) in writes.prefix(values).enumerated() {
            let position = index < 32 ? index : 16 + (index - 16) % 16
            guard write.value == idleMode | sample.value(at: position) else {
                return XCTFail("value \(index) is \(write.value), the sample holds \(sample.value(at: position))")
            }
        }
        XCTAssertEqual(writes.suffix(2).map(\.value), [rest, rest])
    }

    func testTheFilterModeTravelsWithTheSampleValues() throws {
        let frames = (0..<400).map { Float(sin(Double($0) * 0.3)) }
        var song = song(instrument(frames: frames), cells: [(0, PatternCell(note: root, instrument: 1))])
        song.patterns[0].rows[1].cells[0] = PatternCell(note: Note(.c, octave: 3), instrument: 0)
        let (_, writes) = try volumeWrites(song, calls: 4)

        // The high pass arrives with the player's write of the third call,
        // which the sample turns into its own high nibble.
        XCTAssertTrue(writes.filter { $0.cycle < 2 * frame }.allSatisfy { $0.value & 0xf0 == idleMode })
        let later = writes.filter { $0.cycle > 2 * frame + 400 && $0.cycle < 3 * frame }
        XCTAssertFalse(later.isEmpty)
        XCTAssertTrue(later.allSatisfy { $0.value & 0xf0 == 0x40 })
    }

    func testAMutedSampleVoiceLeavesTheRegisterAtRest() throws {
        let frames = (0..<200).map { Float(sin(Double($0) * 0.3)) }
        let (_, writes) = try volumeWrites(song(instrument(frames: frames), cells: [(0, PatternCell(note: root, instrument: 1))]), calls: 2, muted: true)

        XCTAssertTrue(writes.allSatisfy { $0.value == rest })
    }
}
