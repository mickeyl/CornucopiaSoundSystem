import PaulincheCore
import XCTest
@testable import PaulincheApp

@MainActor
final class SIDFactoryLibraryAppTests: XCTestCase {
    func testAFactoryInstrumentJoinsASIDSongSelectedAndUndoable() throws {
        let model = PaulincheAppModel()
        model.state.song = SIDProjectTemplate.song()
        defer { model.stop() }
        let before = model.state.song.instruments.count
        let entry = try XCTUnwrap(SIDFactoryLibrary.entries(in: .basses).first)

        model.addSIDFactoryInstrument(entry)

        XCTAssertEqual(model.state.song.instruments.count, before + 1)
        XCTAssertEqual(model.state.song.instruments.last, .sid(entry.instrument))
        XCTAssertEqual(model.state.selectedInstrument, before)

        model.undo()
        XCTAssertEqual(model.state.song.instruments.count, before)
    }

    func testAnAmigaSongTakesNoFactorySIDInstrument() throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let before = model.state.song.instruments
        let entry = try XCTUnwrap(SIDFactoryLibrary.entries.first)

        model.addSIDFactoryInstrument(entry)

        XCTAssertEqual(model.state.song.instruments, before)
    }

    func testEveryCategoryHasATitleInBothLanguages() throws {
        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PaulincheApp/Resources")
        func keys(_ language: String) throws -> [String] {
            let text = try String(contentsOf: resources.appendingPathComponent("\(language).lproj/SID.strings"), encoding: .utf8)
            return text.split(separator: "\n").compactMap { line in
                guard line.hasPrefix("\""), let end = line.range(of: "\" = \"") else { return nil }
                return String(line[line.index(after: line.startIndex)..<end.lowerBound])
            }
        }
        let english = try keys("en")

        XCTAssertEqual(try keys("de"), english, "both tables hold the same keys in the same order")
        for key in ["Leads", "Basses", "Keys", "Pads", "Chords", "Drums", "Effects", "Add Factory SID Instrument"] {
            XCTAssertTrue(english.contains(key), key)
        }
    }
}
