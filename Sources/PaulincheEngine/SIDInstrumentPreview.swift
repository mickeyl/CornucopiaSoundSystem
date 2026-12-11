import PaulincheCore

/// The note a SID instrument is shown with in lists and auditioned with from
/// there: held for a fixed time, then released. It is rendered through the
/// kernel and the chip emulation a song plays through, so the picture is the
/// sound and not a drawing of the settings.
public enum SIDInstrumentPreview {
    public static var note: Note { Note(.c, octave: 4) }
    /// Player calls the note is held, long enough for a table or a step
    /// sequence to show what it does.
    public static var heldCalls: Int { 36 }
    /// Player calls shown after the release.
    public static var releaseCalls: Int { 14 }
    public static var calls: Int { heldCalls + releaseCalls }

    /// Enough for the outline a list shows, at a quarter of the samples.
    static var sampleRate: Double { 11_025 }
    /// Calls run before the note and thrown away: setting the volume moves
    /// the chip's resting level, which would otherwise open the picture
    /// with a step that is no sound of the instrument.
    private static var settlingCalls: Int { 6 }
    /// Corner of the high-pass that takes the resting level out, in Hz.
    private static var restingLevelCorner: Double { 20 }

    public static func seconds(ofCalls calls: Int, profile: SIDTargetProfile = .c64PAL) -> Double {
        Double(calls * profile.cyclesPerPlayerCall) / Double(profile.clockHz)
    }

    /// The preview note of `instrument` under `settings`, or nil when the
    /// instrument does not compile or no chip can be built.
    public static func render(
        instrument: SIDInstrument,
        settings: SIDSongSettings,
        profile: SIDTargetProfile = .c64PAL
    ) -> [Float]? {
        var song = PaulincheSong(instruments: [.sid(instrument)], soundTarget: .commodoreSID)
        song.sidSettings = settings
        guard let program = SIDProgramCompiler.compileAudition(song: song, profile: profile).program,
              let tableIndex = program.instruments.indices.first,
              let chip = ResidfpChip(model: program.chipModel, profile: profile, sampleRate: sampleRate)
        else { return nil }
        return render(program: program, tableIndex: tableIndex, chip: chip)
    }

    static func render<Chip: SIDChipEmulation>(
        program: SIDCompiledProgram,
        tableIndex: Int,
        chip: Chip
    ) -> [Float] {
        var runtime = SIDChipRuntime(program: program, chip: chip, sampleRate: sampleRate)
        var highPass = RestingLevelFilter(corner: restingLevelCorner, sampleRate: sampleRate)
        func count(_ calls: Int) -> Int {
            SIDOfflineRenderer.sampleCount(calls: calls, profile: program.profile, sampleRate: sampleRate)
        }

        for _ in 0..<count(settlingCalls) {
            _ = highPass.next(runtime.nextSample())
        }
        var samples: [Float] = []
        samples.reserveCapacity(count(calls))
        runtime.playHostCell(.hostNote(midiNote: note.midiNote, tableIndex: tableIndex), onVoice: 0)
        for _ in 0..<count(heldCalls) {
            samples.append(highPass.next(runtime.nextSample()))
        }
        runtime.playHostCell(.hostRelease, onVoice: 0)
        for _ in 0..<count(releaseCalls) {
            samples.append(highPass.next(runtime.nextSample()))
        }
        return samples
    }

    private struct RestingLevelFilter {
        private let coefficient: Float
        private var lastInput: Float = 0
        private var lastOutput: Float = 0

        init(corner: Double, sampleRate: Double) {
            let period = 1 / sampleRate
            let timeConstant = 1 / (2 * Double.pi * corner)
            coefficient = Float(timeConstant / (timeConstant + period))
        }

        mutating func next(_ input: Float) -> Float {
            lastOutput = coefficient * (lastOutput + input - lastInput)
            lastInput = input
            return lastOutput
        }
    }
}
