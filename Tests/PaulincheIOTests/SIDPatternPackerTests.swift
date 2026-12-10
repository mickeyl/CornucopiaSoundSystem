import XCTest
@testable import PaulincheCore
@testable import PaulincheIO

final class SIDPatternPackerTests: XCTestCase {
    private typealias Cell = SIDCompiledProgram.Cell

    private func row(_ cells: [Int: Cell]) -> [Cell] {
        (0..<SIDVoiceLayout.channelCount).map { cells[$0] ?? .empty }
    }

    func testAnEmptyRowIsItsMaskAlone() {
        XCTAssertEqual(SIDPatternPacker.pack(row: row([:]), playsSamples: true), [0])
    }

    func testACellStoresOnlyTheHalvesItHasEffectFirst() {
        let cells = row([
            0: Cell(note: 61, instrument: 2, effect: .none, argument: 0),
            1: Cell(note: 0, instrument: 0, effect: .noteOff, argument: 0),
            2: Cell(note: 49, instrument: 1, effect: .vibrato, argument: 0x48),
        ])

        XCTAssertEqual(SIDPatternPacker.pack(row: cells, playsSamples: false), [
            0b0011_0110,
            2, 61,
            0, SIDEffectOpcode.noteOff.rawValue,
            0x48, SIDEffectOpcode.vibrato.rawValue, 1, 49,
        ])
    }

    func testTheSampleVoiceKeepsItsNotesOnlyInASongWithSamples() {
        let cells = row([
            SIDVoiceLayout.sampleVoiceChannel: Cell(note: 61, instrument: 1, effect: .setSpeed, argument: 4),
        ])

        XCTAssertEqual(
            SIDPatternPacker.pack(row: cells, playsSamples: true),
            [0b1100_0000, 4, SIDEffectOpcode.setSpeed.rawValue, 1, 61]
        )
        XCTAssertEqual(
            SIDPatternPacker.pack(row: cells, playsSamples: false),
            [0b0100_0000, 4, SIDEffectOpcode.setSpeed.rawValue]
        )
    }

    func testARowThatOccursAgainIsStoredOnceForTheWholeSong() throws {
        for fixture in SIDPlayerParityFixtures.all() {
            let program = try XCTUnwrap(SIDProgramCompiler.compile(song: fixture.song).program, fixture.id)
            let packed = SIDPatternPacker.pack(program)

            XCTAssertEqual(Set(packed.rows).count, packed.rows.count, fixture.id)
            XCTAssertEqual(packed.patterns.map(\.count), program.patterns.map(\.rowCount), fixture.id)
            for (pattern, rows) in zip(program.patterns, packed.patterns) {
                for (row, index) in rows.enumerated() {
                    let cells = (0..<SIDVoiceLayout.channelCount).map { pattern.cell(row: row, channel: $0) }
                    XCTAssertEqual(
                        packed.rows[index],
                        SIDPatternPacker.pack(row: cells, playsSamples: !program.samples.isEmpty),
                        "\(fixture.id) row \(row)"
                    )
                }
            }
        }
    }

    func testPackingShrinksTheBundledSongs() throws {
        for demo in BundledDemoProject.projects(for: .commodoreSID) {
            let program = try XCTUnwrap(SIDProgramCompiler.compile(song: try demo.loadSong()).program)
            let packed = SIDPatternPacker.pack(program)
            let rowCount = program.patterns.reduce(0) { $0 + $1.rowCount }
            let packedBytes = 2 * rowCount + packed.rows.reduce(0) { $0 + $1.count }

            XCTAssertLessThan(packedBytes * 2, rowCount * 16, demo.rawValue)
        }
    }
}
