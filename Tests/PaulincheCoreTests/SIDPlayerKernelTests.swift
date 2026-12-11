import XCTest
@testable import PaulincheCore

final class SIDPlayerKernelTests: XCTestCase {
    private let lead = SIDInstrument(
        name: "Lead",
        adsr: SIDADSR(attack: 0, decay: 9, sustain: 10, release: 8),
        baseWaveform: .pulse,
        pulseWidth: 0x0800
    )

    // MARK: Write contract

    func testIdleSongWritesTheCanonicalGroupOnEveryCall() throws {
        let calls = try trace(SIDSongFixture.song(instruments: []), calls: 3)

        let expectedRegisters: [UInt8] = [
            0, 1, 2, 3, 5, 6, 4,
            7, 8, 9, 10, 12, 13, 11,
            14, 15, 16, 17, 19, 20, 18,
            0x15, 0x16, 0x17, 0x18,
        ]
        for call in calls {
            XCTAssertEqual(call.writes.map(\.register), expectedRegisters)
            XCTAssertTrue(call.writes.allSatisfy { $0.delayCyclesBefore == 0 })
        }
        // Idle filter: cutoff 1024, no resonance, low-pass, volume 15.
        XCTAssertEqual(calls[0].writes.suffix(4).map(\.value), [0x00, 0x80, 0x00, 0x1f])
        XCTAssertTrue(calls[0].writes.prefix(21).allSatisfy { $0.value == 0 })
    }

    func testHardRestartResetsUnderTheTestBitThenWaitsThreeHundredCycles() throws {
        var song = SIDSongFixture.song(instruments: [.sid(lead)])
        song.patterns[0].rows[0].cells[1] = PatternCell(note: Note(.a, octave: 4), instrument: 0)

        let call = try XCTUnwrap(trace(song, calls: 1).first)

        XCTAssertEqual(Array(call.writes.prefix(3)), [
            SIDRegisterWrite(register: 12, value: 0x00),
            SIDRegisterWrite(register: 13, value: 0x00),
            SIDRegisterWrite(register: 11, value: 0x08),
        ])
        XCTAssertEqual(call.writes[3], SIDRegisterWrite(register: 0, value: 0, delayCyclesBefore: 300))
        XCTAssertEqual(call.writes.count, 3 + 25)
        XCTAssertEqual(call.writes.filter { $0.delayCyclesBefore != 0 }.count, 1)
        // A-4 is 7493 = $1d45 on PAL.
        XCTAssertEqual(voiceValues(1, in: call), [0x45, 0x1d, 0x00, 0x08, 0x09, 0xa8, 0x41])
        XCTAssertEqual(call.transport.triggeredVoices, 0b010)
    }

    func testWithoutHardRestartATriggerOnlyDropsTheGateFirst() throws {
        var song = SIDSongFixture.song(instruments: [.sid(lead)], settings: SIDSongSettings(hardRestart: .off))
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.a, octave: 4), instrument: 0)

        let call = try XCTUnwrap(trace(song, calls: 1).first)

        XCTAssertEqual(call.writes.first, SIDRegisterWrite(register: 4, value: 0x40))
        XCTAssertEqual(call.writes.count, 1 + 25)
        XCTAssertTrue(call.writes.allSatisfy { $0.delayCyclesBefore == 0 })
        XCTAssertEqual(voiceValues(0, in: call).last, 0x41)
    }

    func testSimultaneousTriggersShareOneRestartGap() throws {
        var song = SIDSongFixture.song(instruments: [.sid(lead)])
        for channel in 0..<3 {
            song.patterns[0].rows[0].cells[channel] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        }

        let call = try XCTUnwrap(trace(song, calls: 1).first)

        XCTAssertEqual(call.writes.prefix(9).map(\.register), [5, 6, 4, 12, 13, 11, 19, 20, 18])
        XCTAssertEqual(call.writes.count, SIDPlayerCallBuffer.capacity)
        XCTAssertEqual(call.writes.map(\.delayCyclesBefore).filter { $0 != 0 }, [300])
    }

    func testNoteOffClearsTheGateAndKeepsTheVoiceWriting() throws {
        var song = SIDSongFixture.song(instruments: [.sid(lead)], speed: 2)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.a, octave: 4), instrument: 0)
        song.patterns[0].rows[2].cells[0] = PatternCell(effect: EffectCommand(code: EffectCommand.nativeNoteOffCode))

        let calls = try trace(song, calls: 6)

        XCTAssertEqual(calls.map { voiceValues(0, in: $0).last }, [0x41, 0x41, 0x41, 0x41, 0x40, 0x40])
        XCTAssertEqual(voiceValues(0, in: calls[5]).prefix(2), [0x45, 0x1d])
    }

    // MARK: Instrument programs

    func testStepSequenceWalksWaveformGateAndPitchThenLoops() throws {
        let instrument = SIDInstrument(
            name: "Sequence",
            baseWaveform: .sawtooth,
            sequence: SIDStepSequence(
                steps: [
                    .init(waveform: .noise, pitch: .absolute(midiNote: 84)),
                    .init(pitch: .relative(semitones: 0)),
                    .init(pitch: .relative(semitones: 12)),
                ],
                loopStart: 1,
                callsPerStep: 2
            )
        )
        var song = SIDSongFixture.song(instruments: [.sid(instrument)], speed: 31)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 5), instrument: 0)
        let table = SIDFrequencyTable(clockHz: SIDTargetProfile.c64PAL.clockHz)
        let c5 = table.frequency(forPitch: SIDFrequencyTable.pitch(midiNote: 72))
        let c6 = table.frequency(forPitch: SIDFrequencyTable.pitch(midiNote: 84))

        let calls = try trace(song, calls: 10)

        XCTAssertEqual(calls.map { voiceValues(0, in: $0)[6] }, [0x81, 0x81, 0x21, 0x21, 0x21, 0x21, 0x21, 0x21, 0x21, 0x21])
        XCTAssertEqual(calls.map { frequency(0, in: $0) }, [c6, c6, c5, c5, c6, c6, c5, c5, c6, c6])
    }

    func testPulseWidthSweepBouncesBetweenItsBounds() throws {
        var instrument = lead
        instrument.pulseWidth = 1_000
        instrument.pulseTable = .triangle(from: 1_000, minimum: 900, maximum: 1_100, speed: 60)
        var song = SIDSongFixture.song(instruments: [.sid(instrument)], speed: 31)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)

        let widths = try trace(song, calls: 9).map { pulseWidth(0, in: $0) }

        XCTAssertEqual(widths, [1_000, 1_060, 1_100, 1_040, 980, 920, 900, 960, 1_020])
    }

    func testVibratoIsASymmetricTriangleAfterItsDelay() throws {
        var instrument = lead
        instrument.vibrato = SIDVibrato(delayCalls: 2, halfPeriodCalls: 4, step: 32)
        var song = SIDSongFixture.song(instruments: [.sid(instrument)], speed: 31)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.a, octave: 4), instrument: 0)
        let table = SIDFrequencyTable(clockHz: SIDTargetProfile.c64PAL.clockHz)
        let centre = SIDFrequencyTable.pitch(midiNote: 69)

        let frequencies = try trace(song, calls: 13).map { frequency(0, in: $0) }

        let offsets = [0, 0, 0, 32, 64, 32, 0, -32, -64, -32, 0, 32, 64]
        XCTAssertEqual(frequencies, offsets.map { table.frequency(forPitch: centre + $0) })
    }

    func testAFineTuneMovesTheNoteAndItsVibratoSwingsAroundIt() throws {
        var tuned = lead
        tuned.fineTune = 48
        var wobbling = lead
        wobbling.fineTune = -32
        wobbling.vibrato = SIDVibrato(delayCalls: 1, halfPeriodCalls: 4, step: 32)
        var song = SIDSongFixture.song(instruments: [.sid(tuned), .sid(wobbling), .sid(lead)], speed: 4)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.a, octave: 4), instrument: 0)
        song.patterns[0].rows[1].cells[0] = PatternCell(note: Note(.a, octave: 4), instrument: 1)
        song.patterns[0].rows[3].cells[0] = PatternCell(note: Note(.a, octave: 4), instrument: 2)
        let table = SIDFrequencyTable(clockHz: SIDTargetProfile.c64PAL.clockHz)
        let centre = SIDFrequencyTable.pitch(midiNote: 69)

        let frequencies = try trace(song, calls: 13).map { frequency(0, in: $0) }

        let offsets = [48, 48, 48, 48, -32, -32, 0, 32, 0, -32, -64, -96, 0]
        XCTAssertEqual(frequencies, offsets.map { table.frequency(forPitch: centre + $0) })
    }

    func testInstrumentColumnAloneDoesNotTouchTheSoundingNote() throws {
        let other = SIDInstrument(name: "Other", adsr: SIDADSR(attack: 15, decay: 15, sustain: 15, release: 15), baseWaveform: .triangle)
        var song = SIDSongFixture.song(instruments: [.sid(lead), .sid(other)], speed: 1)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.a, octave: 4), instrument: 0)
        song.patterns[0].rows[1].cells[0] = PatternCell(instrument: 1)
        song.patterns[0].rows[2].cells[0] = PatternCell(note: Note(.a, octave: 4))

        let calls = try trace(song, calls: 3)

        XCTAssertEqual(voiceValues(0, in: calls[1]).suffix(3), [0x09, 0xa8, 0x41])
        XCTAssertEqual(voiceValues(0, in: calls[2]).suffix(3), [0xff, 0xff, 0x11])
    }

    // MARK: Filter

    func testNewestFilteredNoteOwnsTheFilterUntilItIsReleased() throws {
        var sweep = lead
        sweep.filterRouted = true
        sweep.filterProgram = .sweep(from: SIDFilterSetting(cutoff: 200, resonance: 12, mode: .bandPass), to: 260, speed: 25)
        var fixed = lead
        fixed.filterRouted = true
        fixed.filterProgram = SIDFilterProgram(start: SIDFilterSetting(cutoff: 2_047, resonance: 3, mode: .highPass))
        var song = SIDSongFixture.song(instruments: [.sid(sweep), .sid(fixed), .sid(lead)], speed: 1)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        song.patterns[0].rows[0].cells[2] = PatternCell(note: Note(.c, octave: 4), instrument: 2)
        song.patterns[0].rows[4].cells[1] = PatternCell(note: Note(.c, octave: 4), instrument: 1)
        song.patterns[0].rows[5].cells[0] = PatternCell(effect: EffectCommand(code: EffectCommand.nativeNoteOffCode))
        song.patterns[0].rows[6].cells[1] = PatternCell(effect: EffectCommand(code: EffectCommand.nativeNoteOffCode))

        let filters = try trace(song, calls: 8).map(filter)

        // Voice 0 claims and sweeps 200 -> 260, voice 1 steals, its release
        // hands the filter back to the idle setting, not to voice 0.
        XCTAssertEqual(filters.map(\.cutoff), [200, 225, 250, 260, 2_047, 2_047, 1_024, 1_024])
        XCTAssertEqual(filters.map(\.resonance), [12, 12, 12, 12, 3, 3, 0, 0])
        XCTAssertEqual(filters.map(\.mode), [0x20, 0x20, 0x20, 0x20, 0x40, 0x40, 0x10, 0x10])
        XCTAssertEqual(filters.map(\.routing), [0b001, 0b001, 0b001, 0b001, 0b011, 0b011, 0b011, 0b011])
        XCTAssertTrue(filters.allSatisfy { $0.volume == 15 })
    }

    // MARK: Transport

    func testSpeedGrooveAndSetSpeedDecideCallsPerRow() throws {
        var plain = SIDSongFixture.song(instruments: [], speed: 3)
        plain.patterns[0].rows[2].cells[3] = PatternCell(effect: EffectCommand(code: "F", argument: 2))
        XCTAssertEqual(try rowLengths(plain, rows: 5), [3, 3, 2, 2, 2])

        let grooved = SIDSongFixture.song(instruments: [], speed: 6, groove: [7, 5])
        XCTAssertEqual(try rowLengths(grooved, rows: 4), [7, 5, 7, 5])
    }

    func testOrderRepeatsPatternJumpAndBreak() throws {
        var song = SIDSongFixture.song(instruments: [], speed: 1)
        song.patterns = [Pattern(id: 0, rowCount: 16), Pattern(id: 1, rowCount: 16), Pattern(id: 2, rowCount: 16)]
        song.orders = [OrderEntry(patternID: 0, repeatCount: 2), OrderEntry(patternID: 1), OrderEntry(patternID: 2)]
        // Pattern 1 breaks to row 14 of the next order; pattern 2 jumps home.
        song.patterns[1].rows[1].cells[0] = PatternCell(effect: EffectCommand(code: "D", argument: 0x14))
        song.patterns[2].rows[15].cells[2] = PatternCell(effect: EffectCommand(code: "B", argument: 0))

        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)
        let pass = SIDPlaybackReferencePlayer.traceOnePass(program: program)
        let positions = pass.calls.map { "\($0.transport.order):\($0.transport.row)" }

        XCTAssertEqual(pass.calls.count, 16 + 16 + 2 + 2)
        XCTAssertEqual(Array(positions[14...19]), ["0:14", "0:15", "0:0", "0:1", "0:2", "0:3"])
        XCTAssertEqual(Array(positions[32...35]), ["1:0", "1:1", "2:14", "2:15"])
        XCTAssertTrue(pass.calls.allSatisfy { $0.transport.pass == 0 })

        let longer = SIDPlaybackReferencePlayer.trace(program: program, calls: 37)
        XCTAssertEqual(longer.calls[36].transport.pass, 1)
        XCTAssertEqual(longer.calls[36].transport.order, 0)
        XCTAssertEqual(longer.calls[36].transport.row, 0)
    }

    func testSongWrapsToItsStartAfterTheLastOrder() throws {
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: SIDSongFixture.song(instruments: [], speed: 2)).program)

        XCTAssertEqual(SIDPlaybackReferencePlayer.traceOnePass(program: program).calls.count, 32)
    }

    func testSampleVoiceReportsCommandsAndWritesNothing() throws {
        var song = SIDSongFixture.song(instruments: [.sid(lead), SIDSongFixture.sample], speed: 1)
        song.patterns[0].rows[0].cells[3] = PatternCell(note: Note(.c, octave: 4), instrument: 1)
        song.patterns[0].rows[1].cells[3] = PatternCell(effect: EffectCommand(code: EffectCommand.nativeNoteOffCode))
        song.patterns[0].rows[2].cells[3] = PatternCell(note: Note(.d, octave: 4))

        let calls = try trace(song, calls: 4)

        XCTAssertEqual(calls.map(\.transport.sampleCommand), [
            .start(sample: 0, midiNote: 60), .stop, .start(sample: 0, midiNote: 62), .none,
        ])
        XCTAssertTrue(calls.allSatisfy { $0.writes.count == 25 })
    }

    func testNoteWithoutAnInstrumentIsCountedNotPlayed() throws {
        var song = SIDSongFixture.song(instruments: [.sid(lead)])
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4))

        let call = try XCTUnwrap(trace(song, calls: 1).first)

        XCTAssertEqual(call.transport.droppedTriggers, 1)
        XCTAssertEqual(call.transport.triggeredVoices, 0)
        XCTAssertEqual(call.writes.count, 25)
    }

    func testTraceIsReproducible() throws {
        var song = SIDSongFixture.song(instruments: [.sid(lead)], groove: [3, 2])
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        song.patterns[0].rows[3].cells[2] = PatternCell(note: Note(.g, octave: 3), instrument: 0)
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)

        XCTAssertEqual(
            SIDPlaybackReferencePlayer.traceOnePass(program: program),
            SIDPlaybackReferencePlayer.traceOnePass(program: program)
        )
    }

    // MARK: Helpers

    private func trace(_ song: PaulincheSong, calls: Int) throws -> [SIDReferenceCall] {
        let compilation = SIDProgramCompiler.compile(song: song)
        let program = try XCTUnwrap(compilation.program, "\(compilation.errors)")
        return SIDPlaybackReferencePlayer.trace(program: program, calls: calls).calls
    }

    /// The canonical values of one voice in register order 0...6, taken from
    /// the last write to each register in the call.
    private func voiceValues(_ voice: Int, in call: SIDReferenceCall) -> [UInt8] {
        (0..<7).map { offset in
            call.writes.last { Int($0.register) == voice * 7 + offset }?.value ?? 0
        }.reorderedToWriteOrder()
    }

    private func frequency(_ voice: Int, in call: SIDReferenceCall) -> UInt16 {
        let values = voiceValues(voice, in: call)
        return UInt16(values[0]) | (UInt16(values[1]) << 8)
    }

    private func pulseWidth(_ voice: Int, in call: SIDReferenceCall) -> Int {
        let values = voiceValues(voice, in: call)
        return Int(values[2]) | (Int(values[3]) << 8)
    }

    private struct Filter {
        var cutoff: Int
        var resonance: Int
        var routing: Int
        var mode: Int
        var volume: Int
    }

    private func filter(in call: SIDReferenceCall) -> Filter {
        let values = call.writes.suffix(4).map { Int($0.value) }
        return Filter(
            cutoff: (values[1] << 3) | values[0],
            resonance: values[2] >> 4,
            routing: values[2] & 0x0f,
            mode: values[3] & 0xf0,
            volume: values[3] & 0x0f
        )
    }

    private func rowLengths(_ song: PaulincheSong, rows: Int) throws -> [Int] {
        let calls = try trace(song, calls: 200)
        return (0..<rows).map { row in calls.filter { $0.transport.row == row && $0.transport.order == 0 && $0.transport.pass == 0 }.count }
    }
}

private extension Array where Element == UInt8 {
    /// Register order 0...6 to the order the player writes a voice in:
    /// frequency, pulse width, attack/decay, sustain/release, control.
    func reorderedToWriteOrder() -> [UInt8] {
        [self[0], self[1], self[2], self[3], self[5], self[6], self[4]]
    }
}
