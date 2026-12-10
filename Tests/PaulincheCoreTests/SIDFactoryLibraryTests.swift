import XCTest
@testable import PaulincheCore

final class SIDFactoryLibraryTests: XCTestCase {
    func testTheLibraryHasAtLeastTwentyInstrumentsInEveryCategoryNamedOnce() {
        let entries = SIDFactoryLibrary.entries

        XCTAssertGreaterThanOrEqual(entries.count, 20)
        XCTAssertEqual(Set(entries.map(\.instrument.name)).count, entries.count)
        for category in SIDFactoryLibrary.Category.allCases {
            XCTAssertGreaterThanOrEqual(SIDFactoryLibrary.entries(in: category).count, 5, category.rawValue)
        }
    }

    func testEveryInstrumentIsWhatTheEditorWouldMakeOfIt() {
        for entry in SIDFactoryLibrary.entries {
            XCTAssertEqual(entry.instrument.normalized(), entry.instrument, entry.instrument.name)
        }
    }

    func testAnInstrumentIsANewOneOnEveryRead() throws {
        let first = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        let second = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))

        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.color, .cyan)
    }

    func testTheTourPlaysEveryInstrumentAndCompilesClean() throws {
        let song = SIDFactoryLibrary.tourSong()
        let compilation = SIDProgramCompiler.compile(song: song)
        let program = try XCTUnwrap(compilation.program)

        XCTAssertEqual(compilation.issues, [])
        XCTAssertEqual(song.orders.count, SIDFactoryLibrary.entries.count)
        let played = Set(song.patterns.flatMap { $0.rows.flatMap { $0.cells.compactMap(\.instrument) } })
        XCTAssertEqual(played, Set(song.instruments.indices))

        // Every pattern opens a gate on the voice that plays its instrument.
        let calls = SIDPlaybackReferencePlayer.traceOnePass(program: program).calls
        let callsPerPattern = 16 * song.speed
        XCTAssertEqual(calls.count, song.orders.count * callsPerPattern)
        let control = UInt8(7 + 4)
        for order in song.orders.indices {
            let writes = calls[order * callsPerPattern..<(order + 1) * callsPerPattern].flatMap(\.writes)
            XCTAssertTrue(
                writes.contains { $0.register == control && $0.value & 0x01 != 0 },
                song.patterns[order].name
            )
        }
    }
}
