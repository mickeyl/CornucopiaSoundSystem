import PaulincheCore

/// Renders captured register writes to mono samples: every write goes to
/// the chip at its distance from the one before, nothing is interpreted.
/// It is how a recorded tune and its imported instruments are heard side by
/// side.
public enum SIDCaptureRenderer {
    public static func render(
        _ capture: SIDRegisterCapture,
        chipModel: SIDChipModel,
        profile: SIDTargetProfile = .c64PAL,
        sampleRate: Double
    ) throws -> [Float] {
        guard let chip = ResidfpChip(model: chipModel, profile: profile, sampleRate: sampleRate) else {
            throw SIDPlaybackError.chipUnavailable(sampleRate: sampleRate)
        }
        return render(capture, chip: chip, profile: profile, sampleRate: sampleRate)
    }

    static func render<Chip: SIDChipEmulation>(
        _ capture: SIDRegisterCapture,
        chip: Chip,
        profile: SIDTargetProfile,
        sampleRate: Double
    ) -> [Float] {
        var chip = chip
        var samples: [Float] = []
        // The chip's resampler yields a little more than the calls nominally
        // last (about a sample in five calls); without room for it the last
        // append would double the buffer of a whole tune.
        samples.reserveCapacity(SIDOfflineRenderer.sampleCount(
            calls: capture.calls.count, profile: profile, sampleRate: sampleRate
        ) + capture.calls.count)
        let samplesPerCall = Int(Double(profile.cyclesPerPlayerCall) * sampleRate / Double(profile.clockHz)) + 16
        var scratch = [Int16](repeating: 0, count: samplesPerCall)
        func run(_ cycles: Int) {
            guard cycles > 0 else { return }
            let produced = scratch.withUnsafeMutableBufferPointer { chip.clock(cycles: cycles, into: $0) }
            for index in 0..<produced {
                samples.append(Float(scratch[index]) * sampleScale)
            }
        }
        for writes in capture.calls {
            var left = profile.cyclesPerPlayerCall
            for write in writes {
                // A write that the capture put past the end of its call
                // still happens, at the end.
                let wait = min(Int(write.delayCyclesBefore), left)
                run(wait)
                left -= wait
                chip.write(register: write.register, value: write.value)
            }
            run(left)
        }
        return samples
    }

    private static let sampleScale: Float = 1 / 32_768
}
