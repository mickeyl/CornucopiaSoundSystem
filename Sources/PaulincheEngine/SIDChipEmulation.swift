/// A SID chip as the playback runtime sees it: register writes in, host-rate
/// samples out, time counted in chip cycles. The emulation owns the
/// resampling from the chip clock to the host sample rate, so the runtime
/// never converts between the two itself.
public protocol SIDChipEmulation {
    /// Puts the chip into its power-on state.
    mutating func reset()

    /// `register` is the offset from `$D400`.
    mutating func write(register: UInt8, value: UInt8)

    /// Runs the chip for `cycles` chip cycles and stores the samples this
    /// produces. Returns how many, never more than `buffer.count`.
    mutating func clock(cycles: Int, into buffer: UnsafeMutableBufferPointer<Int16>) -> Int
}
