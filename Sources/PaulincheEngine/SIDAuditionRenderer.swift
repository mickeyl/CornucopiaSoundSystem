import PaulincheCore

/// The audio-thread side of the SID audition: a chip runtime over the
/// audition program that plays the cells it is handed and stops clocking the
/// chip once nothing sounds.
struct SIDAuditionRenderer<Chip: SIDChipEmulation> {
    /// Calls the chip keeps running after a cell arrived, so the cell is
    /// played before silence is judged again.
    private static var wakeCalls: Int { 2 }
    private static var silenceLevel: Double { 0.001 }

    private var runtime: SIDChipRuntime<Chip>
    private var meter: SIDVoiceActivityMeter
    private var observedCalls = 0
    private var callsUntilSilenceCheck = 0
    /// True while no voice sounds; the chip then rests and the output is
    /// silence.
    private(set) var isIdle = true

    init(program: SIDCompiledProgram, chip: Chip, sampleRate: Double) {
        runtime = SIDChipRuntime(program: program, chip: chip, sampleRate: sampleRate)
        meter = SIDVoiceActivityMeter(profile: program.profile)
    }

    mutating func play(_ cell: SIDCompiledProgram.Cell, onVoice voice: Int) {
        runtime.playHostCell(cell, onVoice: voice)
        wake()
    }

    mutating func releaseAll() {
        for voice in 0..<SIDVoiceLayout.chipVoiceCount {
            runtime.playHostCell(.hostRelease, onVoice: voice)
        }
        wake()
    }

    mutating func replaceProgram(_ program: SIDCompiledProgram) {
        runtime.replaceProgram(program)
    }

    mutating func nextSample() -> Float {
        guard !isIdle else { return 0 }
        let sample = runtime.nextSample()
        if runtime.callsBegun != observedCalls {
            observedCalls = runtime.callsBegun
            beginCall()
        }
        return sample
    }

    private mutating func wake() {
        callsUntilSilenceCheck = Self.wakeCalls
        isIdle = false
    }

    private mutating func beginCall() {
        let writes = runtime.call.writes
        for index in writes.indices {
            meter.apply(writes[index])
        }
        meter.advanceCall()
        guard callsUntilSilenceCheck == 0 else {
            callsUntilSilenceCheck -= 1
            return
        }
        for voice in 0..<SIDVoiceLayout.chipVoiceCount {
            if runtime.note(ofVoice: voice)?.gateHeld == true || meter.level(ofVoice: voice) > Self.silenceLevel {
                return
            }
        }
        isIdle = true
    }
}
