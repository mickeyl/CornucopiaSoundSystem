import PaulincheCore

/// Renders a compiled SID program to mono samples through the same runtime
/// the realtime path uses.
public enum SIDOfflineRenderer {
    public enum RenderError: Error, CustomStringConvertible {
        case compilationFailed([SIDCompileIssue])
        case chipUnavailable(sampleRate: Double)

        public var description: String {
            switch self {
                case let .compilationFailed(issues):
                    "the song does not compile for the SID target: " + issues.map { "\($0.kind)" }.joined(separator: "; ")
                case let .chipUnavailable(sampleRate):
                    "the chip emulation cannot run at \(sampleRate) Hz"
            }
        }
    }

    /// Renders one run through the arrangement of a SID song with reSIDfp.
    /// A song that never ends its arrangement is cut at `callLimit` calls.
    public static func render(
        song: PaulincheSong,
        sampleRate: Double,
        callLimit: Int = SIDPlaybackReferencePlayer.defaultCallLimit
    ) throws -> [Float] {
        let compilation = SIDProgramCompiler.compile(song: song)
        guard let program = compilation.program else {
            throw RenderError.compilationFailed(compilation.errors)
        }
        guard let chip = ResidfpChip(model: program.chipModel, profile: program.profile, sampleRate: sampleRate) else {
            throw RenderError.chipUnavailable(sampleRate: sampleRate)
        }
        let calls = SIDPlaybackReferencePlayer.traceOnePass(program: program, callLimit: callLimit).calls.count
        return render(program: program, chip: chip, sampleRate: sampleRate, calls: calls)
    }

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
