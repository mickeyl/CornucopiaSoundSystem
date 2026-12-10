import Foundation

/// Timing math shared by the host renderer, the Song Settings screen, and the
/// documentation. It makes the two clocks explicit: the host honours the full
/// ProTracker `tempo`/`speed` pair, while the current OCS player advances one
/// row every `speed` PAL VBlanks and ignores `tempo`.
public enum PlaybackTiming {
    /// PAL vertical blank rate — the OCS player's fixed tick clock.
    public static let palFrameRate = 50.0
    public static let ntscFrameRate = 60.0

    /// Ticks per row. `speed` is the ProTracker ticks-per-row value.
    public static func ticksPerRow(speed: Int) -> Int {
        max(1, speed)
    }

    /// The tick count for one row given an optional groove. Both the host
    /// renderers and the OCS player index the groove by the row's position in
    /// the play stream (starting at 0), so what you hear on macOS matches the
    /// Amiga frame-for-frame. An empty groove falls back to the fixed speed.
    public static func effectiveTicksPerRow(baseSpeed: Int, groove: [Int], rowStreamIndex: Int) -> Int {
        guard !groove.isEmpty else { return ticksPerRow(speed: baseSpeed) }
        let count = groove.count
        let index = ((rowStreamIndex % count) + count) % count
        return max(1, groove[index])
    }

    /// Average ticks per row across a groove cycle — the basis for the
    /// intermediate tempo it produces. Falls back to the fixed speed.
    public static func averageTicksPerRow(baseSpeed: Int, groove: [Int]) -> Double {
        guard !groove.isEmpty else { return Double(ticksPerRow(speed: baseSpeed)) }
        let total = groove.reduce(0) { $0 + max(1, $1) }
        return Double(total) / Double(groove.count)
    }

    /// Ticks per musical beat on the OCS tick grid — the conversion base for
    /// beat-synced modulator periods. `rowsPerBeat` stays the app-wide
    /// four-rows convention until the song carries a time signature; with a
    /// groove the average row length keeps the beat period correct on average.
    public static func ticksPerBeat(baseSpeed: Int, groove: [Int], rowsPerBeat: Int = 4) -> Double {
        averageTicksPerRow(baseSpeed: baseSpeed, groove: groove) * Double(max(1, rowsPerBeat))
    }

    /// The average OCS BPM a groove produces, at the given rows-per-beat.
    public static func ocsBeatsPerMinute(baseSpeed: Int, groove: [Int], rowsPerBeat: Int = 4, frameRate: Double = palFrameRate) -> Double {
        let averageTicks = averageTicksPerRow(baseSpeed: baseSpeed, groove: groove)
        let rowsPerSecond = frameRate / averageTicks
        return (rowsPerSecond / Double(max(1, rowsPerBeat))) * 60.0
    }

    // MARK: - Host clock (tempo + speed)

    /// Host tick duration in seconds. The ProTracker relation is
    /// `2.5 / tempo` seconds per tick, so tempo 125 yields the classic 20 ms
    /// (50 Hz) tick.
    public static func hostTickSeconds(tempo: Int) -> Double {
        2.5 / Double(max(32, tempo))
    }

    public static func hostRowSeconds(tempo: Int, speed: Int) -> Double {
        hostTickSeconds(tempo: tempo) * Double(ticksPerRow(speed: speed))
    }

    public static func hostRowsPerSecond(tempo: Int, speed: Int) -> Double {
        1.0 / hostRowSeconds(tempo: tempo, speed: speed)
    }

    /// Playback duration for one streamed row. A groove is an explicitly
    /// VBlank-quantized timing mode, so the host must use the PAL frame clock
    /// and ignore tempo exactly like the OCS player. Without a groove the host
    /// retains normal ProTracker tempo/speed timing.
    public static func playbackRowSeconds(
        tempo: Int,
        baseSpeed: Int,
        groove: [Int],
        rowStreamIndex: Int
    ) -> Double {
        let ticks = effectiveTicksPerRow(
            baseSpeed: baseSpeed,
            groove: groove,
            rowStreamIndex: rowStreamIndex
        )
        guard !groove.isEmpty else {
            return hostRowSeconds(tempo: tempo, speed: ticks)
        }
        return ocsRowSeconds(speed: ticks)
    }

    // MARK: - Target clock

    /// Seconds one tick lasts as the song's sound target counts it. A SID
    /// song counts player calls of the C64 frame, which is a hair faster than
    /// 50 Hz and knows no tempo.
    public static func tickSeconds(soundTarget: SoundTarget, tempo: Int, groove: [Int]) -> Double {
        switch soundTarget {
            case .amigaOCS:
                groove.isEmpty ? hostTickSeconds(tempo: tempo) : 1 / palFrameRate
            case .commodoreSID:
                1 / SIDTargetProfile.c64PAL.playerCallsPerSecond
        }
    }

    public static func tickSeconds(of song: PaulincheSong) -> Double {
        tickSeconds(soundTarget: song.soundTarget, tempo: song.tempo, groove: song.groove)
    }

    /// Playback duration for one streamed row on the song's sound target.
    public static func playbackRowSeconds(
        soundTarget: SoundTarget,
        tempo: Int,
        baseSpeed: Int,
        groove: [Int],
        rowStreamIndex: Int
    ) -> Double {
        switch soundTarget {
            case .amigaOCS:
                return playbackRowSeconds(tempo: tempo, baseSpeed: baseSpeed, groove: groove, rowStreamIndex: rowStreamIndex)
            case .commodoreSID:
                let ticks = effectiveTicksPerRow(baseSpeed: baseSpeed, groove: groove, rowStreamIndex: rowStreamIndex)
                return Double(ticks) / SIDTargetProfile.c64PAL.playerCallsPerSecond
        }
    }

    /// The rate of the clock a target's player runs on, for tempo readouts.
    public static func playerFrameRate(soundTarget: SoundTarget) -> Double {
        switch soundTarget {
            case .amigaOCS: palFrameRate
            case .commodoreSID: SIDTargetProfile.c64PAL.playerCallsPerSecond
        }
    }

    // MARK: - OCS clock (VBlank, speed only)

    /// OCS row duration in seconds: `speed` frames at the video field rate.
    /// Tempo has no effect on a pure VBlank routine.
    public static func ocsRowSeconds(speed: Int, frameRate: Double = palFrameRate) -> Double {
        Double(ticksPerRow(speed: speed)) / frameRate
    }

    public static func ocsRowsPerSecond(speed: Int, frameRate: Double = palFrameRate) -> Double {
        frameRate / Double(ticksPerRow(speed: speed))
    }

    /// The musical BPM the OCS clock actually produces, assuming the common
    /// convention of one beat every four rows. Useful for showing the user
    /// how coarse the speed steps are.
    public static func ocsBeatsPerMinute(speed: Int, rowsPerBeat: Int = 4, frameRate: Double = palFrameRate) -> Double {
        let rowsPerSecond = ocsRowsPerSecond(speed: speed, frameRate: frameRate)
        return (rowsPerSecond / Double(max(1, rowsPerBeat))) * 60.0
    }

    /// The host tempo that matches the OCS VBlank rate for a plain speed.
    /// This is intentionally a one-way convenience for changing speed: a
    /// manually selected host tempo must not change the song's speed.
    public static func tempoMatchingOCSSpeed(speed: Int) -> Int {
        let bpm = ocsBeatsPerMinute(speed: speed)
        return min(255, max(32, Int(bpm.rounded())))
    }
}
