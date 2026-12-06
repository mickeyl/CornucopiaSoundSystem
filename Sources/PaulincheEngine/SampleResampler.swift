import AVFoundation

/// High-quality offline sample-rate conversion for destructive instrument
/// edits (mono, Float32). Uses Apple's mastering SRC via `AVAudioConverter`;
/// a linear fallback keeps the operation total if converter setup ever fails
/// (it should not on a stock system).
public enum SampleResampler {
    public static func resample(_ frames: [Float], from sourceRate: Double, to targetRate: Double) -> [Float] {
        guard !frames.isEmpty, sourceRate > 0, targetRate > 0 else { return frames }
        guard abs(sourceRate - targetRate) > 0.001 else { return frames }

        guard let sourceFormat = AVAudioFormat(standardFormatWithSampleRate: sourceRate, channels: 1),
              let targetFormat = AVAudioFormat(standardFormatWithSampleRate: targetRate, channels: 1),
              let converter = AVAudioConverter(from: sourceFormat, to: targetFormat),
              let inputBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(frames.count)),
              let inputChannel = inputBuffer.floatChannelData?[0]
        else {
            return resampleLinear(frames, ratio: targetRate / sourceRate)
        }
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue

        frames.withUnsafeBufferPointer { buffer in
            inputChannel.update(from: buffer.baseAddress!, count: frames.count)
        }
        inputBuffer.frameLength = AVAudioFrameCount(frames.count)

        // AVAudioConverter calls the input block synchronously from inside
        // `convert(to:error:withInputFrom:)` on this thread, so the captured
        // state never crosses an isolation boundary despite the block being
        // declared `@Sendable` by the SDK.
        nonisolated(unsafe) var didFeedInput = false
        nonisolated(unsafe) let pendingInput = inputBuffer
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if didFeedInput {
                outStatus.pointee = .endOfStream
                return nil
            }
            didFeedInput = true
            outStatus.pointee = .haveData
            return pendingInput
        }

        var output: [Float] = []
        output.reserveCapacity(Int((Double(frames.count) * targetRate / sourceRate).rounded(.up)) + 64)
        while true {
            guard let chunk = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: 8_192) else { break }
            var conversionError: NSError?
            let status = converter.convert(to: chunk, error: &conversionError, withInputFrom: inputBlock)
            if status == .error || conversionError != nil {
                return resampleLinear(frames, ratio: targetRate / sourceRate)
            }
            if chunk.frameLength > 0, let channel = chunk.floatChannelData?[0] {
                output.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(chunk.frameLength)))
            }
            if status == .endOfStream {
                break
            }
            if status == .inputRanDry, chunk.frameLength == 0 {
                break
            }
        }
        return output.isEmpty ? resampleLinear(frames, ratio: targetRate / sourceRate) : output
    }

    private static func resampleLinear(_ frames: [Float], ratio: Double) -> [Float] {
        let targetCount = max(1, Int((Double(frames.count) * ratio).rounded()))
        guard frames.count > 1 else { return Array(repeating: frames.first ?? 0, count: targetCount) }
        return (0..<targetCount).map { index in
            let position = Double(index) / ratio
            let lower = min(frames.count - 1, Int(position))
            let upper = min(frames.count - 1, lower + 1)
            let fraction = Float(position - Double(lower))
            return frames[lower] + ((frames[upper] - frames[lower]) * fraction)
        }
    }
}
