/// Sparse, call-relative envelope states for offline reconstruction studies.
/// Not persisted instrument data or an exported player feature.
public struct SIDEnvelopeChange: Encodable, Equatable, Sendable {
    public var firstCall: Int
    public var attackDecay: UInt8
    public var sustainRelease: UInt8

    public init(firstCall: Int, attackDecay: UInt8, sustainRelease: UInt8) {
        self.firstCall = firstCall
        self.attackDecay = attackDecay
        self.sustainRelease = sustainRelease
    }
}
