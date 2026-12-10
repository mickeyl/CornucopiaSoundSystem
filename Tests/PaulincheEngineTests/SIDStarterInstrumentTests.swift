import XCTest
import PaulincheCore
@testable import PaulincheEngine

final class SIDStarterInstrumentTests: XCTestCase {
    /// Each starter instrument must make a sound on its own: a new project
    /// that plays nothing teaches nothing.
    func testEveryStarterInstrumentIsAudible() throws {
        let template = SIDProjectTemplate.song()
        for (index, instrument) in template.instruments.enumerated() {
            var song = template
            song.patterns[0].rows.removeLast(song.patterns[0].rows.count - 8)
            song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: index)

            let samples = try SIDOfflineRenderer.render(song: song, sampleRate: 44_100)
            let peak = samples.map { abs($0) }.max() ?? 0

            XCTAssertGreaterThan(peak, 0.03, "\(instrument.name) is silent")
        }
    }
}
