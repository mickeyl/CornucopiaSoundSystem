import PaulincheCore

/// The C64 target check: compiles a SID song, estimates its player calls from
/// the reference trace and adds up its memory.
public enum SIDTargetAnalyzer {
    /// Memory kept free for the player's code and state. `SIDPlayer.asm`
    /// refuses to assemble when it outgrows this.
    public static let playerReservedBytes = 0x0a00
    /// The player loads at `$1000` and everything must end below the I/O area
    /// at `$d000`; `SIDStandalone.asm` checks the same bound.
    public static let availableBytes = 0xd000 - 0x1000

    public static func analyze(song: PaulincheSong, profile: SIDTargetProfile = .c64PAL) -> SIDTargetReport {
        let compilation = SIDProgramCompiler.compile(song: song, profile: profile)
        guard let program = compilation.program else {
            return SIDTargetReport(issues: compilation.issues, callCost: nil, memory: nil, findings: [])
        }
        let callCost = callCost(of: program, profile: profile)
        let memory = SIDTargetReport.Memory(
            playerBytes: playerReservedBytes,
            songDataBytes: SIDSongDataWriter.write(program, title: song.title).dataByteCount,
            availableBytes: availableBytes
        )

        var findings: [SIDTargetReport.Finding] = []
        if let callCost {
            if callCost.worstCycles - callCost.toleranceCycles > callCost.limitCycles {
                findings.append(.callOverLimit(cycles: callCost.worstCycles, limit: callCost.limitCycles))
            } else if callCost.worstCycles + callCost.toleranceCycles > callCost.limitCycles {
                findings.append(.callNearLimit(cycles: callCost.worstCycles, limit: callCost.limitCycles))
            } else if callCost.worstCycles > callCost.targetCycles {
                findings.append(.callOverTarget(
                    cycles: callCost.worstCycles, target: callCost.targetCycles, calls: callCost.callsOverTarget
                ))
            }
        }
        if memory.usedBytes > memory.availableBytes {
            findings.append(.memoryExceeded(usedBytes: memory.usedBytes, availableBytes: memory.availableBytes))
        }
        return SIDTargetReport(issues: compilation.issues, callCost: callCost, memory: memory, findings: findings)
    }

    private static func callCost(of program: SIDCompiledProgram, profile: SIDTargetProfile) -> SIDTargetReport.CallCost? {
        let limit = SIDPlaybackReferencePlayer.defaultCallLimit
        let trace = SIDPlaybackReferencePlayer.traceOnePass(program: program, callLimit: limit)
        let cycles = SIDCallCostEstimator.estimate(program: program, trace: trace)
        guard let worst = cycles.indices.max(by: { cycles[$0] < cycles[$1] }) else { return nil }
        let transport = trace.calls[worst].transport
        return SIDTargetReport.CallCost(
            callCount: cycles.count,
            worstCycles: cycles[worst],
            worstOrder: transport.order,
            worstPatternID: program.patterns[transport.pattern].sourcePatternID,
            worstRow: transport.row,
            meanCycles: cycles.reduce(0, +) / cycles.count,
            callsOverTarget: cycles.count { $0 > profile.softCallCycleBudget },
            targetCycles: profile.softCallCycleBudget,
            limitCycles: profile.hardCallCycleBudget,
            toleranceCycles: SIDCallCostEstimator.tolerance,
            isTruncated: cycles.count >= limit
        )
    }
}
