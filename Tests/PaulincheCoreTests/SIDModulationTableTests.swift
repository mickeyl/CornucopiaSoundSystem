import XCTest
@testable import PaulincheCore

final class SIDModulationTableTests: XCTestCase {
    private let lead = SIDInstrument(
        name: "Lead",
        adsr: SIDADSR(attack: 0, decay: 9, sustain: 10, release: 8),
        baseWaveform: .pulse,
        pulseWidth: 1_000
    )

    // MARK: The table by itself

    func testASegmentSetsInOneCallOrAddsOnEachOfItsCalls() {
        let table = SIDPulseTable(segments: [.move(delta: 100, calls: 3), .set(500), .move(delta: -50, calls: 2)])

        XCTAssertEqual(table.values(from: 1_000, calls: 8), [1_100, 1_200, 1_300, 500, 450, 400, 400, 400])
    }

    func testATableContinuesAtItsLoopStart() {
        let table = SIDPulseTable(segments: [.set(10), .move(delta: 5, calls: 2), .move(delta: -10, calls: 1)], loopStart: 1)

        XCTAssertEqual(table.values(from: 0, calls: 8), [10, 15, 20, 10, 15, 20, 10, 15])
    }

    func testAValuePastItsRangeWrapsLikeTheRegister() {
        XCTAssertEqual(SIDPulseTable(segments: [.move(delta: 100, calls: 3)]).values(from: 4_000, calls: 3), [4, 104, 204])
        XCTAssertEqual(SIDPulseTable(segments: [.move(delta: -100, calls: 1)]).values(from: 50, calls: 1), [4_046])
        XCTAssertEqual(SIDFilterTable(segments: [.move(delta: 100, calls: 1)]).values(from: 2_000, calls: 1), [52])
    }

    /// The sweep of earlier versions: up first, never past a bound.
    private func formerTriangle(start: Int, minimum: Int, maximum: Int, speed: Int, calls: Int) -> [Int] {
        var width = start
        var rising = true
        return (0..<calls).map { _ in
            if rising {
                width += speed
                if width >= maximum {
                    width = maximum
                    rising = false
                }
            } else {
                width -= speed
                if width <= minimum {
                    width = minimum
                    rising = true
                }
            }
            return width
        }
    }

    func testTheTriangleMovesLikeTheSweepItReplaces() {
        let bounds = [(900, 1_100), (0, 4_095), (50, 2_100), (1_000, 1_000), (17, 18)]
        for (minimum, maximum) in bounds {
            for speed in [1, 7, 24, 60, 255] {
                for start in Set([minimum, maximum, (minimum + maximum) / 2]) {
                    let table = SIDPulseTable.triangle(from: start, minimum: minimum, maximum: maximum, speed: speed)
                    let calls = 3 * (maximum - minimum) / speed + 40
                    XCTAssertTrue(table.isInRange, "\(minimum)...\(maximum) at \(speed) from \(start)")
                    XCTAssertEqual(
                        table.values(from: start, calls: calls),
                        formerTriangle(start: start, minimum: minimum, maximum: maximum, speed: speed, calls: calls),
                        "\(minimum)...\(maximum) at \(speed) from \(start)"
                    )
                }
            }
        }
    }

    func testTheFilterSweepMovesLikeTheSweepItReplaces() {
        for (start, target) in [(200, 1_800), (1_500, 100), (0, 2_047), (2_047, 0), (700, 701)] {
            for speed in [1, 37, 255] {
                let table = SIDFilterTable.sweep(from: SIDFilterSetting(cutoff: start, resonance: 7, mode: .bandPass), to: target, speed: speed)
                var cutoff = start
                let calls = abs(target - start) / speed + 5
                let former = (0..<calls).map { _ in
                    cutoff = cutoff < target ? min(target, cutoff + speed) : max(target, cutoff - speed)
                    return cutoff
                }
                XCTAssertEqual(table?.values(from: start, calls: calls), former, "\(start) to \(target) at \(speed)")
                // Arriving must not change what the sweep never touched.
                for case let .set(setting)? in [table?.segments.last] {
                    XCTAssertEqual(setting, SIDFilterSetting(cutoff: target, resonance: 7, mode: .bandPass))
                }
            }
        }
        XCTAssertNil(SIDFilterTable.sweep(from: SIDFilterSetting(cutoff: 300), to: 300, speed: 4))
    }

    func testAProjectFromBeforeTheTablesDecodesItsSweeps() throws {
        var instrument = lead
        instrument.filterRouted = true
        instrument.filterProgram = SIDFilterProgram(start: SIDFilterSetting(cutoff: 300, resonance: 9, mode: .lowPass))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(instrument)) as? [String: Any])
        object["pulseWidthProgram"] = ["minimum": 512, "maximum": 3_072, "speed": 24]
        var filter = try XCTUnwrap(object["filterProgram"] as? [String: Any])
        filter["sweep"] = ["target": 1_800, "speed": 30]
        object["filterProgram"] = filter
        for index in (object["sequence"] as? [String: Any]).flatMap({ $0["steps"] as? [[String: Any]] })?.indices ?? 0..<0 {
            var sequence = try XCTUnwrap(object["sequence"] as? [String: Any])
            var steps = try XCTUnwrap(sequence["steps"] as? [[String: Any]])
            steps[index]["test"] = nil
            sequence["steps"] = steps
            object["sequence"] = sequence
        }

        let decoded = try JSONDecoder().decode(SIDInstrument.self, from: JSONSerialization.data(withJSONObject: object))

        XCTAssertEqual(decoded.pulseTable, .triangle(from: 1_000, minimum: 512, maximum: 3_072, speed: 24))
        XCTAssertEqual(decoded.filterProgram, .sweep(from: SIDFilterSetting(cutoff: 300, resonance: 9, mode: .lowPass), to: 1_800, speed: 30))
        XCTAssertEqual(decoded.sequence, instrument.sequence)
        XCTAssertEqual(decoded.normalized(), decoded)
    }

    // MARK: In the player

    func testThePulseTableRestsInTheCallThatStartsItThenRuns() throws {
        let table = SIDPulseTable(segments: [.move(delta: 60, calls: 2), .set(300), .move(delta: -7, calls: 3)], loopStart: 1)
        var instrument = lead
        instrument.pulseTable = table
        var song = SIDSongFixture.song(instruments: [.sid(instrument)], speed: 31)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)

        let calls = try trace(song, calls: 12)

        XCTAssertEqual(calls.map { pulseWidth(0, in: $0) }, [1_000] + table.values(from: 1_000, calls: 11))
        XCTAssertEqual(calls.map(\.transport.pulseTableVoices), [0] + Array(repeating: 1, count: 11))
    }

    func testATableThatEndsLeavesItsLastValue() throws {
        var instrument = lead
        instrument.pulseTable = SIDPulseTable(segments: [.move(delta: 100, calls: 2)])
        var song = SIDSongFixture.song(instruments: [.sid(instrument)], speed: 31)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)

        let calls = try trace(song, calls: 6)

        XCTAssertEqual(calls.map { pulseWidth(0, in: $0) }, [1_000, 1_100, 1_200, 1_200, 1_200, 1_200])
        XCTAssertEqual(calls.map(\.transport.pulseTableVoices), [0, 1, 1, 0, 0, 0], "a finished table costs the player nothing")
    }

    private func pulseSong(carries: Bool) -> PaulincheSong {
        var rising = lead
        rising.pulseTable = SIDPulseTable(segments: [.move(delta: 10, calls: 255)], continuesAcrossNotes: carries)
        var other = lead
        other.pulseWidth = 3_000
        var song = SIDSongFixture.song(instruments: [.sid(rising), .sid(other)], speed: 3)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        song.patterns[0].rows[1].cells[0] = PatternCell(note: Note(.e, octave: 4))
        song.patterns[0].rows[2].cells[0] = PatternCell(note: Note(.g, octave: 4), instrument: 1)
        song.patterns[0].rows[3].cells[0] = PatternCell(note: Note(.c, octave: 5), instrument: 0)
        return song
    }

    func testANoteOfTheSameInstrumentCarriesItsPulseTableOn() throws {
        let widths = try trace(pulseSong(carries: true), calls: 12).map { pulseWidth(0, in: $0) }

        // The second note moves on in its own trigger call. Another
        // instrument in between ends the carry.
        XCTAssertEqual(widths, [1_000, 1_010, 1_020, 1_030, 1_040, 1_050, 3_000, 3_000, 3_000, 1_000, 1_010, 1_020])
    }

    func testWithoutCarryEveryNoteStartsItsPulseTableOver() throws {
        let widths = try trace(pulseSong(carries: false), calls: 12).map { pulseWidth(0, in: $0) }

        XCTAssertEqual(widths, [1_000, 1_010, 1_020, 1_000, 1_010, 1_020, 3_000, 3_000, 3_000, 1_000, 1_010, 1_020])
    }

    func testAFilterSegmentSetsResonanceAndModeWithTheCutoff() throws {
        var instrument = lead
        instrument.filterRouted = true
        instrument.filterProgram = SIDFilterProgram(
            start: SIDFilterSetting(cutoff: 200, resonance: 12, mode: .bandPass),
            table: SIDFilterTable(segments: [
                .move(delta: 25, calls: 2),
                .set(SIDFilterSetting(cutoff: 900, resonance: 3, mode: [.lowPass, .highPass])),
                .move(delta: -100, calls: 1),
            ])
        )
        var song = SIDSongFixture.song(instruments: [.sid(instrument)], speed: 31)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)

        let filters = try trace(song, calls: 6).map(filter)

        XCTAssertEqual(filters.map(\.cutoff), [200, 225, 250, 900, 800, 800])
        XCTAssertEqual(filters.map(\.resonance), [12, 12, 12, 3, 3, 3])
        XCTAssertEqual(filters.map(\.mode), [0x20, 0x20, 0x20, 0x50, 0x50, 0x50])
    }

    private func filterSong(carries: Bool) -> PaulincheSong {
        var opening = lead
        opening.filterRouted = true
        opening.filterProgram = SIDFilterProgram(
            start: SIDFilterSetting(cutoff: 200, resonance: 12, mode: .lowPass),
            table: SIDFilterTable(segments: [.move(delta: 10, calls: 255)], continuesAcrossNotes: carries)
        )
        var fixed = lead
        fixed.filterProgram = SIDFilterProgram(start: SIDFilterSetting(cutoff: 2_000))
        var song = SIDSongFixture.song(instruments: [.sid(opening), .sid(fixed)], speed: 2)
        let noteOff = EffectCommand(code: EffectCommand.nativeNoteOffCode)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        song.patterns[0].rows[1].cells[1] = PatternCell(note: Note(.e, octave: 4), instrument: 0)
        song.patterns[0].rows[2].cells[1] = PatternCell(effect: noteOff)
        song.patterns[0].rows[3].cells[0] = PatternCell(note: Note(.g, octave: 4))
        song.patterns[0].rows[4].cells[2] = PatternCell(note: Note(.c, octave: 3), instrument: 1)
        song.patterns[0].rows[5].cells[0] = PatternCell(note: Note(.c, octave: 5))
        return song
    }

    func testAFilterTableCarriesOnAcrossVoicesAndRestsWhileNoNoteHoldsIt() throws {
        let cutoffs = try trace(filterSong(carries: true), calls: 12).map { filter(in: $0).cutoff }

        // Rows: start, carried on by another voice, released (idle filter,
        // the table rests), carried on, taken by another program, started
        // over because that program was the last on the filter.
        XCTAssertEqual(cutoffs, [200, 210, 220, 230, 1_024, 1_024, 240, 250, 2_000, 2_000, 200, 210])
    }

    func testWithoutCarryEveryNoteStartsItsFilterTableOver() throws {
        let cutoffs = try trace(filterSong(carries: false), calls: 12).map { filter(in: $0).cutoff }

        XCTAssertEqual(cutoffs, [200, 210, 200, 210, 1_024, 1_024, 200, 210, 2_000, 2_000, 200, 210])
    }

    func testTheTestBitReachesTheControlRegister() throws {
        var instrument = lead
        instrument.sequence = SIDStepSequence(steps: [
            SIDStepSequence.Step(waveform: .noise, test: true),
            SIDStepSequence.Step(waveform: .noise),
        ])
        var song = SIDSongFixture.song(instruments: [.sid(instrument)], speed: 31)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)

        let controls = try trace(song, calls: 3).map { call in call.writes.last { $0.register == SIDRegister.control }?.value }

        XCTAssertEqual(controls, [0x89, 0x81, 0x81])
    }

    // MARK: Compiling

    func testInstrumentsWithTheSameTableShareItsRows() throws {
        var first = lead
        first.pulseTable = .triangle(from: 1_000, minimum: 900, maximum: 1_100, speed: 60)
        var second = first
        second.name = "Twin"
        var third = lead
        third.pulseTable = SIDPulseTable(segments: [.move(delta: 1, calls: 1)], loopStart: 0)
        let song = SIDSongFixture.song(instruments: [.sid(first), .sid(second), .sid(lead), .sid(third)])

        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)

        let triangleRows = try XCTUnwrap(first.pulseTable).segments.count
        XCTAssertEqual(program.pulseRows.count, 1 + triangleRows + 1)
        XCTAssertEqual(program.instruments.map(\.pulseStart), [1, 1, 0, UInt8(1 + triangleRows)])
        XCTAssertEqual(program.pulseRows[0], .rest)
        XCTAssertEqual(program.pulseRows.last?.next, UInt8(1 + triangleRows), "a loop names its row in the song's list")
        XCTAssertEqual(program.filterRows, [.rest])
    }

    func testMoreSegmentsThanOneByteAddressesAreRefused() {
        let instruments = (0..<5).map { index -> Instrument in
            var instrument = lead
            instrument.pulseTable = SIDPulseTable(segments: (0..<64).map { .move(delta: index + 1, calls: $0 + 1) })
            return .sid(instrument)
        }

        let errors = SIDProgramCompiler.compile(song: SIDSongFixture.song(instruments: instruments)).errors

        XCTAssertEqual(errors.map(\.kind), [.tooManyTableSegments(table: .pulse, count: 320)])
    }

    func testRingOnAStepWithoutTheTriangleIsAWarning() {
        var instrument = lead
        instrument.sequence = SIDStepSequence(steps: [
            SIDStepSequence.Step(waveform: .triangle, ring: true),
            SIDStepSequence.Step(ring: true),
        ])

        let compilation = SIDProgramCompiler.compile(song: SIDSongFixture.song(instruments: [.sid(instrument)]))

        XCTAssertNotNil(compilation.program)
        XCTAssertEqual(compilation.warnings.map(\.kind), [.ringWithoutTriangle(instrumentIndex: 0, step: 1)])
    }

    // MARK: Live edits

    func testALiveEditThatShiftsTheRowsKeepsThePlaceInTheTable() throws {
        var rising = lead
        rising.pulseTable = SIDPulseTable(segments: [.move(delta: 10, calls: 4), .move(delta: -5, calls: 4)], loopStart: 0)
        var padding = lead
        padding.pulseTable = SIDPulseTable(segments: [.set(7), .set(8), .set(9)])
        var song = SIDSongFixture.song(instruments: [.sid(rising)], speed: 31)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        var grown = song
        grown.instruments.append(.sid(padding))
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)
        let shifted = Self.withPulseTablesSwapped(try XCTUnwrap(SIDProgramCompiler.compile(song: grown).program))
        XCTAssertNotEqual(shifted.instruments[0].pulseStart, program.instruments[0].pulseStart)

        var buffer = SIDPlayerCallBuffer()
        var untouched = SIDPlayerKernel(program: program)
        let expected = (0..<12).map { _ -> Int in
            untouched.advancePlayerCall(into: &buffer)
            return pulseWidth(0, in: buffer.writes)
        }
        var kernel = SIDPlayerKernel(program: program)
        let widths = (0..<12).map { call -> Int in
            if call == 6 { kernel.replaceProgram(shifted) }
            kernel.advancePlayerCall(into: &buffer)
            return pulseWidth(0, in: buffer.writes)
        }

        XCTAssertEqual(widths, expected)
    }

    /// The program with its second instrument's pulse rows ahead of its
    /// first's, as an edit elsewhere in the song can leave them.
    private static func withPulseTablesSwapped(_ program: SIDCompiledProgram) -> SIDCompiledProgram {
        var swapped = program
        let first = program.instruments[0]
        let second = program.instruments[1]
        let firstRows = Array(program.pulseRows[Int(first.pulseStart)..<Int(first.pulseStart) + Int(first.pulseRowCount)])
        let secondRows = Array(program.pulseRows[Int(second.pulseStart)..<Int(second.pulseStart) + Int(second.pulseRowCount)])
        func moved(_ rows: [SIDCompiledProgram.ModulationRow], from old: UInt8, to new: UInt8) -> [SIDCompiledProgram.ModulationRow] {
            rows.map { row in
                var copy = row
                if row.next != 0 { copy.next = row.next - old + new }
                return copy
            }
        }
        let secondStart: UInt8 = 1
        let firstStart = secondStart + second.pulseRowCount
        swapped.pulseRows = [.rest]
            + moved(secondRows, from: second.pulseStart, to: secondStart)
            + moved(firstRows, from: first.pulseStart, to: firstStart)
        swapped.instruments[0].pulseStart = firstStart
        swapped.instruments[1].pulseStart = secondStart
        return swapped
    }

    // MARK: Helpers

    private func trace(_ song: PaulincheSong, calls: Int) throws -> [SIDReferenceCall] {
        let compilation = SIDProgramCompiler.compile(song: song)
        let program = try XCTUnwrap(compilation.program, "\(compilation.errors)")
        return SIDPlaybackReferencePlayer.trace(program: program, calls: calls).calls
    }

    private func pulseWidth(_ voice: Int, in call: SIDReferenceCall) -> Int {
        pulseWidth(voice, in: call.writes)
    }

    private func pulseWidth(_ voice: Int, in writes: [SIDRegisterWrite]) -> Int {
        func value(_ register: UInt8) -> Int {
            Int(writes.last { Int($0.register) == voice * 7 + Int(register) }?.value ?? 0)
        }
        return value(SIDRegister.pulseWidthLow) | (value(SIDRegister.pulseWidthHigh) << 8)
    }

    private struct Filter {
        var cutoff: Int
        var resonance: Int
        var mode: Int
    }

    private func filter(in call: SIDReferenceCall) -> Filter {
        let values = call.writes.suffix(4).map { Int($0.value) }
        return Filter(cutoff: (values[1] << 3) | values[0], resonance: values[2] >> 4, mode: values[3] & 0xf0)
    }
}
