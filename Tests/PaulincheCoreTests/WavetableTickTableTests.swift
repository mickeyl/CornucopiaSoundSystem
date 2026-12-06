import XCTest
@testable import PaulincheCore

final class WavetableTickTableTests: XCTestCase {
    private func table() -> WavetableTickTable {
        WavetableTickTable(
            entries: [
                .init(frame: 1, periodScale: 256, volume: 64),
                .init(frame: 0, periodScale: 203, volume: 48),
                .init(frame: 2, periodScale: 171, volume: 40),
                .init(frame: 2, periodScale: 256, volume: 40),
            ],
            loopStart: 1)
    }

    private func instrument(_ table: WavetableTickTable?) -> WavetableInstrument {
        WavetableInstrument(
            name: "Table", waveform: .custom, frameCount: 3, frameSize: 32,
            frames: (0..<96).map { Float($0 % 32 < 16 ? 0.5 : -0.5) * Float($0 / 32 + 1) / 3 },
            synthProgram: WavetableSynthProgram(tickTable: table))
    }

    func testEntriesClampToWhatThePlayerAddresses() {
        let entry = WavetableTickTable.Entry(frame: -3, periodScale: 5, volume: 99)
        XCTAssertEqual(entry.frame, 0)
        XCTAssertEqual(entry.periodScale, 16)
        XCTAssertEqual(entry.volume, 64)
        XCTAssertEqual(WavetableTickTable.Entry(frame: 1, periodScale: 9_000, volume: -1).periodScale, 4_096)

        let long = WavetableTickTable(entries: Array(repeating: .init(frame: 0), count: 5_000), loopStart: 4_500)
        XCTAssertEqual(long.entries.count, WavetableTickTable.maxEntries)
        XCTAssertNil(long.loopStart, "a loop start past the kept entries holds the last one")
        XCTAssertEqual(WavetableTickTable(entries: []).entries, [.init(frame: 0)])
    }

    func testTheTableIsTheInstrumentsMacro() {
        let wave = instrument(table())
        let macro = WavetableMacroCompiler.compile(wave)
        XCTAssertEqual(macro.entries.map(\.frameIndex), [1, 0, 2, 2])
        XCTAssertEqual(macro.entries.map(\.periodScale), [256, 203, 171, 256])
        XCTAssertEqual(macro.entries.map(\.volumeScale), [64, 48, 40, 40])
        XCTAssertEqual(macro.loopStart, 1)
        XCTAssertEqual(macro.ticksPerEntry, 1)
        XCTAssertTrue(macro.isNoteLocked)
        // Ticks past the end loop over entries 1...3, also for an anchored
        // voice: the table runs on the note's clock.
        XCTAssertEqual((0..<8).map { macro.entry(atTick: $0).frameIndex }, [1, 0, 2, 2, 0, 2, 2, 0])
        XCTAssertEqual(macro.entry(atTick: 4, anchorTick: 5), macro.entry(atTick: 4))

        XCTAssertTrue(WavetableMacroCompiler.hasChipModulation(wave))
        XCTAssertEqual(WavetableMacroCompiler.sequenceEntryCount(for: wave), 4)

        let held = WavetableMacroCompiler.compile(instrument(WavetableTickTable(entries: table().entries)))
        XCTAssertEqual(held.loopStart, 3, "without a loop the last entry holds")
    }

    func testTheTableOverridesTheOtherSettings() {
        var wave = instrument(table())
        wave.synthProgram.vibrato = WavetablePitchModulation(isEnabled: true, beatSyncPeriod: 1)
        wave.synthProgram.stepSequence = InstrumentStepSequence(
            isEnabled: true, ticksPerStep: 1, steps: [.init(id: 0, pitch: 12, volume: 10)])
        XCTAssertEqual(WavetableMacroCompiler.compile(wave).entries.map(\.periodScale), [256, 203, 171, 256])
        XCTAssertFalse(wave.hasBeatSyncedRates, "no rate of the other settings applies")

        wave.synthProgram.tickTable = nil
        XCTAssertTrue(wave.hasBeatSyncedRates)
    }

    func testTablesSurviveTheProjectCodec() throws {
        let wave = instrument(table())
        let decoded = try JSONDecoder().decode(WavetableInstrument.self, from: JSONEncoder().encode(wave))
        XCTAssertEqual(decoded.synthProgram.tickTable, table())
        XCTAssertEqual(decoded, wave)

        let plain = instrument(nil)
        let json = String(decoding: try JSONEncoder().encode(plain.synthProgram), as: UTF8.self)
        XCTAssertFalse(json.contains("tickTable"), "programs without a table store nothing new")
    }

    func testMismatchedLanesAreRejected() {
        let json = #"{"frames":[0,1],"periodScales":[256],"volumes":[64,64]}"#
        XCTAssertThrowsError(try JSONDecoder().decode(WavetableTickTable.self, from: Data(json.utf8)))
    }
}
