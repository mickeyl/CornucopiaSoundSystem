/// A register write with the chip cycle it happened on.
public struct SIDTimedWrite: Equatable, Sendable {
    public var cycle: Int
    public var register: UInt8
    public var value: UInt8

    public init(cycle: Int, register: UInt8, value: UInt8) {
        self.cycle = cycle
        self.register = register
        self.value = value
    }
}

/// Puts a stream of timed writes on the grid of one player call per frame.
/// Whether a tune is called that way is measured here, not read from its
/// header: the writes of such a tune fall into one short stretch of every
/// frame and leave the rest of it empty.
public enum SIDWriteFramer {
    public enum Refusal: Error, Equatable, Sendable {
        case noWrites
        /// The writes are spread over the frame: more than one call per
        /// frame, a call rate of its own, or sample playback.
        case notOneCallPerFrame(longestQuietCycles: Int)
        case secondChip
    }

    /// A player call with its hard restart fits several times into what a
    /// tune must leave empty.
    static let leastQuietCycles = 6_000
    /// No player call pauses this long between two of its writes; a pause
    /// like it inside a frame is the distance to a second call.
    static let longestPauseInsideACall = 4_500
    static let toleratedShareOfSplitFrames = 0.05
    private static let registersPerChip: UInt8 = 0x20

    public static func capture(
        writes: [SIDTimedWrite],
        profile: SIDTargetProfile = .c64PAL
    ) throws -> SIDRegisterCapture {
        let grid = try frameGrid(writes: writes, profile: profile)
        let capture = framed(writes: writes, origin: grid.origin, profile: profile)
        let played = capture.calls.filter { !$0.isEmpty }
        let split = played.filter { call in
            call.dropFirst().contains { Int($0.delayCyclesBefore) > longestPauseInsideACall }
        }
        guard Double(split.count) <= toleratedShareOfSplitFrames * Double(played.count) else {
            throw Refusal.notOneCallPerFrame(longestQuietCycles: grid.quiet)
        }
        return capture
    }

    static func frameGrid(writes: [SIDTimedWrite], profile: SIDTargetProfile) throws -> (origin: Int, quiet: Int) {
        let period = profile.cyclesPerPlayerCall
        guard let first = writes.first else { throw Refusal.noWrites }
        guard writes.allSatisfy({ $0.register < registersPerChip }) else { throw Refusal.secondChip }

        var occupied = [Bool](repeating: false, count: period)
        for write in writes { occupied[(write.cycle - first.cycle) % period] = true }
        let quiet = longestQuietStretch(in: occupied)
        guard quiet.length >= leastQuietCycles else {
            throw Refusal.notOneCallPerFrame(longestQuietCycles: quiet.length)
        }
        // The frame boundary lies in the middle of the quiet stretch, so a
        // call that runs a little early or late stays in its frame.
        let boundary = (quiet.start + quiet.length / 2) % period
        return (first.cycle + boundary - period, quiet.length)
    }

    static func framed(writes: [SIDTimedWrite], origin: Int, profile: SIDTargetProfile, through end: Int? = nil) -> SIDRegisterCapture {
        let period = profile.cyclesPerPlayerCall
        var calls: [[SIDRegisterWrite]] = []
        var lastCycle = origin
        for write in writes {
            let frame = (write.cycle - origin) / period
            while calls.count <= frame {
                calls.append([])
                lastCycle = origin + calls.count * period - period
            }
            calls[frame].append(SIDRegisterWrite(
                register: write.register,
                value: write.value,
                delayCyclesBefore: UInt16(clamping: write.cycle - lastCycle)
            ))
            lastCycle = write.cycle
        }
        if let end {
            while calls.count <= (end - origin) / period { calls.append([]) }
        }
        return SIDRegisterCapture(calls: calls)
    }

    /// The longest run of free cycles on the frame seen as a circle.
    private static func longestQuietStretch(in occupied: [Bool]) -> (start: Int, length: Int) {
        guard let firstOccupied = occupied.firstIndex(of: true) else { return (0, occupied.count) }
        var best = (start: 0, length: 0)
        var runStart = 0
        var runLength = 0
        for offset in 1...occupied.count {
            let index = (firstOccupied + offset) % occupied.count
            if occupied[index] {
                if runLength > best.length { best = (runStart, runLength) }
                runLength = 0
            } else {
                if runLength == 0 { runStart = index }
                runLength += 1
            }
        }
        return best
    }
}
