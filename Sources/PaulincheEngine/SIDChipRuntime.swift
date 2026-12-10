import PaulincheCore

/// Plays a compiled SID program on a chip emulation. It holds no musical
/// logic: the player kernel says what to write and when, the runtime clocks
/// the chip from one write to the next and hands out the samples one by one.
///
/// Time is kept in chip cycles. A player call lasts the profile's cycle count
/// exactly; a write is applied at the cycle the contract puts it on, which is
/// the start of its call plus the delays in front of it.
public struct SIDChipRuntime<Chip: SIDChipEmulation> {
    /// Upper bound of chip cycles clocked in one go, which bounds the sample
    /// buffers.
    private static var chunkCycles: Int { 1_024 }
    private static var sampleScale: Float { 1 / 32_768 }
    private static var controlRegister: UInt8 { SIDRegister.control }
    private static var waveformBits: UInt8 { 0xf0 }

    private var kernel: SIDPlayerKernel
    public private(set) var chip: Chip
    private var call = SIDPlayerCallBuffer()
    private let cyclesPerCall: Int
    /// Cycles of the current call the chip has run; equal to `cyclesPerCall`
    /// when the next call is due.
    private var cycleInCall: Int
    private var nextWrite = 0
    private var nextWriteCycle = 0
    private var scratch: [Int16]
    private var samples: [Float]
    private var sampleCount = 0
    private var sampleIndex = 0

    /// Where the song stood in the call that is playing.
    public private(set) var transport = SIDCallTransport()
    /// Player calls begun so far.
    public private(set) var callsBegun = 0
    /// Bit per chip voice that is silenced on the host. A monitor aid only:
    /// the player state runs on and nothing of it reaches an export.
    public var mutedVoices: UInt8 = 0

    public init(program: SIDCompiledProgram, chip: Chip, sampleRate: Double) {
        kernel = SIDPlayerKernel(program: program)
        self.chip = chip
        self.chip.reset()
        cyclesPerCall = program.profile.cyclesPerPlayerCall
        cycleInCall = cyclesPerCall
        // An emulation's resampler need not hit the nominal ratio exactly.
        let nominal = Double(Self.chunkCycles) * sampleRate / Double(program.profile.clockHz)
        let capacity = Int(nominal * 1.01) + 8
        scratch = [Int16](repeating: 0, count: capacity)
        samples = [Float](repeating: 0, count: capacity)
    }

    public mutating func nextSample() -> Float {
        while sampleIndex == sampleCount {
            runChip()
        }
        let sample = samples[sampleIndex]
        sampleIndex += 1
        return sample
    }

    /// Runs the chip up to the next write, the end of the call or one chunk,
    /// whichever comes first, and keeps the samples that produces.
    private mutating func runChip() {
        if cycleInCall >= cyclesPerCall {
            // A delay that reaches past its call must not lose the write.
            applyWrites(dueAt: Int.max)
            kernel.advancePlayerCall(into: &call)
            transport = call.transport
            callsBegun += 1
            cycleInCall = 0
            nextWrite = 0
            nextWriteCycle = call.writes.first.map { Int($0.delayCyclesBefore) } ?? 0
        }
        applyWrites(dueAt: cycleInCall)

        let boundary = nextWrite < call.writes.count ? min(nextWriteCycle, cyclesPerCall) : cyclesPerCall
        let cycles = min(boundary - cycleInCall, Self.chunkCycles)
        let produced = scratch.withUnsafeMutableBufferPointer { chip.clock(cycles: cycles, into: $0) }
        cycleInCall += cycles
        for index in 0..<produced {
            samples[index] = Float(scratch[index]) * Self.sampleScale
        }
        sampleCount = produced
        sampleIndex = 0
    }

    private mutating func applyWrites(dueAt cycle: Int) {
        while nextWrite < call.writes.count, nextWriteCycle <= cycle {
            let write = call.writes[nextWrite]
            chip.write(register: write.register, value: monitored(write))
            nextWrite += 1
            if nextWrite < call.writes.count {
                nextWriteCycle += Int(call.writes[nextWrite].delayCyclesBefore)
            }
        }
    }

    /// The value as the host monitor lets it through: a muted voice keeps its
    /// gate, so its envelope stays in step, but loses its waveform.
    private func monitored(_ write: SIDRegisterWrite) -> UInt8 {
        let voice = write.register / SIDRegister.voiceStride
        guard
            mutedVoices != 0,
            voice < SIDVoiceLayout.chipVoiceCount,
            write.register % SIDRegister.voiceStride == Self.controlRegister,
            mutedVoices & (1 << voice) != 0
        else { return write.value }
        return write.value & ~Self.waveformBits
    }
}
