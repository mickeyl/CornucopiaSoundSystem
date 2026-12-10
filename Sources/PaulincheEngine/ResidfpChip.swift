import CResidfp
import PaulincheCore

/// reSIDfp behind the runtime's chip interface. It adds nothing to the
/// emulation: registers go in as they come, samples come out as the library
/// resamples them.
public final class ResidfpChip: SIDChipEmulation {
    private let chip: OpaquePointer

    /// Building the chip computes filter and resampler tables, which takes
    /// milliseconds: do it off the audio thread. nil when the library
    /// rejects the rates.
    public init?(model: SIDChipModel, profile: SIDTargetProfile = .c64PAL, sampleRate: Double) {
        let chipModel = model == .csg8580 ? CResidfpModel8580 : CResidfpModel6581
        guard let chip = cresidfp_create(chipModel, Double(profile.clockHz), sampleRate) else { return nil }
        self.chip = chip
    }

    deinit {
        cresidfp_destroy(chip)
    }

    public static var libraryVersion: String {
        String(cString: cresidfp_version())
    }

    public func reset() {
        cresidfp_reset(chip)
    }

    public func write(register: UInt8, value: UInt8) {
        cresidfp_write(chip, register, value)
    }

    public func clock(cycles: Int, into buffer: UnsafeMutableBufferPointer<Int16>) -> Int {
        guard let base = buffer.baseAddress else { return 0 }
        let produced = cresidfp_clock(chip, UInt32(cycles), base, Int32(buffer.count))
        precondition(produced >= 0, "sample buffer too small for \(cycles) chip cycles")
        return Int(produced)
    }
}
