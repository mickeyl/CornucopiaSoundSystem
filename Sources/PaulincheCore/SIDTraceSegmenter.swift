/// Cuts a capture into sounds, including confirmed TEST/ADSR attacks that
/// restart a sound without a gate opening.
public enum SIDTraceSegmenter {
    /// Calls before a new note in which a closed gate belongs to that note:
    /// players close the gate and clear the envelope a call or two ahead so
    /// the chip starts the next envelope reliably.
    static let leadInFrames = 3
    /// A sound is followed this far past its gate; what a voice does long
    /// after its release is silence.
    static let releaseFrames = 50
    static let longestSound = 1_000

    public static func performances(in capture: SIDRegisterCapture) -> [CapturedSIDPerformance] {
        let onsets = SIDTraceOnsets.onsets(in: capture)
        return (0..<SIDVoiceLayout.chipVoiceCount).flatMap { performances(in: capture, voice: $0, onsets: onsets[$0]) }
    }

    static func performances(in capture: SIDRegisterCapture, voice: Int, onsets suppliedOnsets: [Int]? = nil) -> [CapturedSIDPerformance] {
        let onsets = suppliedOnsets ?? SIDTraceOnsets.onsets(in: capture)[voice]
        return onsets.enumerated().map { index, onset in
            let next = index + 1 < onsets.count ? onsets[index + 1] : capture.frames.count
            var held = 0
            while onset + held < next, capture.frames[onset + held].voice(voice).isGated { held += 1 }
            var end = min(next, onset + held + releaseFrames, onset + longestSound)
            // The tail of a released note that the next one follows closely
            // is that note's preparation.
            if next < capture.frames.count, end > next - leadInFrames {
                end = max(onset + held, next - leadInFrames)
            }
            let frames = (onset..<max(end, onset + 1)).map { frame in
                CapturedSIDPerformance.Frame(
                    voice: capture.frames[frame].voice(voice),
                    filter: capture.frames[frame].filter,
                    isRouted: capture.frames[frame].isRouted(voice: voice)
                )
            }
            return CapturedSIDPerformance(
                voice: voice,
                startFrame: onset,
                frames: frames,
                heldFrames: held,
                framesToNext: index + 1 < onsets.count ? next - onset : nil
            )
        }
    }
}
