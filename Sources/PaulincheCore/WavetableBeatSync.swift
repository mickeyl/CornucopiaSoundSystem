import Foundation

/// Shared face of the periodic wavetable modulators (PWM, vibrato, tremolo,
/// frame scan): a free-running rate in Hz or, when `beatSyncPeriod` is set,
/// a period in musical beats that resolves against the song's tick grid.
///
/// A beat is `rowsPerBeat × speed` ticks — independent of the BPM tempo,
/// which only changes how fast ticks pass in real time. Beat periods are
/// therefore exact integer tick counts (groove-free case) and follow
/// mid-song tempo changes for free; only speed changes and the time
/// signature enter the conversion.
public protocol WavetableRateModulated {
    var rate: Double { get set }
    var beatSyncPeriod: Double? { get set }
}

public extension WavetableRateModulated {
    /// Converts a beat period into the equivalent Hz rate on the 50 Hz tick
    /// grid and clears the sync marker; a no-op for free-running rates.
    mutating func resolveBeatSync(ticksPerBeat: Double) {
        guard let beats = beatSyncPeriod else { return }
        let periodTicks = max(1, beats * max(1, ticksPerBeat))
        rate = WavetableMacroCompiler.tickRate / periodTicks
        beatSyncPeriod = nil
    }

    /// The rate the tick grid will actually run this modulator at — the free
    /// Hz value, or the beat period converted for the given grid.
    func effectiveRate(ticksPerBeat: Double) -> Double {
        guard let beats = beatSyncPeriod else { return rate }
        return WavetableMacroCompiler.tickRate / max(1, beats * max(1, ticksPerBeat))
    }
}

/// The timbre sweep is a one-shot ride, not an LFO, so it carries a duration
/// in seconds rather than a rate — it cannot adopt `WavetableRateModulated`.
/// The musical conversion is the same one, just not inverted: a beat is
/// `ticksPerBeat` ticks on the 50 Hz grid.
public extension WavetableTimbreSweep {
    /// Converts a beat-length ride into seconds and clears the sync marker;
    /// a no-op for a freely dialed duration.
    mutating func resolveBeatSync(ticksPerBeat: Double) {
        guard let beats = beatSyncDuration else { return }
        duration = max(0.02, beats * max(1, ticksPerBeat) / WavetableMacroCompiler.tickRate)
        beatSyncDuration = nil
    }

    /// The ride time the tick grid will actually use — the free seconds
    /// value, or the beat length converted for the given grid.
    func effectiveDuration(ticksPerBeat: Double) -> Double {
        guard let beats = beatSyncDuration else { return duration }
        return max(0.02, beats * max(1, ticksPerBeat) / WavetableMacroCompiler.tickRate)
    }
}

public extension WavetableInstrument {
    var hasBeatSyncedRates: Bool {
        // A tick table is the whole macro; no rate of the other settings applies.
        synthProgram.tickTable == nil && (synthProgram.pwm.beatSyncPeriod != nil
            || synthProgram.vibrato.beatSyncPeriod != nil
            || synthProgram.tremolo.beatSyncPeriod != nil
            || synthProgram.frameScan.beatSyncPeriod != nil
            || synthProgram.timbreSweep.beatSyncDuration != nil)
    }

    /// Resolution happens once at the boundary where song context is known —
    /// voice trigger, audition noteOn, macro export. Renderers, the macro
    /// compiler, and the macro cache only ever see concrete Hz rates, so a
    /// beat-synced instrument costs nothing on the render path.
    func resolvingBeatSyncedRates(ticksPerBeat: Double) -> WavetableInstrument {
        guard hasBeatSyncedRates else { return self }
        var resolved = self
        resolved.synthProgram.pwm.resolveBeatSync(ticksPerBeat: ticksPerBeat)
        resolved.synthProgram.vibrato.resolveBeatSync(ticksPerBeat: ticksPerBeat)
        resolved.synthProgram.tremolo.resolveBeatSync(ticksPerBeat: ticksPerBeat)
        resolved.synthProgram.frameScan.resolveBeatSync(ticksPerBeat: ticksPerBeat)
        resolved.synthProgram.timbreSweep.resolveBeatSync(ticksPerBeat: ticksPerBeat)
        return resolved
    }
}

public extension Instrument {
    func resolvingBeatSyncedRates(ticksPerBeat: Double) -> Instrument {
        guard case let .wavetable(wavetable) = self else { return self }
        return .wavetable(wavetable.resolvingBeatSyncedRates(ticksPerBeat: ticksPerBeat))
    }
}
