import PaulincheCore

/// What the C64 target check found out about a SID song before any export:
/// whether it compiles, what its most expensive player call costs and how much
/// memory it takes.
public struct SIDTargetReport: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case passed
        case passedWithNotes
        case blocked
    }

    /// The player calls of one run through the arrangement, estimated; see
    /// `SIDCallCostEstimator`.
    public struct CallCost: Equatable, Sendable {
        public var callCount: Int
        public var worstCycles: Int
        /// Where the most expensive call falls.
        public var worstOrder: Int
        public var worstPatternID: Int
        public var worstRow: Int
        public var meanCycles: Int
        public var callsOverTarget: Int
        public var targetCycles: Int
        public var limitCycles: Int
        public var toleranceCycles: Int
        /// The arrangement did not close a pass within the trace limit, so
        /// later calls are unknown.
        public var isTruncated: Bool
    }

    public struct Memory: Equatable, Sendable {
        public var playerBytes: Int
        public var songDataBytes: Int
        public var availableBytes: Int

        public var usedBytes: Int { playerBytes + songDataBytes }
    }

    public enum Finding: Equatable, Sendable {
        /// Even the low end of the estimate lies above the limit.
        case callOverLimit(cycles: Int, limit: Int)
        /// The limit lies within the estimate's tolerance.
        case callNearLimit(cycles: Int, limit: Int)
        case callOverTarget(cycles: Int, target: Int, calls: Int)
        case memoryExceeded(usedBytes: Int, availableBytes: Int)
        /// The interrupts of the sample voice take this share of the 6510 at
        /// the song's fastest sample note. A player call they fall into lasts
        /// longer by it; `longestCallCycles` is the longest such call. The
        /// budgets are about the player's own work and stay as they are.
        case sampleVoiceLoad(processorPercent: Int, longestCallCycles: Int)
        /// A voice asks for ring modulation or sync while the voice it takes
        /// them from has never played. Both follow that voice's oscillator
        /// and do nothing while it stands still. Channels count from 0.
        case modulationSourceSilent(channel: Int, sourceChannel: Int, patternID: Int, row: Int)

        public var isError: Bool {
            switch self {
                case .callOverLimit, .memoryExceeded: true
                case .callNearLimit, .callOverTarget, .sampleVoiceLoad, .modulationSourceSilent: false
            }
        }
    }

    public var issues: [SIDCompileIssue]
    /// Nil when the song does not compile.
    public var callCost: CallCost?
    public var memory: Memory?
    public var findings: [Finding]

    public var status: Status {
        if issues.contains(where: { $0.severity == .error }) || findings.contains(where: \.isError) { return .blocked }
        return issues.isEmpty && findings.isEmpty ? .passed : .passedWithNotes
    }
}
