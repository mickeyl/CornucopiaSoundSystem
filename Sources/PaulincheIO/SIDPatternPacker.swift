import PaulincheCore

/// Packs the patterns of a compiled program the way the 6510 player reads
/// them. A pattern is a list of rows by address, so a row that occurs more
/// than once in a song, the empty one above all, is stored once. A row is a
/// mask byte and the fields of the cells that have any.
///
/// The layout is half of the player ABI: `decode_row` in `SIDPlayer.asm` is
/// the other half.
enum SIDPatternPacker {
    struct Packed: Equatable {
        /// The distinct rows of the song.
        var rows: [[UInt8]]
        /// For every pattern, the index into `rows` of each of its rows.
        var patterns: [[Int]]
    }

    static func pack(_ program: SIDCompiledProgram) -> Packed {
        var rows: [[UInt8]] = []
        var indexOfRow: [[UInt8]: Int] = [:]
        let patterns = program.patterns.map { pattern in
            (0..<pattern.rowCount).map { row -> Int in
                let cells = (0..<SIDVoiceLayout.channelCount).map { pattern.cell(row: row, channel: $0) }
                let packed = pack(row: cells, playsSamples: !program.samples.isEmpty)
                if let index = indexOfRow[packed] { return index }
                indexOfRow[packed] = rows.count
                rows.append(packed)
                return rows.count - 1
            }
        }
        return Packed(rows: rows, patterns: patterns)
    }

    /// Two mask bits per voice, the first voice in the lowest: an effect half
    /// (argument, effect) and a note half (instrument, note), stored in that
    /// order because the player has to know the row's effect before it
    /// starts the note.
    static func pack(row cells: [SIDCompiledProgram.Cell], playsSamples: Bool) -> [UInt8] {
        var mask: UInt8 = 0
        var fields: [UInt8] = []
        for (voice, cell) in cells.enumerated() {
            if cell.effect != .none {
                mask |= 1 << UInt8(2 * voice)
                fields += [cell.argument, cell.effect.rawValue]
            }
            // Without samples the player assembles no sample voice, and the
            // notes of its channel have nobody to read them.
            let isPlayed = voice != SIDVoiceLayout.sampleVoiceChannel || playsSamples
            if isPlayed, cell.note != SIDCompiledProgram.Cell.noNote || cell.instrument != 0 {
                mask |= 2 << UInt8(2 * voice)
                fields += [cell.instrument, cell.note]
            }
        }
        return [mask] + fields
    }
}
