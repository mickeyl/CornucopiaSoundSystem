extension SIDProgramCompiler {
    /// The program an audition plays: the song's instruments and chip
    /// settings over one empty row, so every note comes from the host. A
    /// song whose patterns do not compile can still be auditioned.
    public static func compileAudition(song: PaulincheSong, profile: SIDTargetProfile = .c64PAL) -> SIDCompilation {
        var audition = song
        audition.orders = [OrderEntry(patternID: Pattern.defaultID)]
        audition.patterns = [Pattern(id: Pattern.defaultID, rowCount: 1, channelCount: song.channelCount)]
        audition.groove = []
        audition.speed = 1
        return compile(song: audition, profile: profile)
    }
}

extension SIDCompiledProgram.Cell {
    /// The cell that starts `midiNote` with the instrument at `tableIndex`
    /// of the compiled instrument table.
    public static func hostNote(midiNote: Int, tableIndex: Int) -> SIDCompiledProgram.Cell {
        SIDCompiledProgram.Cell(
            note: UInt8(clamping: midiNote + 1),
            instrument: UInt8(clamping: tableIndex + 1),
            effect: .none,
            argument: 0
        )
    }

    public static let hostRelease = SIDCompiledProgram.Cell(note: noNote, instrument: 0, effect: .noteOff, argument: 0)
}
