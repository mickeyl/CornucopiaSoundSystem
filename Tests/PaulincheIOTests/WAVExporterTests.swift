import AVFoundation
import Foundation
import PaulincheCore
import XCTest
@testable import PaulincheIO

final class WAVExporterTests: XCTestCase {
    func testWritesReadableWAVFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }

        try WAVExporter.writeMonoFloatWAV(samples: [0, 0.5, -0.5, 1], sampleRate: 44_100, to: url)

        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.length, 4)
        XCTAssertEqual(file.processingFormat.channelCount, 1)
    }

    func testPCM16PreservesSIDIntegerSamplesExactly() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let samples: [Float] = [-1, -0.5, 0, 1.0 / 32768, 0.5, 32767.0 / 32768]
        try WAVExporter.writeMonoPCM16WAV(samples: samples, sampleRate: 44_100, to: url)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int, 16)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)))
        try file.read(into: buffer)
        let data = try XCTUnwrap(buffer.floatChannelData?[0])
        XCTAssertEqual(Array(UnsafeBufferPointer(start: data, count: samples.count)), samples)
    }

    func testWritesReadableStereoWAVFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }

        try WAVExporter.writeStereoFloatWAV(
            left: [0.25, 0.5, 0.75],
            right: [-0.25, -0.5, -0.75],
            sampleRate: 48_000,
            to: url
        )

        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.length, 3)
        XCTAssertEqual(file.processingFormat.channelCount, 2)
        XCTAssertEqual(file.processingFormat.sampleRate, 48_000)
    }

    func testWritesSampleInstrumentMetadataRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-export-\(UUID().uuidString)")
            .appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }

        let instrument = makeRoundTripInstrument(name: "Round Trip Bass")

        try WAVExporter.writeSampleInstrumentWAV(instrument, to: url)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.sampleRate, 22_050)

        let imported = try SampleImporter.importSampleInstrument(from: url)

        XCTAssertEqual(imported.name, instrument.name)
        XCTAssertEqual(imported.metadata.frameCount, instrument.frames.count)
        XCTAssertEqual(imported.metadata.sampleRate, 22_050)
        XCTAssertEqual(imported.frames, instrument.frames)
        XCTAssertEqual(imported.defaultVolume, instrument.defaultVolume)
        XCTAssertEqual(imported.finetune, instrument.finetune)
        XCTAssertEqual(imported.rootNote, instrument.rootNote)
        XCTAssertEqual(imported.fineTuneCents, instrument.fineTuneCents)
        XCTAssertEqual(imported.outputLevel, instrument.outputLevel)
        XCTAssertEqual(imported.startOffsetFrame, instrument.startOffsetFrame)
        XCTAssertEqual(imported.loop, instrument.loop)
        XCTAssertEqual(imported.volumeEnvelope, instrument.volumeEnvelope)
        XCTAssertEqual(imported.variance, instrument.variance)
    }

    func testExplicitImportNameDoesNotDropSampleInstrumentMetadata() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-export-\(UUID().uuidString)")
            .appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }

        let instrument = makeRoundTripInstrument(name: "Embedded Name")

        try WAVExporter.writeSampleInstrumentWAV(instrument, to: url)
        let imported = try SampleImporter.importSampleInstrument(from: url, name: "Dragged Name")

        XCTAssertEqual(imported.name, "Dragged Name")
        XCTAssertEqual(imported.metadata.frameCount, instrument.frames.count)
        XCTAssertEqual(imported.metadata.sampleRate, instrument.metadata.sampleRate)
        XCTAssertEqual(imported.frames, instrument.frames)
        XCTAssertEqual(imported.defaultVolume, instrument.defaultVolume)
        XCTAssertEqual(imported.finetune, instrument.finetune)
        XCTAssertEqual(imported.rootNote, instrument.rootNote)
        XCTAssertEqual(imported.fineTuneCents, instrument.fineTuneCents)
        XCTAssertEqual(imported.outputLevel, instrument.outputLevel)
        XCTAssertEqual(imported.startOffsetFrame, instrument.startOffsetFrame)
        XCTAssertEqual(imported.loop, instrument.loop)
        XCTAssertEqual(imported.volumeEnvelope, instrument.volumeEnvelope)
        XCTAssertEqual(imported.variance, instrument.variance)
    }

    private func makeRoundTripInstrument(name: String) -> SampleInstrument {
        let frames = (0..<256).map { frame in
            Float(sin(Double(frame) / 256.0 * Double.pi * 4.0) * 0.8)
        }
        return SampleInstrument(
            name: name,
            metadata: SampleMetadata(frameCount: frames.count, sampleRate: 22_050, channelCount: 1),
            frames: frames,
            source: SampleSource(kind: .created),
            defaultVolume: 42,
            finetune: -7,
            rootNote: Note(.fSharp, octave: 2),
            fineTuneCents: -31,
            outputLevel: 0.72,
            startOffsetFrame: 2,
            loop: SampleLoop(startFrame: 8, endFrame: 128),
            volumeEnvelope: SampleVolumeEnvelope(
                points: [
                    SampleVolumeEnvelopePoint(tick: 0, value: 12),
                    SampleVolumeEnvelopePoint(tick: 6, value: 48),
                ],
                sustainPoint: 1,
                loop: SampleVolumeEnvelopeLoop(startPoint: 0, endPoint: 1)
            ),
            variance: InstrumentVariance(pitchCents: 17, startOffsetFrames: 3, volumePercent: 9)
        )
    }
}
