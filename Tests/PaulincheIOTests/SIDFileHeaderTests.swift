import XCTest
import PaulincheCore
@testable import PaulincheIO

final class SIDFileHeaderTests: XCTestCase {
    private func word(_ data: Data, at offset: Int) -> Int {
        Int(data[offset]) << 8 | Int(data[offset + 1])
    }

    private func text(_ data: Data, at offset: Int) -> String {
        String(decoding: data[offset..<offset + 32].prefix { $0 != 0 }, as: UTF8.self)
    }

    func testOnlyExplicitNTSCSelectsTheNTSCRecordingClock() throws {
        var data = SIDFileHeader.data(info: .init(title: "Clock"), chipModel: .mos6581,
                                      initAddress: 0x1000, playAddress: 0x1003)
        for flag: UInt8 in [0, 4, 8, 12] {
            data[0x77] = 0x10 | flag
            XCTAssertEqual(try XCTUnwrap(SIDFileHeader.Contents(data: data)).usesNTSC, flag == 8)
        }
    }

    func testASongWithoutSamplesIsAPSIDCalledOnTheFrame() {
        let header = SIDFileHeader.data(
            info: SIDFileHeader.Info(title: "Pulse Runner", author: "Somebody", released: "2026 Somewhere"),
            chipModel: .mos6581, initAddress: 0x1000, playAddress: 0x1003
        )

        XCTAssertEqual(header.count, 0x7c)
        XCTAssertEqual(Array(header.prefix(4)), Array("PSID".utf8))
        XCTAssertEqual(word(header, at: 0x04), 2)
        XCTAssertEqual(word(header, at: 0x06), 0x7c)
        XCTAssertEqual(word(header, at: 0x08), 0, "the load address leads the data")
        XCTAssertEqual(word(header, at: 0x0a), 0x1000)
        XCTAssertEqual(word(header, at: 0x0c), 0x1003)
        XCTAssertEqual([word(header, at: 0x0e), word(header, at: 0x10)], [1, 1])
        XCTAssertEqual([word(header, at: 0x12), word(header, at: 0x14)], [0, 0], "frame speed")
        XCTAssertEqual(text(header, at: 0x16), "Pulse Runner")
        XCTAssertEqual(text(header, at: 0x36), "Somebody")
        XCTAssertEqual(text(header, at: 0x56), "2026 Somewhere")
        XCTAssertEqual(word(header, at: 0x76), 0x14, "PAL and 6581")
        XCTAssertEqual(Array(header.suffix(4)), [0, 0, 0, 0])
    }

    func testASongWithSamplesIsAnRSIDWithoutPlayAddress() {
        let header = SIDFileHeader.data(
            info: SIDFileHeader.Info(title: "Digi"), chipModel: .csg8580, initAddress: 0x0fa0, playAddress: nil
        )

        XCTAssertEqual(Array(header.prefix(4)), Array("RSID".utf8))
        XCTAssertEqual(word(header, at: 0x0a), 0x0fa0)
        XCTAssertEqual(word(header, at: 0x0c), 0)
        XCTAssertEqual(word(header, at: 0x76), 0x24, "PAL and 8580")
        XCTAssertEqual(text(header, at: 0x36), "<?>")
    }

    func testATextFieldIsLatin1CutToItsLength() {
        XCTAssertEqual(Array(SIDFileHeader.field("Größe")), [0x47, 0x72, 0xf6, 0xdf, 0x65] + [UInt8](repeating: 0, count: 27))
        XCTAssertEqual(Array(SIDFileHeader.field("日本")), [0x3f, 0x3f] + [UInt8](repeating: 0, count: 30))
        XCTAssertEqual(SIDFileHeader.field(String(repeating: "x", count: 40)), Data(repeating: 0x78, count: 32))
        XCTAssertEqual(Array(SIDFileHeader.field("  ").prefix(3)), Array("<?>".utf8))
    }

    func testAnExportCarriesTheHeaderOfItsSong() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("paulinche-sid-file-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for (demo, kind, initAddress) in [(BundledDemoProject.pulseRunner, "PSID", 0x1000), (.digiBreak, "RSID", 0x0fa0)] {
            let url = directory.appendingPathComponent("\(kind).sid-test")
            let manifest = try SIDTestProjectExporter.export(song: try demo.loadSong(), to: url)
            let header = try Data(contentsOf: url.appendingPathComponent(SIDTestProjectExporter.sidFileHeaderName))

            XCTAssertEqual(manifest.sidFileKind, kind)
            XCTAssertEqual(Array(header.prefix(4)), Array(kind.utf8))
            XCTAssertEqual(word(header, at: 0x0a), initAddress)
            XCTAssertTrue(text(header, at: 0x16).hasPrefix(demo.rawValue))
            let makefile = try String(contentsOf: url.appendingPathComponent("Makefile"), encoding: .utf8)
            XCTAssertTrue(makefile.contains("-D SIDFILE_INIT=\(0x0fa0)"))
            for name in ["sidfile.asm", "check-sid-file.py"] {
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path), name)
            }
        }
    }
}

extension SIDFileHeaderTests {
    func testAWrittenHeaderReadsBackWithItsFields() throws {
        let info = SIDFileHeader.Info(title: "Pulse Runner", author: "Somebody", released: "2026 Nobody")
        let data = SIDFileHeader.data(info: info, chipModel: .csg8580, initAddress: 0x1000, playAddress: 0x1003)

        let contents = try XCTUnwrap(SIDFileHeader.Contents(data: data + Data([0x00, 0x10, 0x60])))

        XCTAssertFalse(contents.isRSID)
        XCTAssertEqual(contents.version, 2)
        XCTAssertEqual(contents.songCount, 1)
        XCTAssertEqual(contents.startSong, 1)
        XCTAssertEqual(contents.info, info)
        XCTAssertEqual(contents.chipModel, .csg8580)
        XCTAssertFalse(contents.usesMoreThanOneChip)
    }

    func testAHeaderWithASecondChipAddressSaysSo() throws {
        var data = SIDFileHeader.data(
            info: SIDFileHeader.Info(title: "Two"), chipModel: .mos6581, initAddress: 0x1000, playAddress: nil
        )
        data[5] = 3
        data[0x7a] = 0x42

        let contents = try XCTUnwrap(SIDFileHeader.Contents(data: data))

        XCTAssertTrue(contents.isRSID)
        XCTAssertTrue(contents.usesMoreThanOneChip)
    }

    func testOtherDataIsNoSIDFile() {
        XCTAssertNil(SIDFileHeader.Contents(data: Data("M.K. is not a SID file, and neither is this text of some length that goes on and on and on for more than a header".utf8)))
        XCTAssertNil(SIDFileHeader.Contents(data: Data()))
    }

    func testTheEmulatorDumpBecomesTimedWrites() {
        let writes = SIDTuneRecorder.writes(inDump: "342 24 15\n181 4 0\n4 11 65\n\nnot a line\n")

        XCTAssertEqual(writes, [
            SIDTimedWrite(cycle: 342, register: 24, value: 15),
            SIDTimedWrite(cycle: 523, register: 4, value: 0),
            SIDTimedWrite(cycle: 527, register: 11, value: 65),
        ])
    }
}
