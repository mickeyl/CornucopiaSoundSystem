/// One sound as a tune played it: a voice from the call that opened its
/// gate to the next call that does, with the filter the chip had meanwhile.
/// It is the raw material an imported instrument is fitted to, kept so both
/// can be compared.
public struct CapturedSIDPerformance: Codable, Equatable, Sendable {
    public struct Frame: Codable, Equatable, Sendable {
        public var voice: SIDVoiceFrame
        public var filter: SIDFilterSetting
        public var isRouted: Bool

        public init(voice: SIDVoiceFrame, filter: SIDFilterSetting, isRouted: Bool) {
            self.voice = voice
            self.filter = filter
            self.isRouted = isRouted
        }
    }

    public var voice: Int
    /// The call of the capture the sound starts on.
    public var startFrame: Int
    public var frames: [Frame]
    /// Calls from the start during which the gate stayed open.
    public var heldFrames: Int
    /// Calls to the voice's next sound; nil for its last.
    public var framesToNext: Int?

    public init(voice: Int, startFrame: Int, frames: [Frame], heldFrames: Int, framesToNext: Int? = nil) {
        self.voice = voice
        self.startFrame = startFrame
        self.frames = frames
        self.heldFrames = heldFrames
        self.framesToNext = framesToNext
    }

    /// The gate closed while the sound still had the voice.
    public var closesGate: Bool {
        heldFrames < (framesToNext ?? frames.count)
    }
}
