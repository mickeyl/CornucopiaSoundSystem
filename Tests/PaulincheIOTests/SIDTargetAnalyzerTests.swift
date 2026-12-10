import XCTest
import PaulincheCore
@testable import PaulincheIO

final class SIDTargetAnalyzerTests: XCTestCase {
    /// Worst player call of each song as `make parity` measured it in VICE
    /// 3.10 on 2026-12-10, over one pass and the 32 calls after it. Measure
    /// again and refit the estimator when the 6510 player changes.
    private static let measuredWorstCycles: [String: Int] = [
        "sid-parity-groove": 1_562,
        "sid-parity-hard-restart": 2_173,
        "sid-parity-modulation": 2_103,
        "sid-parity-note-release": 1_156,
        "sid-parity-pitch-effects": 2_764,
        "sid-parity-row-effects": 2_474,
        "sid-parity-transport": 1_630,
        "Pulse Runner": 2_251,
        "Glide Path": 2_716,
        "Ring Station": 2_431,
    ]

    private func estimatedWorstCycles(of song: PaulincheSong) throws -> Int {
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)
        let onePass = SIDPlaybackReferencePlayer.traceOnePass(program: program)
        let trace = SIDPlaybackReferencePlayer.trace(
            program: program, calls: onePass.calls.count + SIDTestProjectExporter.callsBeyondFirstPass
        )
        return try XCTUnwrap(SIDCallCostEstimator.estimate(program: program, trace: trace).max())
    }

    func testTheEstimateOfTheWorstCallLiesWithinItsToleranceOfTheMeasurement() throws {
        var songs = Dictionary(uniqueKeysWithValues: SIDPlayerParityFixtures.all().map { ($0.id, $0.song) })
        for demo in BundledDemoProject.projects(for: .commodoreSID) {
            songs[demo.rawValue] = try demo.loadSong()
        }
        XCTAssertEqual(Set(songs.keys), Set(Self.measuredWorstCycles.keys), "every fixture needs a measurement")

        for (name, measured) in Self.measuredWorstCycles {
            let estimated = try estimatedWorstCycles(of: try XCTUnwrap(songs[name]))
            XCTAssertLessThanOrEqual(abs(estimated - measured), SIDCallCostEstimator.tolerance, "\(name): estimated \(estimated), measured \(measured)")
        }
    }

    func testDemoSongsPassWithANoteAboutCallsOverTheTarget() throws {
        for demo in BundledDemoProject.projects(for: .commodoreSID) {
            let report = SIDTargetAnalyzer.analyze(song: try demo.loadSong())
            let cost = try XCTUnwrap(report.callCost, demo.rawValue)

            XCTAssertEqual(report.status, .passedWithNotes, demo.rawValue)
            XCTAssertEqual(report.findings, [
                .callOverTarget(cycles: cost.worstCycles, target: 2_200, calls: cost.callsOverTarget),
            ], demo.rawValue)
            XCTAssertFalse(cost.isTruncated)
            XCTAssertGreaterThan(cost.callsOverTarget, 0)
        }
    }

    func testASongThatDoesNotCompileIsBlockedWithoutAnEstimate() throws {
        var song = try BundledDemoProject.pulseRunner.loadSong()
        song.patterns[0].rows[0].cells[0].effect = EffectCommand(code: "C", argument: 0x20)

        let report = SIDTargetAnalyzer.analyze(song: song)

        XCTAssertEqual(report.status, .blocked)
        XCTAssertNil(report.callCost)
        XCTAssertNil(report.memory)
        XCTAssertTrue(report.issues.contains { $0.severity == .error })
    }

    func testMemoryAddsThePlayerReserveToTheBytesOfTheDataTables() throws {
        let song = try BundledDemoProject.ringStation.loadSong()
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)
        let memory = try XCTUnwrap(SIDTargetAnalyzer.analyze(song: song).memory)

        let cells = program.patterns.reduce(0) { $0 + $1.cells.count }
        XCTAssertGreaterThan(memory.songDataBytes, cells * 4)
        XCTAssertLessThan(memory.songDataBytes, cells * 4 + 1_500, "tables and instruments are small next to the patterns")
        XCTAssertEqual(memory.usedBytes, SIDTargetAnalyzer.playerReservedBytes + memory.songDataBytes)
        XCTAssertEqual(memory.availableBytes, 0xc000)
    }

    func testASongTooLargeForTheMemoryIsBlocked() throws {
        var song = try BundledDemoProject.ringStation.loadSong()
        let source = song.patterns[1]
        for id in 100..<112 {
            var pattern = Pattern(id: id, name: "Long", rowCount: 256, channelCount: SIDVoiceLayout.channelCount)
            for row in 0..<source.rows.count { pattern.rows[row] = source.rows[row] }
            song.patterns.append(pattern)
            song.orders.append(OrderEntry(patternID: id))
        }

        let report = SIDTargetAnalyzer.analyze(song: song)

        XCTAssertEqual(report.status, .blocked)
        XCTAssertTrue(report.findings.contains {
            if case .memoryExceeded = $0 { true } else { false }
        })
    }
}
