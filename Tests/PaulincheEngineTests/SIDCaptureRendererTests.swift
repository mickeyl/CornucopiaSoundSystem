import XCTest
import PaulincheCore
@testable import PaulincheEngine

final class SIDCaptureRendererTests: XCTestCase {
    private func capture(calls: Int, playsANote: Bool = true) -> SIDRegisterCapture {
        let lead = SIDProjectTemplate.starterInstruments()[0]
        let note = SIDReperformance.Note(frame: 2, voice: 0, instrument: 0, midiNote: 60, releaseFrame: 30)
        return SIDReperformance.capture(
            notes: playsANote ? [note] : [],
            instruments: [lead],
            settings: SIDSongSettings(),
            frames: calls
        )!
    }

    /// The swing inside a stretch too short for the chip's output level to
    /// drift in: setting the volume alone moves that level.
    private func swing(of samples: [Float]) -> Float {
        let stretch = samples[12_000..<12_400]
        return (stretch.max() ?? 0) - (stretch.min() ?? 0)
    }

    func testACaptureRendersToItsLengthAndSounds() throws {
        let sampleRate = 44_100.0
        let samples = try SIDCaptureRenderer.render(capture(calls: 50), chipModel: .mos6581, sampleRate: sampleRate)
        let silence = try SIDCaptureRenderer.render(
            capture(calls: 50, playsANote: false), chipModel: .mos6581, sampleRate: sampleRate
        )

        let expected = SIDOfflineRenderer.sampleCount(calls: 50, profile: .c64PAL, sampleRate: sampleRate)
        XCTAssertEqual(Double(samples.count), Double(expected), accuracy: 50)
        XCTAssertGreaterThan(swing(of: samples), 0.05)
        XCTAssertGreaterThan(swing(of: samples), swing(of: silence) * 10)
    }

    func testTheRenderIsTheSameEveryTime() throws {
        let first = try SIDCaptureRenderer.render(capture(calls: 20), chipModel: .csg8580, sampleRate: 48_000)
        let second = try SIDCaptureRenderer.render(capture(calls: 20), chipModel: .csg8580, sampleRate: 48_000)

        XCTAssertEqual(first, second)
    }
}
