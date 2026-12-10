import Foundation

/// Samples for the SID demos' sample voice. Every one is computed here, at
/// the rate the voice stores samples at, so packing them only rounds them to
/// four bits.
enum SIDDemoSamples {
    static let rate = SIDSampleVoice.storageRate(clockHz: SIDTargetProfile.c64PAL.clockHz)

    private static func instrument(
        _ ids: inout DemoIDs,
        _ name: String,
        _ color: InstrumentColor,
        frames: [Double],
        root: Int = N.c(4),
        loop: SampleLoop? = nil,
        level: Double = 1
    ) -> SampleInstrument {
        let peak = frames.map(abs).max() ?? 1
        return SampleInstrument(
            id: ids.next(),
            name: name,
            color: color,
            metadata: SampleMetadata(frameCount: frames.count, sampleRate: rate, channelCount: 1),
            frames: frames.map { Float($0 / max(peak, 1e-9)) },
            rootNote: Note(midiNote: root) ?? Note(.c, octave: 4),
            outputLevel: level,
            loop: loop
        )
    }

    private static func frames(seconds: Double, _ value: (Double) -> Double) -> [Double] {
        (0..<Int(seconds * rate)).map { value(Double($0) / rate) }
    }

    /// The same noise on every run.
    private struct Noise {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 40) / Double(1 << 23) - 1
        }
    }

    /// A sine that falls from 170 Hz to 45 Hz under a short click.
    static func kick(_ ids: inout DemoIDs) -> SampleInstrument {
        var phase = 0.0
        let body = frames(seconds: 0.21) { time -> Double in
            let frequency = 45 + 125 * exp(-time / 0.035)
            phase += 2 * .pi * frequency / rate
            return sin(phase) * exp(-time / 0.075) + (time < 0.002 ? 0.6 : 0)
        }
        return instrument(&ids, "Digi Kick", .red, frames: body)
    }

    static func snare(_ ids: inout DemoIDs) -> SampleInstrument {
        var noise = Noise(state: 0x534E_4152)
        let body = frames(seconds: 0.17) { time -> Double in
            0.55 * sin(2 * .pi * 190 * time) * exp(-time / 0.03) + 0.9 * noise.next() * exp(-time / 0.05)
        }
        return instrument(&ids, "Digi Snare", .orange, frames: body, level: 0.9)
    }

    /// Noise with its low end taken out by differencing.
    static func hat(_ ids: inout DemoIDs) -> SampleInstrument {
        var noise = Noise(state: 0x4841_5421)
        var previous = 0.0
        let body = frames(seconds: 0.045) { time -> Double in
            let value = noise.next()
            defer { previous = value }
            return (value - previous) * exp(-time / 0.012)
        }
        return instrument(&ids, "Digi Hat", .amber, frames: body, level: 0.45)
    }

    /// A sung "ah": the harmonics of a low A under two formants. Five cycles
    /// in 364 values put the loop on 110 Hz, and an attack of the same
    /// length leads into it.
    static func choir(_ ids: inout DemoIDs) -> SampleInstrument {
        let loopLength = 364
        let cycles = 5.0
        func formant(_ frequency: Double) -> Double {
            exp(-pow((frequency - 650) / 260, 2)) + 0.6 * exp(-pow((frequency - 1_150) / 300, 2)) + 0.12
        }
        let fundamental = cycles * rate / Double(loopLength)
        let body = (0..<2 * loopLength).map { index -> Double in
            let position = Double(index) * cycles / Double(loopLength)
            let tone = (1...24).reduce(0.0) { sum, harmonic in
                let partial = Double(harmonic)
                return sum + formant(partial * fundamental) / partial.squareRoot() * sin(2 * .pi * partial * position + partial * 0.7)
            }
            return tone * min(1, Double(index) / Double(loopLength / 2))
        }
        return instrument(
            &ids, "Digi Choir", .violet,
            frames: body,
            root: N.a(2),
            loop: SampleLoop(startFrame: loopLength, endFrame: 2 * loopLength),
            level: 0.8
        )
    }
}
