import PaulincheCore

/// The C64 target check: compiles a SID song, estimates its player calls from
/// the reference trace and adds up its memory.
public enum SIDTargetAnalyzer {
    /// Memory kept free for the player's code and state. `SIDPlayer.asm`
    /// refuses to assemble when it outgrows this.
    public static let playerReservedBytes = 0x0a80
    /// What the sample voice's code adds to that in a song with samples.
    public static let sampleVoiceReservedBytes = 0x0200
    /// The player loads at `$1000` and everything must end below the I/O area
    /// at `$d000`; `SIDStandalone.asm` checks the same bound.
    public static let availableBytes = 0xd000 - 0x1000

    public static func analyze(song: PaulincheSong, profile: SIDTargetProfile = .c64PAL) -> SIDTargetReport {
        let compilation = SIDProgramCompiler.compile(song: song, profile: profile)
        guard let program = compilation.program else {
            return SIDTargetReport(issues: compilation.issues, callCost: nil, memory: nil, findings: [])
        }
        let limit = SIDPlaybackReferencePlayer.defaultCallLimit
        let trace = SIDPlaybackReferencePlayer.traceOnePass(program: program, callLimit: limit)
        let cycles = SIDCallCostEstimator.estimate(program: program, trace: trace)
        let callCost = callCost(of: program, profile: profile, trace: trace, cycles: cycles, limit: limit)
        let memory = SIDTargetReport.Memory(
            playerBytes: playerReservedBytes + (program.samples.isEmpty ? 0 : sampleVoiceReservedBytes),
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
        if let load = sampleVoiceLoad(of: program, profile: profile, trace: trace, cycles: cycles) {
            findings.append(load)
        }
        if let silent = silentModulationSource(of: program, trace: trace) {
            findings.append(silent)
        }
        return SIDTargetReport(issues: compilation.issues, callCost: callCost, memory: memory, findings: findings)
    }

    /// The first call in which a voice's control register asks for ring
    /// modulation or sync while its source writes a frequency of zero, which
    /// only a voice that never played does.
    private static func silentModulationSource(
        of program: SIDCompiledProgram,
        trace: SIDPlaybackReferenceTrace
    ) -> SIDTargetReport.Finding? {
        let modulationBits: UInt8 = 0x06
        for call in trace.calls {
            var registers: [UInt8: UInt8] = [:]
            for write in call.writes { registers[write.register] = write.value }
            for voice in 0..<SIDVoiceLayout.chipVoiceCount {
                let base = UInt8(voice) * SIDRegister.voiceStride
                guard (registers[base + SIDRegister.control] ?? 0) & modulationBits != 0 else { continue }
                // Each voice takes the one before it, the first the last.
                let source = (voice + SIDVoiceLayout.chipVoiceCount - 1) % SIDVoiceLayout.chipVoiceCount
                let sourceBase = UInt8(source) * SIDRegister.voiceStride
                let frequency = [SIDRegister.frequencyLow, SIDRegister.frequencyHigh].map { registers[sourceBase + $0] ?? 0 }
                guard frequency.allSatisfy({ $0 == 0 }) else { continue }
                return .modulationSourceSilent(
                    channel: voice,
                    sourceChannel: source,
                    patternID: program.patterns[call.transport.pattern].sourcePatternID,
                    row: call.transport.row
                )
            }
        }
        return nil
    }

    /// Follows the sample voice through the trace: which period it plays at
    /// in every call, and how long the call lasts with its interrupts in it.
    private static func sampleVoiceLoad(
        of program: SIDCompiledProgram,
        profile: SIDTargetProfile,
        trace: SIDPlaybackReferenceTrace,
        cycles: [Int]
    ) -> SIDTargetReport.Finding? {
        var period = 0
        /// Chip cycles a sample that plays once still has; nil for a loop.
        var remaining: Int? = 0
        var fastestPeriod = Int.max
        var longestCall = 0
        for (call, own) in zip(trace.calls, cycles) {
            switch call.transport.sampleCommand {
                case .none:
                    break
                case .stop:
                    period = 0
                case let .start(sample, midiNote):
                    guard program.samples.indices.contains(Int(sample)) else { break }
                    let played = program.samples[Int(sample)]
                    period = SIDSampleVoice.period(midiNote: Int(midiNote), rootMIDINote: Int(played.rootMIDINote))
                    remaining = played.loopStartByte == nil ? played.valueCount * period : nil
            }
            if let left = remaining, left <= 0 { period = 0 }
            guard period > 0 else { continue }
            fastestPeriod = min(fastestPeriod, period)
            longestCall = max(longestCall, Int((Double(own) * SIDSampleVoice.callStretch(period: period)).rounded()))
            remaining = remaining.map { $0 - profile.cyclesPerPlayerCall }
        }
        guard fastestPeriod < Int.max else { return nil }
        return .sampleVoiceLoad(
            processorPercent: Int((100 * Double(SIDSampleVoice.handlerCycles) / Double(fastestPeriod)).rounded()),
            longestCallCycles: longestCall
        )
    }

    private static func callCost(
        of program: SIDCompiledProgram,
        profile: SIDTargetProfile,
        trace: SIDPlaybackReferenceTrace,
        cycles: [Int],
        limit: Int
    ) -> SIDTargetReport.CallCost? {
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
