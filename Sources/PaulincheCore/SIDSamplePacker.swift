import Foundation

/// Turns a sample instrument into what the sample voice plays: 4-bit values
/// at the voice's storage rate, two per byte, the first in the high nibble.
///
/// The values go into the chip's volume register, which also scales the three
/// chip voices and whose steps are what is heard. So a sample does not swing
/// around half volume: it hangs from the song's master volume, as far down as
/// its own peak needs, and a sample that plays once climbs back to the master
/// volume over its last values instead of jumping there when it ends.
public enum SIDSamplePacker {
    public struct Packed: Equatable, Sendable {
        public var data: [UInt8]
        /// Byte the stream continues at after the last one; nil plays once.
        public var loopStartByte: Int?
    }

    /// Zero crossings of the resampling filter on either side of a value.
    private static let filterHalfWidth = 12
    /// Values over which a sample that plays once returns to rest.
    private static let tailValues = 256

    public static func pack(_ sample: SampleInstrument, clockHz: Int, masterVolume: Int) -> Packed {
        let source = Source(sample)
        let top = Double(min(max(0, masterVolume), 15))
        guard source.count > 0 else {
            let rest = UInt8(top)
            return Packed(data: [rest << 4 | rest], loopStartByte: nil)
        }

        let tuning = Double(sample.finetune) / 128 + Double(sample.fineTuneCents) / 100
        let sourceRate = (sample.source?.kind == .importedXM ? 8_363 : sample.metadata.sampleRate) * pow(2, tuning / 12)
        let step = max(sourceRate, 1) / SIDSampleVoice.storageRate(clockHz: clockHz)

        var count = max(2, Int(Double(source.count) / step))
        var loopStart: Int?
        if let sourceLoopStart = source.loopStart {
            // The loop wraps at a byte, so it starts on an even value and is
            // an even number of values long. Its length sets its pitch and
            // keeps as close to the source's as that allows.
            let start = Int((Double(sourceLoopStart) / step).rounded()) & ~1
            let length = Int((Double(source.count - sourceLoopStart) / step / 2).rounded()) * 2
            count = start + max(2, length)
            loopStart = start
        } else {
            count += count & 1
        }

        let gain = sample.outputLevel * Double(sample.defaultVolume) / 64
        let levels = (0..<count).map { index in
            min(max(-1, source.value(at: Double(index) * step, step: step, halfWidth: filterHalfWidth) * gain), 1)
        }
        let rest = 1 - 0.5 * max(0, levels.max() ?? 0)
        let tail = loopStart == nil ? min(count / 4, tailValues) : 0
        let values = levels.enumerated().map { index, level -> UInt8 in
            if sample.preservesSIDVolume {
                // Already a volume waveform: retain DC, full excursion and attack.
                // User gain reduces the excursion from the resting master level.
                let volume = 1 - gain * 0.5 + level * 0.5
                return UInt8(min(max(0, (volume * top).rounded()), top))
            }
            // Over the tail the register climbs to the master volume and
            // the sample fades, so its last value is the one the frame
            // player writes next.
            let intoTail = tail > 0 ? max(0, Double(index - (count - tail) + 1) / Double(tail)) : 0
            let bias = rest + (1 - rest) * intoTail
            return UInt8(min(max(0, ((bias + 0.5 * level * (1 - intoTail)) * top).rounded()), top))
        }
        let data = stride(from: 0, to: count, by: 2).map { values[$0] << 4 | values[$0 + 1] }
        return Packed(data: data, loopStartByte: loopStart.map { $0 / 2 })
    }

    /// The frames a sample plays, read at fractional positions through a
    /// windowed sinc that also removes what the storage rate cannot hold.
    private struct Source {
        let frames: ArraySlice<Float>
        /// Offset into `frames` a looping sample continues at.
        let loopStart: Int?

        var count: Int { frames.count }

        init(_ sample: SampleInstrument) {
            let range = sample.activeFrameRange
            guard let loop = sample.loop, !range.isEmpty else {
                frames = sample.frames[range]
                loopStart = nil
                return
            }
            let start = min(max(range.lowerBound, loop.startFrame), range.upperBound - 1)
            let end = min(max(start + 1, loop.endFrame), range.upperBound)
            frames = sample.frames[range.lowerBound..<end]
            loopStart = start - range.lowerBound
        }

        func frame(at index: Int) -> Double {
            guard index >= 0 else { return 0 }
            guard index >= count else { return Double(frames[frames.startIndex + index]) }
            guard let loopStart else { return 0 }
            return Double(frames[frames.startIndex + loopStart + (index - loopStart) % (count - loopStart)])
        }

        func value(at position: Double, step: Double, halfWidth: Int) -> Double {
            // Reading slower than the source needs no filter beyond the
            // interpolation; reading faster folds `step` frames into a value.
            let stretch = max(1, step)
            let reach = Double(halfWidth) * stretch
            let first = Int((position - reach).rounded(.up))
            let last = Int((position + reach).rounded(.down))
            guard first <= last else { return 0 }
            var sum = 0.0
            for index in first...last {
                let distance = (Double(index) - position) / stretch
                let window = 0.5 + 0.5 * cos(.pi * distance / Double(halfWidth))
                let sinc = distance == 0 ? 1 : sin(.pi * distance) / (.pi * distance)
                sum += frame(at: index) * sinc * window
            }
            return sum / stretch
        }
    }
}
