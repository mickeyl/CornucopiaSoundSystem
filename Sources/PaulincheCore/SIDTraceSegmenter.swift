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
    /// A gate that closes this early in every note is a drum's, whatever
    /// the note lengths say.
    static let programmedGateFrames = 2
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
                let cut = max(onset + held, next - leadInFrames)
                // A TEST attack can release straight into its pitched body.
                // Keep it up to the next attack while the envelope is
                // unchanged and the oscillator is still producing a tone.
                let attack = capture.frames[onset].voice(voice)
                let keepsPlaying = held > 0 && held <= programmedGateFrames
                    && attack.hasTestBit && attack.sustainRelease & 0x0f != 0
                    && capture.frames[cut..<end].allSatisfy { frame in
                        let tail = frame.voice(voice)
                        return tail.isPitched && !tail.isGated && tail.attackDecay == attack.attackDecay
                            && tail.sustainRelease == attack.sustainRelease
                    }
                if !keepsPlaying { end = cut }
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
