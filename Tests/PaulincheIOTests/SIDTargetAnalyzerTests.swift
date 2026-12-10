import XCTest
import PaulincheCore
@testable import PaulincheIO

final class SIDTargetAnalyzerTests: XCTestCase {
    /// Worst player call of each song as `make parity` measured it in VICE
    /// 3.10 on 2026-12-10, over one pass and the 32 calls after it. Measure
    /// again and refit the estimator when the 6510 player changes. For a song
    /// with samples this is the player's own cost, without the interrupts of
    /// the sample voice that fell into the call.
    private static let measuredWorstCycles: [String: Int] = [
        "sid-parity-groove": 1_687,
        "sid-parity-hard-restart": 2_126,
        "sid-parity-modulation": 2_026,
        "sid-parity-note-release": 1_078,
        "sid-parity-pitch-effects": 2_720,
        "sid-parity-row-effects": 2_415,
        "sid-parity-sample-voice": 1_946,
        "sid-parity-transport": 1_636,
        "Pulse Runner": 2_195,
        "Glide Path": 2_621,
        "Ring Station": 2_397,
        "Digi Break": 2_430,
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
            let sampleVoice = report.findings.filter { finding in
                guard case .sampleVoiceLoad = finding else { return false }
                return true
            }
            XCTAssertEqual(sampleVoice.count, demo == .digiBreak ? 1 : 0, demo.rawValue)
            XCTAssertEqual(report.findings, [
                .callOverTarget(cycles: cost.worstCycles, target: 2_200, calls: cost.callsOverTarget),
            ] + sampleVoice, demo.rawValue)
            XCTAssertFalse(cost.isTruncated)
            XCTAssertGreaterThan(cost.callsOverTarget, 0)
        }
    }

    func testASongWithSamplesIsToldWhatTheSampleVoiceTakes() throws {
        let fixture = try XCTUnwrap(SIDPlayerParityFixtures.all().first { $0.id == "sid-parity-sample-voice" })
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: fixture.song).program)

        let report = SIDTargetAnalyzer.analyze(song: fixture.song)

        // The fastest note of the fixture lies two semitones above the root:
        // 53 of every 110 cycles go to the interrupt.
        let cost = try XCTUnwrap(report.callCost)
        guard case let .sampleVoiceLoad(percent, longest)? = report.findings.last else {
            return XCTFail("no sample voice finding in \(report.findings)")
        }
        XCTAssertEqual(percent, 48)
        XCTAssertGreaterThan(longest, cost.worstCycles)
        XCTAssertLessThan(longest, cost.worstCycles * 2)
        XCTAssertEqual(report.status, .passedWithNotes)

        let memory = try XCTUnwrap(report.memory)
        XCTAssertEqual(memory.playerBytes, SIDTargetAnalyzer.playerReservedBytes + SIDTargetAnalyzer.sampleVoiceReservedBytes)
        XCTAssertGreaterThan(memory.songDataBytes, program.samples.reduce(0) { $0 + $1.data.count })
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

        let rows = program.patterns.reduce(0) { $0 + $1.rowCount }
        XCTAssertGreaterThan(memory.songDataBytes, rows * 2, "every row of a pattern is an address")
        XCTAssertLessThan(memory.songDataBytes, rows * 16 * 2 / 3, "all tables together take less than the unpacked cells did")
        XCTAssertEqual(memory.usedBytes, SIDTargetAnalyzer.playerReservedBytes + memory.songDataBytes)
        XCTAssertEqual(memory.availableBytes, 0xc000)
    }

    func testASongTooLargeForTheMemoryIsBlocked() throws {
        var song = try BundledDemoProject.ringStation.loadSong()
        // Rows that all differ: a row that repeats is stored once.
        for index in 0..<14 {
            let id = 100 + index
            var pattern = Pattern(id: id, name: "Long", rowCount: 256, channelCount: SIDVoiceLayout.channelCount)
            for row in 0..<256 {
                let cell = PatternCell(
                    note: Note(midiNote: 36 + row % 48),
                    instrument: 0,
                    effect: EffectCommand(code: "0", argument: UInt8(1 + index * 6 + row / 48))
                )
                for voice in 0..<SIDVoiceLayout.chipVoiceCount { pattern.rows[row].cells[voice] = cell }
            }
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
