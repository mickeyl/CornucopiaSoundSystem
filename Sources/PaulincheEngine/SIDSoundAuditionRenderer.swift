import PaulincheCore

/// Renders what the trace lab lets the ear compare: one imported sound as
/// the tune played it and as its instrument plays it, or the whole tune and
/// the whole import.
public enum SIDSoundAuditionRenderer {
    public static let sampleRate: Double = 44_100

    public struct Rendering: Sendable {
        public var recorded: [Float]
        /// nil when the instruments do not compile.
        public var fitted: [Float]?

        public init(recorded: [Float], fitted: [Float]? = nil) {
            self.recorded = recorded
            self.fitted = fitted
        }
    }

    /// One sound: both sides without the lead calls, equally long.
    public static func render(sound: SIDSoundImport.Sound, settings: SIDSongSettings, includesPerformanceSlides: Bool = false, pitchPrototype: SIDPitchCurvePrototype? = nil) throws -> Rendering {
        let audition = SIDSoundAudition(sound: sound, settings: settings, includesPerformanceSlides: includesPerformanceSlides, pitchPrototype: pitchPrototype)
        let rendering = try render(recorded: audition.recorded, fitted: audition.fitted, chipModel: settings.chipModel)
        // The chip's resampler yields slightly more samples than the calls
        // nominally last, evenly over them, so the lead is cut as its share
        // of what was rendered.
        let calls = Double(audition.recorded.calls.count)
        let lead = Int((Double(rendering.recorded.count) * Double(SIDSoundAudition.leadCalls) / calls).rounded())
        return Rendering(
            recorded: Array(rendering.recorded.dropFirst(lead)),
            fitted: rendering.fitted.map { Array($0.dropFirst(lead)) }
        )
    }

    public static func render(digi: SIDVolumeDigiImport, sound: Int, settings: SIDSongSettings) throws -> Rendering {
        let captures = digi.auditionCaptures(sound: sound, settings: settings)
        let rendering = try render(recorded: captures.recorded, fitted: captures.fitted, chipModel: settings.chipModel)
        let lead = Int((Double(rendering.recorded.count) * Double(SIDSoundAudition.leadCalls) / Double(captures.recorded.calls.count)).rounded())
        return Rendering(recorded: Array(rendering.recorded.dropFirst(lead)), fitted: rendering.fitted.map { Array($0.dropFirst(lead)) })
    }

    /// The whole tune as recorded and as the import plays it
    /// (`SIDSoundImport.playback()`), equally long.
    public static func render(tune recording: SIDRegisterCapture, import result: SIDSoundImport, originalProfile: SIDTargetProfile = .c64PAL) throws -> Rendering {
        try render(recorded: recording, fitted: result.playback(), chipModel: result.settings.chipModel, originalProfile: originalProfile)
    }

    private static func render(
        recorded: SIDRegisterCapture,
        fitted: SIDRegisterCapture?,
        chipModel: SIDChipModel,
        originalProfile: SIDTargetProfile = .c64PAL
    ) throws -> Rendering {
        var rendering = Rendering(
            recorded: try SIDCaptureRenderer.render(recorded, chipModel: chipModel, profile: originalProfile, sampleRate: sampleRate)
        )
        guard let fitted else { return rendering }
        // A whole tune takes seconds a side: a render nobody waits for any
        // more stops here.
        try Task.checkCancellation()
        var played = try SIDCaptureRenderer.render(fitted, chipModel: chipModel, sampleRate: sampleRate)
        // Captures of equally many calls can still differ by a sample of
        // resampling, and a player switches between the two by position.
        let count = min(rendering.recorded.count, played.count)
        rendering.recorded.removeLast(rendering.recorded.count - count)
        played.removeLast(played.count - count)
        rendering.fitted = played
        return rendering
    }
}
