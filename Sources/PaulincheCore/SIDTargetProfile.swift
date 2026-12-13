/// Machine constants of a SID export target. Timing is stated in chip-clock
/// cycles, never in a rounded frame rate.
public struct SIDTargetProfile: Equatable, Sendable {
    public let id: String
    public let clockHz: Int
    /// One player call per frame: raster lines times cycles per line.
    public let cyclesPerPlayerCall: Int
    /// Worst-case cost of one player call the player aims for.
    public let softCallCycleBudget: Int
    /// Worst-case cost of one player call that fails validation.
    public let hardCallCycleBudget: Int

    public var playerCallsPerSecond: Double {
        Double(clockHz) / Double(cyclesPerPlayerCall)
    }

    /// Input and original audition only. No NTSC player budget is defined.
    public static let ntscRecording = SIDTargetProfile(
        id: "ntsc-recording", clockHz: 1_022_727, cyclesPerPlayerCall: 263 * 65,
        softCallCycleBudget: 0, hardCallCycleBudget: 0
    )

    /// PAL C64: 312 raster lines of 63 cycles at 985,248 Hz. The soft budget
    /// is about 35 raster lines; a call that hard restarts all three voices
    /// measures 1,991 cycles.
    public static let c64PAL = SIDTargetProfile(
        id: "c64-pal",
        clockHz: 985_248,
        cyclesPerPlayerCall: 312 * 63,
        softCallCycleBudget: 2_200,
        hardCallCycleBudget: 3_000
    )
}
