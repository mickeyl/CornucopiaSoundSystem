/// What a tune wrote to the chip, one list of writes per player call. This
/// is all the trace lab knows of a tune: it never sees the tune's code or
/// data.
public struct SIDRegisterCapture: Equatable, Sendable {
    public let calls: [[SIDRegisterWrite]]
    /// The registers at the end of each call.
    public private(set) var frames: [SIDRegisterFrame]
    /// Bit per voice whose gate went from closed to open among the writes
    /// of the call. The frame alone cannot tell: a player that closes and
    /// opens the gate in one call leaves it open at both ends.
    public private(set) var gateOpenings: [UInt8]

    public init(calls: [[SIDRegisterWrite]]) {
        self.calls = calls
        var registers = [UInt8](repeating: 0, count: SIDRegisterFrame.registerCount)
        var frames: [SIDRegisterFrame] = []
        var gateOpenings: [UInt8] = []
        frames.reserveCapacity(calls.count)
        gateOpenings.reserveCapacity(calls.count)
        for writes in calls {
            var opened: UInt8 = 0
            for write in writes where Int(write.register) < registers.count {
                let voice = Int(write.register / SIDRegister.voiceStride)
                let isControl = voice < SIDVoiceLayout.chipVoiceCount
                    && write.register % SIDRegister.voiceStride == SIDRegister.control
                if isControl,
                   write.value & SIDRegister.gateBit != 0,
                   registers[Int(write.register)] & SIDRegister.gateBit == 0 {
                    opened |= 1 << UInt8(voice)
                }
                registers[Int(write.register)] = write.value
            }
            frames.append(SIDRegisterFrame(registers: registers))
            gateOpenings.append(opened)
        }
        self.frames = frames
        self.gateOpenings = gateOpenings
    }

    /// What the player kernel writes for `program`, as a capture.
    public init(program: SIDCompiledProgram, calls: Int) {
        self.init(calls: SIDPlaybackReferencePlayer.trace(program: program, calls: calls).calls.map(\.writes))
    }

    public func opensGate(voice: Int, frame: Int) -> Bool {
        gateOpenings[frame] & (1 << UInt8(voice)) != 0
    }

    /// The master volume most frames have.
    public var prevailingMasterVolume: Int {
        frames.map(\.masterVolume).mostFrequent ?? SIDSongSettings.masterVolumeRange.upperBound
    }
}

extension Sequence where Element: Hashable {
    /// The most frequent element; of several, the one that comes first.
    var mostFrequent: Element? {
        var counts: [Element: (count: Int, first: Int)] = [:]
        for (index, element) in enumerated() {
            counts[element, default: (0, index)].count += 1
        }
        return counts.max { ($0.value.count, -$0.value.first) < ($1.value.count, -$1.value.first) }?.key
    }
}
