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
    /// The call that is playing: its writes and where the song stood.
    public private(set) var call = SIDPlayerCallBuffer()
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
    public var transport: SIDCallTransport { call.transport }
    /// True once a host transport without loop has played its last call to
    /// the end. From then on the runtime hands out silence.
    public private(set) var isFinished = false
    /// Player calls begun so far.
    public private(set) var callsBegun = 0
    /// Bit per chip voice that is silenced on the host. A monitor aid only:
    /// the player state runs on and nothing of it reaches an export.
    public var mutedVoices: UInt8 = 0

    public init(
        program: SIDCompiledProgram,
        chip: Chip,
        sampleRate: Double,
        hostTransport: SIDHostTransport = SIDHostTransport(),
        startRow: Int = 0
    ) {
        kernel = SIDPlayerKernel(program: program, hostTransport: hostTransport, startRow: startRow)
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

    public var hostTransport: SIDHostTransport {
        get { kernel.hostTransport }
        set { kernel.hostTransport = newValue }
    }

    /// The row that is playing, or the start row before the first call.
    public var position: (order: Int, row: Int) {
        callsBegun == 0 ? kernel.position : (call.transport.order, call.transport.row)
    }

    /// Fraction of the playing call the chip has run.
    public var callProgress: Double {
        Double(min(cycleInCall, cyclesPerCall)) / Double(cyclesPerCall)
    }

    public func note(ofVoice index: Int) -> SIDVoiceNote? {
        kernel.note(ofVoice: index)
    }

    /// Continues the song on an edited program. The program must come
    /// compiled; this runs on the audio thread.
    /// See `SIDPlayerKernel.playHostCell(_:onVoice:)`.
    public mutating func playHostCell(_ cell: SIDCompiledProgram.Cell, onVoice index: Int) {
        kernel.playHostCell(cell, onVoice: index)
    }

    public mutating func replaceProgram(_ program: SIDCompiledProgram) {
        kernel.replaceProgram(program)
    }

    /// Continues on another chip, as a changed chip model needs. The player
    /// writes every register on every call, so the new chip holds the full
    /// state one call later; envelopes start over.
    public mutating func replaceChip(_ newChip: Chip) {
        chip = newChip
        chip.reset()
    }

    public mutating func nextSample() -> Float {
        while sampleIndex == sampleCount {
            guard !isFinished else { return 0 }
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
            guard !kernel.isFinished else {
                isFinished = true
                return
            }
            kernel.advancePlayerCall(into: &call)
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
