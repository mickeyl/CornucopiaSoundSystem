extension SIDStepSequence.Step {
    /// MIDI notes a fixed-pitch step can name on the PAL C64.
    public static let absoluteMIDINoteRange =
        0...SIDFrequencyTable(clockHz: SIDTargetProfile.c64PAL.clockHz).maximumMIDINote

    func normalized() -> SIDStepSequence.Step {
        var copy = self
        copy.pitch = switch pitch {
            case let .relative(semitones):
                .relative(semitones: semitones.clamped(to: Self.relativeSemitoneRange))
            case let .absolute(midiNote):
                .absolute(midiNote: midiNote.clamped(to: Self.absoluteMIDINoteRange))
        }
        return copy
    }
}

extension SIDInstrument {
    /// The instrument with every value inside its range and the sweep bounds
    /// around the pulse width. Editors mutate single fields; this is the one
    /// place that turns the result into something the compiler accepts.
    public func normalized() -> SIDInstrument {
        var copy = self
        copy.adsr = SIDADSR(attack: adsr.attack, decay: adsr.decay, sustain: adsr.sustain, release: adsr.release)
        copy.pulseWidth = pulseWidth.clamped(to: Self.pulseWidthRange)
        copy.pulseWidthProgram = pulseWidthProgram.map {
            SIDPulseWidthProgram(
                minimum: min($0.minimum, copy.pulseWidth),
                maximum: max($0.maximum, copy.pulseWidth),
                speed: $0.speed
            )
        }
        copy.vibrato = vibrato.map {
            SIDVibrato(delayCalls: $0.delayCalls, halfPeriodCalls: $0.halfPeriodCalls, step: $0.step)
        }
        copy.filterProgram = filterProgram.map {
            SIDFilterProgram(
                start: $0.start.normalized(),
                sweep: $0.sweep.map { SIDFilterProgram.Sweep(target: $0.target, speed: $0.speed) }
            )
        }
        copy.sequence = SIDStepSequence(
            steps: sequence.steps.map { $0.normalized() },
            loopStart: sequence.loopStart,
            callsPerStep: sequence.callsPerStep
        )
        return copy
    }
}

extension SIDFilterSetting {
    public func normalized() -> SIDFilterSetting {
        SIDFilterSetting(cutoff: cutoff, resonance: resonance, mode: mode)
    }
}

extension SIDSongSettings {
    public func normalized() -> SIDSongSettings {
        SIDSongSettings(
            chipModel: chipModel,
            masterVolume: masterVolume,
            hardRestart: hardRestart,
            idleFilter: idleFilter.normalized()
        )
    }
}
