/// What the host monitor plays of the arrangement. The exported player knows
/// none of this: it loops the whole arrangement, which is the default here.
/// Every other value is a listening aid of the editor and never reaches an
/// export.
public struct SIDHostTransport: Equatable, Sendable {
    public var startOrder: Int
    /// Nil plays through the last order.
    public var endOrderExclusive: Int?
    public var loopMode: LoopMode

    public init(startOrder: Int = 0, endOrderExclusive: Int? = nil, loopMode: LoopMode = .arrangement) {
        self.startOrder = startOrder
        self.endOrderExclusive = endOrderExclusive
        self.loopMode = loopMode
    }
}

/// The note a chip voice is playing, in the song's terms.
public struct SIDVoiceNote: Equatable, Sendable {
    public var midiNote: Int
    /// Index into the song's instrument list.
    public var instrumentIndex: Int
    public var gateHeld: Bool
}
