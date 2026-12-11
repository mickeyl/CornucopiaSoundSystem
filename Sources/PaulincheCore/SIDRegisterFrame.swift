/// The chip's writable registers as one player call leaves them.
public struct SIDRegisterFrame: Codable, Equatable, Sendable {
    public static let registerCount = 25

    public var registers: [UInt8]

    public init(registers: [UInt8] = [UInt8](repeating: 0, count: SIDRegisterFrame.registerCount)) {
        precondition(registers.count == Self.registerCount)
        self.registers = registers
    }

    public func voice(_ index: Int) -> SIDVoiceFrame {
        let base = index * Int(SIDRegister.voiceStride)
        return SIDVoiceFrame(
            frequency: UInt16(registers[base]) | UInt16(registers[base + 1]) << 8,
            pulseWidth: (UInt16(registers[base + 2]) | UInt16(registers[base + 3]) << 8) & 0x0fff,
            control: registers[base + 4],
            attackDecay: registers[base + 5],
            sustainRelease: registers[base + 6]
        )
    }

    public var filter: SIDFilterSetting {
        SIDFilterSetting(
            cutoff: Int(registers[Int(SIDRegister.filterCutoffHigh)]) << 3
                | Int(registers[Int(SIDRegister.filterCutoffLow)] & 0x07),
            resonance: Int(registers[Int(SIDRegister.filterResonanceRouting)] >> 4),
            mode: SIDFilterMode(rawValue: registers[Int(SIDRegister.filterModeVolume)])
        )
    }

    public func isRouted(voice index: Int) -> Bool {
        registers[Int(SIDRegister.filterResonanceRouting)] & (1 << UInt8(index)) != 0
    }

    public var masterVolume: Int {
        Int(registers[Int(SIDRegister.filterModeVolume)] & 0x0f)
    }
}

/// The seven registers of one voice in one frame.
public struct SIDVoiceFrame: Codable, Equatable, Sendable {
    public var frequency: UInt16
    public var pulseWidth: UInt16
    public var control: UInt8
    public var attackDecay: UInt8
    public var sustainRelease: UInt8

    public var isGated: Bool { control & SIDRegister.gateBit != 0 }
    public var hasTestBit: Bool { control & SIDRegister.testBit != 0 }
    public var waveform: SIDWaveformMask { SIDWaveformMask(rawValue: control) }
    /// A voice whose oscillator is held or has no waveform makes no tone, so
    /// its frequency says nothing.
    public var isPitched: Bool { !hasTestBit && !waveform.isEmpty && frequency != 0 }
}
