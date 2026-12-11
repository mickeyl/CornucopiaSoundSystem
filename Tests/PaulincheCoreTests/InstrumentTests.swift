import XCTest
@testable import PaulincheCore

final class InstrumentTests: XCTestCase {
    func testWavetableOscillatorUsesUnityLevelByDefault() {
        XCTAssertEqual(WavetableInstrument.defaultOscillatorHeadroom, 1)
    }

    func testAuditionRootNoteUsesSampleReferenceAndWavetableMiddleC() {
        let sampleRoot = Note(.fSharp, octave: 2)
        let sample = Instrument.sample(SampleInstrument(
            name: "Sample",
            metadata: SampleMetadata(frameCount: 1, sampleRate: 44_100, channelCount: 1),
            rootNote: sampleRoot
        ))
        let wavetable = Instrument.wavetable(WavetableInstrument(name: "Wave"))

        XCTAssertEqual(sample.auditionRootNote, sampleRoot)
        XCTAssertEqual(wavetable.auditionRootNote, Note(.c, octave: 4))
    }

    func testSampleFramesAreClampedWithoutChangingValidValues() {
        let sample = SampleInstrument(
            name: "Sample",
            metadata: SampleMetadata(frameCount: 6, sampleRate: 44_100, channelCount: 1),
            frames: [-2, -1, 0, 1, 2, .nan]
        )

        XCTAssertEqual(sample.frames, [-1, -1, 0, 1, 1, -1])
    }

    func testAlreadyClampedSampleFramesKeepTheirStorage() {
        let frames: [Float] = [-1, -0.25, 0, 0.25, 1]
        let sourceAddress = frames.withUnsafeBufferPointer(\.baseAddress)
        let sample = SampleInstrument(
            name: "Sample",
            metadata: SampleMetadata(frameCount: frames.count, sampleRate: 44_100, channelCount: 1),
            frames: frames
        )
        let storedAddress = sample.frames.withUnsafeBufferPointer(\.baseAddress)

        // Long rendered comparisons are wrapped in samples as they are;
        // copying their buffers here would double the memory they take.
        XCTAssertTrue(sourceAddress == storedAddress)
    }

    /// Documents from before 2026-07-21 may carry the removed `noise`
    /// oscillator; they must decode as `.custom` with their baked frames
    /// intact so old hybrid/percussion patches keep sounding identical.
    func testStoredNoiseWaveformDecodesAsCustomWithFramesIntact() throws {
        var legacy = WavetableInstrument(
            name: "Legacy Noise",
            waveform: .custom,
            frameCount: 2,
            frameSize: 16,
            frames: WavetableEditor.noiseBankFrames(frameCount: 2, frameSize: 16, seed: 5)
        )
        legacy.outputLevel = 0.62
        var json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(legacy)
        ) as! [String: Any]
        json["waveform"] = "noise"
        let data = try JSONSerialization.data(withJSONObject: json)

        let decoded = try JSONDecoder().decode(WavetableInstrument.self, from: data)

        XCTAssertEqual(decoded.waveform, .custom)
        XCTAssertEqual(decoded.frames, legacy.frames)
        XCTAssertEqual(decoded.outputLevel, 0.62)
    }
}
