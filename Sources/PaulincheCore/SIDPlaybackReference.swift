/// One traced player call: where the song stood and what the player wrote.
public struct SIDReferenceCall: Codable, Equatable, Sendable {
    public var transport: SIDCallTransport
    public var writes: [SIDRegisterWrite]
}

public struct SIDPlaybackReferenceTrace: Codable, Equatable, Sendable {
    public var songTitle: String
    public var calls: [SIDReferenceCall]
}

/// Records what the player kernel does. It adds no behaviour of its own: the
/// trace is the kernel's output, call by call, and is what the 6510 player's
/// VICE dump is compared against.
public enum SIDPlaybackReferencePlayer {
    /// Guard for songs that never close a pass.
    public static let defaultCallLimit = 50 * 60 * 30

    /// Traces a fixed number of player calls.
    public static func trace(program: SIDCompiledProgram, songTitle: String = "", calls: Int) -> SIDPlaybackReferenceTrace {
        collect(program: program, songTitle: songTitle, limit: calls, stopsAfterFirstPass: false)
    }

    /// Traces one run through the arrangement: up to the call that would
    /// begin the second pass.
    public static func traceOnePass(
        program: SIDCompiledProgram,
        songTitle: String = "",
        callLimit: Int = defaultCallLimit
    ) -> SIDPlaybackReferenceTrace {
        collect(program: program, songTitle: songTitle, limit: callLimit, stopsAfterFirstPass: true)
    }

    private static func collect(
        program: SIDCompiledProgram,
        songTitle: String,
        limit: Int,
        stopsAfterFirstPass: Bool
    ) -> SIDPlaybackReferenceTrace {
        var kernel = SIDPlayerKernel(program: program)
        var buffer = SIDPlayerCallBuffer()
        var calls: [SIDReferenceCall] = []
        guard !program.orders.isEmpty else { return SIDPlaybackReferenceTrace(songTitle: songTitle, calls: []) }
        for _ in 0..<max(0, limit) {
            kernel.advancePlayerCall(into: &buffer)
            if stopsAfterFirstPass, buffer.transport.pass > 0 { break }
            calls.append(SIDReferenceCall(transport: buffer.transport, writes: buffer.writes))
        }
        return SIDPlaybackReferenceTrace(songTitle: songTitle, calls: calls)
    }
}
