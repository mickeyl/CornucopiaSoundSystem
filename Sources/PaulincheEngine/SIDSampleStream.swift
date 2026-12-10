import PaulincheCore

/// The sample voice on the host: what the 6510 player's timer interrupt does
/// to the volume register, one value every `period` chip cycles. It decides
/// values and their cycles; the chip runtime does the writing.
struct SIDSampleStream {
    private(set) var isActive = false
    /// High nibble of the volume register, as the frame player last set it.
    var shadow: UInt8 = 0
    /// Cycle of the playing call the next value falls on.
    private(set) var nextCycle = 0
    private var sample = 0
    private var position = 0
    private var period = 0
    /// A sample that plays once has put out its last value; the next tick
    /// hands the register back.
    private var isEnding = false

    mutating func start(sample: Int, period: Int) {
        self.sample = sample
        self.period = period
        position = 0
        nextCycle = period
        isEnding = false
        isActive = true
    }

    mutating func stop() {
        isActive = false
    }

    mutating func beginCall(after cycles: Int) {
        nextCycle -= cycles
    }

    /// The register value of the tick that is due. `rest` is the volume a
    /// finished sample leaves behind.
    mutating func nextValue(from samples: [SIDCompiledProgram.Sample], rest: UInt8) -> UInt8 {
        guard !isEnding, samples.indices.contains(sample), position < samples[sample].valueCount else {
            isActive = false
            return shadow | rest
        }
        let value = samples[sample].value(at: position)
        position += 1
        if position == samples[sample].valueCount {
            if let loopStart = samples[sample].loopStartByte {
                position = loopStart * 2
            } else {
                isEnding = true
            }
        }
        nextCycle += period
        return shadow | value
    }
}
