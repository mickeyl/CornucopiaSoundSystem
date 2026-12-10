import PaulincheCore

/// Renders a compiled SID program to mono samples through the same runtime
/// the realtime path uses.
public enum SIDOfflineRenderer {
    /// The number of samples `calls` player calls last at `sampleRate`.
    public static func sampleCount(calls: Int, profile: SIDTargetProfile, sampleRate: Double) -> Int {
        let cycles = Double(max(0, calls) * profile.cyclesPerPlayerCall)
        return Int((cycles * sampleRate / Double(profile.clockHz)).rounded())
    }

    public static func render<Chip: SIDChipEmulation>(
        program: SIDCompiledProgram,
        chip: Chip,
        sampleRate: Double,
        calls: Int
    ) -> [Float] {
        var runtime = SIDChipRuntime(program: program, chip: chip, sampleRate: sampleRate)
        let count = sampleCount(calls: calls, profile: program.profile, sampleRate: sampleRate)
        var samples = [Float](repeating: 0, count: count)
        for index in 0..<count {
            samples[index] = runtime.nextSample()
        }
        return samples
    }
}
