import AVFoundation
import Foundation
import PaulincheCore

public enum WAVExporter {
    public enum ExportError: Error, Equatable {
        case bufferAllocationFailed
        case invalidWAVContainer
    }

    public static func writeMonoFloatWAV(samples: [Float], sampleRate: Double, to url: URL) throws {
        try writeMonoFloatWAV(samples: samples, sampleRate: sampleRate, to: url, metadataChunks: [])
    }

    /// Compact listening artifacts. The SID emulator already returns 16-bit PCM.
    public static func writeMonoPCM16WAV(samples: [Float], sampleRate: Double, to url: URL) throws {
        try writeMonoFloatWAV(samples: samples, sampleRate: sampleRate, to: url, metadataChunks: [], bitDepth: 16)
    }

    public static func writeStereoFloatWAV(
        left: [Float],
        right: [Float],
        sampleRate: Double,
        to url: URL
    ) throws {
        let frameCount = min(left.count, right.count)
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 2,
            interleaved: false
        )!
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(frameCount)
        ) else {
            throw ExportError.bufferAllocationFailed
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        if let output = buffer.floatChannelData {
            for index in 0..<frameCount {
                output[0][index] = min(1, max(-1, left[index]))
                output[1][index] = min(1, max(-1, right[index]))
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    public static func writeSampleInstrumentWAV(_ instrument: SampleInstrument, to url: URL) throws {
        let sampleRate = instrument.metadata.sampleRate > 0 ? instrument.metadata.sampleRate : 44_100
        let metadataChunks = [
            RIFFChunkPayload(id: "smpl", data: Self.smplChunkData(for: instrument, sampleRate: sampleRate)),
            RIFFChunkPayload(id: "plnc", data: try PaulincheWAVSampleMetadata(instrument: instrument).encodedChunkData()),
        ]
        try writeMonoFloatWAV(samples: instrument.frames, sampleRate: sampleRate, to: url, metadataChunks: metadataChunks)
    }

    private static func writeMonoFloatWAV(samples: [Float], sampleRate: Double, to url: URL, metadataChunks: [RIFFChunkPayload], bitDepth: Int = 32) throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
            throw ExportError.bufferAllocationFailed
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        if let output = buffer.floatChannelData?[0] {
            for (index, sample) in samples.enumerated() {
                output[index] = min(1, max(-1, sample))
            }
        }
        do {
            var settings = format.settings
            if bitDepth == 16 {
                settings[AVLinearPCMBitDepthKey] = 16
                settings[AVLinearPCMIsFloatKey] = false
            }
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        if !metadataChunks.isEmpty {
            try appendMetadataChunks(metadataChunks, to: url)
        }
    }

    private static func appendMetadataChunks(_ chunks: [RIFFChunkPayload], to url: URL) throws {
        var data = try Data(contentsOf: url)
        guard data.count >= 12,
              data.fourCC(at: 0) == "RIFF",
              data.fourCC(at: 8) == "WAVE"
        else { throw ExportError.invalidWAVContainer }

        for chunk in chunks {
            data.appendChunk(id: chunk.id, data: chunk.data)
        }

        guard data.count - 8 <= Int(UInt32.max) else { throw ExportError.invalidWAVContainer }
        data.replaceSubrange(4..<8, with: UInt32(data.count - 8).littleEndianBytes)
        try data.write(to: url, options: .atomic)
    }

    private static func smplChunkData(for instrument: SampleInstrument, sampleRate: Double) -> Data {
        let sanitizedLoop = instrument.loop?.normalized(frameCount: instrument.frames.count)
        let encodedPitch = encodedSMPLPitch(rootNote: instrument.rootNote, fineTuneCents: instrument.fineTuneCents)

        var data = Data()
        data.appendUInt32LE(0)
        data.appendUInt32LE(0)
        data.appendUInt32LE(samplePeriodNanoseconds(sampleRate: sampleRate))
        data.appendUInt32LE(UInt32(encodedPitch.unityNote))
        data.appendUInt32LE(encodedPitch.pitchFraction)
        data.appendUInt32LE(0)
        data.appendUInt32LE(0)
        data.appendUInt32LE(sanitizedLoop == nil ? 0 : 1)
        data.appendUInt32LE(0)

        if let loop = sanitizedLoop {
            data.appendUInt32LE(0)
            data.appendUInt32LE(0)
            data.appendUInt32LE(UInt32(clamping: loop.startFrame))
            data.appendUInt32LE(UInt32(clamping: max(loop.startFrame, loop.endFrame - 1)))
            data.appendUInt32LE(0)
            data.appendUInt32LE(0)
        }

        return data
    }

    private static func samplePeriodNanoseconds(sampleRate: Double) -> UInt32 {
        guard sampleRate > 0 else { return 0 }
        return UInt32(clamping: Int((1_000_000_000 / sampleRate).rounded()))
    }

    private static func encodedSMPLPitch(rootNote: Note, fineTuneCents: Int) -> (unityNote: Int, pitchFraction: UInt32) {
        let midiNote = min(127, max(0, rootNote.midiNote))
        let cents = min(100, max(-100, fineTuneCents))
        if cents < 0, midiNote > 0 {
            return (midiNote - 1, midiPitchFraction(cents: cents + 100))
        }
        return (midiNote, midiPitchFraction(cents: max(0, cents)))
    }

    private static func midiPitchFraction(cents: Int) -> UInt32 {
        let normalized = min(100, max(0, cents))
        if normalized >= 100 {
            return UInt32.max
        }
        return UInt32((Double(normalized) / 100.0 * 4_294_967_296.0).rounded(.down))
    }
}

private struct RIFFChunkPayload {
    var id: String
    var data: Data
}

struct PaulincheWAVSampleMetadata: Codable, Equatable {
    var format: String
    var version: Int
    var name: String
    var defaultVolume: UInt8
    var finetune: Int
    var rootNote: Note
    var fineTuneCents: Int
    var outputLevel: Double
    var startOffsetFrame: Int
    var loop: SampleLoop?
    var volumeEnvelope: SampleVolumeEnvelope?
    var variance: InstrumentVariance

    init(instrument: SampleInstrument) {
        self.format = "media.vanille.paulinche.sample-instrument"
        self.version = 1
        self.name = instrument.name
        self.defaultVolume = instrument.defaultVolume
        self.finetune = instrument.finetune
        self.rootNote = instrument.rootNote
        self.fineTuneCents = instrument.fineTuneCents
        self.outputLevel = instrument.outputLevel
        self.startOffsetFrame = instrument.startOffsetFrame
        self.loop = instrument.loop?.normalized(frameCount: instrument.frames.count)
        self.volumeEnvelope = instrument.volumeEnvelope
        self.variance = instrument.variance
    }

    init?(chunkData: Data) {
        guard let metadata = try? JSONDecoder().decode(Self.self, from: chunkData),
              metadata.format == "media.vanille.paulinche.sample-instrument",
              metadata.version == 1
        else { return nil }
        self = metadata
    }

    func encodedChunkData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    func applying(to imported: SampleInstrument, explicitName: String?) -> SampleInstrument {
        SampleInstrument(
            name: explicitName ?? name,
            metadata: imported.metadata,
            frames: imported.frames,
            source: SampleSource(kind: .file),
            defaultVolume: defaultVolume,
            finetune: finetune,
            rootNote: rootNote,
            fineTuneCents: fineTuneCents,
            outputLevel: outputLevel,
            startOffsetFrame: startOffsetFrame,
            loop: loop?.normalized(frameCount: imported.frames.count),
            volumeEnvelope: volumeEnvelope,
            variance: variance
        )
    }
}

private extension SampleLoop {
    func normalized(frameCount: Int) -> SampleLoop? {
        guard frameCount > 1 else { return nil }
        let start = min(max(0, startFrame), frameCount - 1)
        let end = min(max(start + 1, endFrame), frameCount)
        guard end > start else { return nil }
        return SampleLoop(startFrame: start, endFrame: end)
    }
}

private extension Data {
    mutating func appendASCII(_ string: String) {
        append(contentsOf: string.utf8)
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        append(contentsOf: value.littleEndianBytes)
    }

    mutating func appendChunk(id: String, data: Data) {
        appendASCII(String(id.prefix(4)).padding(toLength: 4, withPad: " ", startingAt: 0))
        appendUInt32LE(UInt32(data.count))
        append(data)
        if data.count % 2 != 0 {
            append(0)
        }
    }

    func fourCC(at offset: Int) -> String? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        return String(bytes: self[offset..<(offset + 4)], encoding: .ascii)
    }
}

private extension UInt32 {
    var littleEndianBytes: [UInt8] {
        [
            UInt8(self & 0xff),
            UInt8((self >> 8) & 0xff),
            UInt8((self >> 16) & 0xff),
            UInt8((self >> 24) & 0xff),
        ]
    }
}
