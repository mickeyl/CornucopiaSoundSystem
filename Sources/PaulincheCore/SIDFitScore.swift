/// How well an imported instrument repeats what the tune's player wrote:
/// calls compared and calls that agreed, counted separately for each part
/// of a voice. It is measured by playing the instrument through the player
/// kernel, not estimated from the fit.
public struct SIDFitScore: Codable, Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable {
        public var compared = 0
        public var matching = 0

        public init() {}

        /// 1 when there was nothing to compare.
        public var share: Double { compared == 0 ? 1 : Double(matching) / Double(compared) }

        mutating func count(_ matches: Bool) {
            compared += 1
            if matches { matching += 1 }
        }

        static func + (left: Part, right: Part) -> Part {
            var sum = left
            sum.compared += right.compared
            sum.matching += right.matching
            return sum
        }
    }

    /// Pitch units a tone may be off: an eighth of a semitone. Vibrato and
    /// the tune's own frequency table never land on the same register value.
    public static let pitchTolerance = SIDFrequencyTable.unitsPerSemitone / 8
    /// Noise has no pitch to be out of tune with; its colour changes slowly.
    public static let noisePitchTolerance = SIDFrequencyTable.unitsPerSemitone
    public static let pulseWidthTolerance = 16
    public static let cutoffTolerance = 16

    /// Calls in which every part agreed.
    public var whole = Part()
    /// Calls in which all of the voice agreed, whatever the filter did. The
    /// filter is the chip's and not the voice's: a tune may move it on a
    /// course of its own that no instrument can follow.
    public var voice = Part()
    /// Calls among the mismatches of `pitch` that were less than half a
    /// semitone off: the right note, detuned or bent.
    public var pitchNearMisses = 0
    public var control = Part()
    public var envelope = Part()
    public var pitch = Part()
    public var pulseWidth = Part()
    public var filter = Part()

    public init() {}

    public var share: Double { whole.share }

    public static func + (left: SIDFitScore, right: SIDFitScore) -> SIDFitScore {
        var sum = SIDFitScore()
        sum.whole = left.whole + right.whole
        sum.voice = left.voice + right.voice
        sum.pitchNearMisses = left.pitchNearMisses + right.pitchNearMisses
        sum.control = left.control + right.control
        sum.envelope = left.envelope + right.envelope
        sum.pitch = left.pitch + right.pitch
        sum.pulseWidth = left.pulseWidth + right.pulseWidth
        sum.filter = left.filter + right.filter
        return sum
    }

    /// Compares one call of a voice as the tune had it with the same call
    /// as the kernel played it. `tuningOffset` is the tune's own tuning,
    /// which the import took out.
    mutating func count(
        captured: CapturedSIDPerformance.Frame,
        played: SIDVoiceFrame,
        playedFilter: SIDFilterSetting,
        playedRouted: Bool,
        tuningOffset: Int,
        profile: SIDTargetProfile
    ) {
        var agrees = true
        func note(_ part: inout Part, _ matches: Bool) {
            part.count(matches)
            if !matches { agrees = false }
        }
        note(&control, captured.voice.control == played.control)
        note(
            &envelope,
            captured.voice.attackDecay == played.attackDecay && captured.voice.sustainRelease == played.sustainRelease
        )
        if captured.voice.isPitched,
           let wanted = SIDPitchMeasure.pitch(frequency: captured.voice.frequency, profile: profile) {
            let tolerance = captured.voice.waveform.contains(.noise) ? Self.noisePitchTolerance : Self.pitchTolerance
            let distance = SIDPitchMeasure.pitch(frequency: played.frequency, profile: profile)
                .map { abs($0 - (wanted - tuningOffset)) }
            note(&pitch, distance.map { $0 <= tolerance } ?? false)
            if let distance, distance > tolerance, distance <= SIDFrequencyTable.unitsPerSemitone / 2 {
                pitchNearMisses += 1
            }
        }
        if captured.voice.waveform.contains(.pulse), !captured.voice.hasTestBit {
            let distance = abs(Int(captured.voice.pulseWidth) - Int(played.pulseWidth))
            note(&pulseWidth, distance <= Self.pulseWidthTolerance)
        }
        voice.count(agrees)
        if captured.isRouted || playedRouted {
            note(
                &filter,
                captured.isRouted == playedRouted
                    && abs(captured.filter.cutoff - playedFilter.cutoff) <= Self.cutoffTolerance
                    && captured.filter.resonance == playedFilter.resonance
                    && captured.filter.mode == playedFilter.mode
            )
        }
        whole.count(agrees)
    }
}
