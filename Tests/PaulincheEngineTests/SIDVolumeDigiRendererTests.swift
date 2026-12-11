import XCTest
import PaulincheCore
@testable import PaulincheEngine

final class SIDVolumeDigiRendererTests: XCTestCase {
    func testPackedAuditionAgreesWithTheExistingSampleRuntime() throws {
        let profile = SIDTargetProfile.c64PAL
        let settings = SIDSongSettings(hardRestart: .off)
        let tone = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        let melodic = try XCTUnwrap(SIDReperformance.capture(notes: [], instruments: [tone], settings: settings, frames: 40))
        var writes: [SIDTimedWrite] = []
        for (frame, call) in melodic.calls.enumerated() {
            var cycle = frame * profile.cyclesPerPlayerCall
            for write in call {
                cycle += Int(write.delayCyclesBefore) + 10
                if write.register != 24 || cycle < 40_000 || cycle >= 70_000 {
                    writes.append(.init(cycle: cycle, register: write.register, value: write.value))
                }
            }
        }
        for index in 0..<240 {
            writes.append(.init(cycle: 40_000 + index * 123, register: 24, value: UInt8((index / 6) & 15)))
        }
        let extracted = try SIDVolumeDigiImport.record(writes: writes.sorted { $0.cycle < $1.cycle })
        let digi = try XCTUnwrap(extracted.digi)
        let captures = digi.auditionCaptures(sound: 0, settings: settings)
        let sample = digi.sounds[0].instrument
        var song = SIDReperformance.song(instruments: [], settings: settings)
        song.instruments = [.sample(sample)]
        song.speed = 1
        var pattern = Pattern(id: 0, rowCount: captures.fitted.calls.count, channelCount: 4)
        pattern.rows[SIDSoundAudition.leadCalls].cells[3] = PatternCell(note: sample.rootNote, instrument: 0)
        song.patterns = [pattern]
        song.orders = [OrderEntry(patternID: 0)]
        for model in [SIDChipModel.mos6581, .csg8580] {
            song.sidSettings.chipModel = model
            let normal = try SIDOfflineRenderer.render(song: song, sampleRate: 44_100, callLimit: captures.fitted.calls.count)
            let comparison = try SIDCaptureRenderer.render(captures.fitted, chipModel: model, sampleRate: 44_100)
            let lead = Int(Double(SIDSoundAudition.leadCalls * profile.cyclesPerPlayerCall) * 44_100 / Double(profile.clockHz))
            let count = min(normal.count, comparison.count)
            let difference = (lead..<count).reduce(0.0) { $0 + pow(Double(normal[$1] - comparison[$1]), 2) }
            XCTAssertLessThan(sqrt(difference / Double(count - lead)), 0.001)
            XCTAssertGreaterThan(comparison.dropFirst(lead).map(abs).max() ?? 0, 0.001)
        }
    }
}
