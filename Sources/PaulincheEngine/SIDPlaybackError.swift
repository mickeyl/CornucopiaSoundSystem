import PaulincheCore

/// Why a SID song cannot be played or rendered.
public enum SIDPlaybackError: Error, CustomStringConvertible {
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
