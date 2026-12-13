/// An editable transcription of the recorded interval. The source player's
/// pattern boundaries and restart position are not present in the trace.
public struct SIDSongSketch: Sendable {
    public enum Failure: Error, Sendable {
        case noEvents
        case invalidEvent
        case tooLong
        case compilation(SIDCompileIssue)
    }

    public let song: PaulincheSong
    public let firstFrame: Int
    public let omittedDigiTriggers: Int
    public let omittedLegatos: Int
    public let approximatedSlides: Int

    public init(imported: SIDSoundImport, title: String) throws {
        var grid = try Grid(imported)
        let rows = grid.makeRows()
        // Grow blocks only for recordings exceeding the player's order limit.
        guard let size = [64, 128, 256].first(where: { rows.count <= 255 * $0 }) else {
            throw Failure.tooLong
        }
        var patterns: [Pattern] = []
        var orders: [OrderEntry] = []
        for start in stride(from: 0, to: rows.count, by: size) {
            let block = Array(rows[start..<min(start + size, rows.count)])
            if let existing = patterns.first(where: { $0.rows == block }) {
                orders.append(.init(patternID: existing.id))
            } else {
                var pattern = Pattern(id: patterns.count, rowCount: block.count)
                pattern.rows = block
                orders.append(.init(patternID: pattern.id))
                patterns.append(pattern)
            }
        }
        var settings = imported.settings
        settings.hardRestart = .off
        let instruments = grid.tones.map(Instrument.sid)
            + (imported.digi?.sounds.map { Instrument.sample($0.instrument) } ?? [])
        let song = PaulincheSong(title: title, speed: grid.speed, orders: orders, patterns: patterns,
                                 instruments: instruments, soundTarget: .commodoreSID, sidSettings: settings)
        if let error = SIDProgramCompiler.compile(song: song).errors.first { throw Failure.compilation(error) }
        self.song = song
        firstFrame = grid.start
        omittedDigiTriggers = grid.omittedDigis
        omittedLegatos = grid.omittedLegatos
        approximatedSlides = grid.approximatedSlides
    }
}

private extension SIDSongSketch {
    struct Grid {
        let start: Int
        let end: Int
        let speed: Int
        let phase: Int
        var tones: [SIDInstrument]
        var events: [Int: [Int: PatternCell]] = [:]
        var rates: [Int: [Int: Int]] = [:]
        var omittedDigis = 0
        var omittedLegatos = 0
        var approximatedSlides = 0

        init(_ imported: SIDSoundImport) throws {
            let period = SIDTargetProfile.c64PAL.cyclesPerPlayerCall
            tones = imported.sounds.map(\.instrument)
            if !imported.drumResets.isEmpty { tones.append(SIDSoundImport.drumReset) }
            let notes = imported.notes
            let triggers = imported.digi?.triggers ?? []
            end = imported.frameCount
            let first = min(notes.first?.frame ?? end, triggers.first.map { $0.cycle / period } ?? end)
            guard first >= 0, first < end else { throw Failure.noEvents }
            start = first
            let fixed = Self.chooseSpeed(notes, origin: first)
            if fixed == 1, imported.convertedFromNTSC, notes.allSatisfy({ $0.pitchSlides?.isEmpty != false }) {
                speed = 4
                phase = SIDOnsetGrid.phase(notes, origin: first, speed: speed)
            } else if fixed == 1, let interval = SIDOnsetGrid.intervalSpeed(notes.map { ($0.frame, $0.voice) }) {
                speed = interval
                phase = SIDOnsetGrid.phase(notes, origin: first, speed: interval)
            } else {
                speed = fixed
                phase = 0
            }
            for note in notes {
                let voice = note.voice
                guard (0..<3).contains(voice), (first..<end).contains(note.frame),
                      imported.sounds.indices.contains(note.instrument),
                      let pitch = Note(midiNote: note.midiNote), events[note.frame]?[voice] == nil else {
                    throw Failure.invalidEvent
                }
                events[note.frame, default: [:]][voice] = PatternCell(note: pitch, instrument: note.instrument)
                if let release = note.releaseFrame, release < end {
                    guard release > note.frame else { throw Failure.invalidEvent }
                    events[release, default: [:]][voice] = PatternCell(effect: .init(code: EffectCommand.nativeNoteOffCode))
                }
            }
            var next = Array(repeating: end, count: SIDVoiceLayout.chipVoiceCount)
            for note in notes.reversed() {
                let voice = note.voice
                let limit = next[voice]
                next[voice] = note.frame
                if let chord = SIDPerformanceArpeggioFit.chord(for: note, tone: tones[note.instrument], duration: limit - note.frame) {
                    let slot = tones.firstIndex { $0.isSameSound(as: chord) } ?? tones.count
                    if slot < SIDSoundImport.instrumentLimit {
                        if slot == tones.count { tones.append(chord) }
                        events[note.frame]?[voice]?.instrument = slot
                        continue
                    }
                }
                for change in note.legatoNotes ?? [] {
                    let frame = note.frame + change.firstCall
                    guard frame > note.frame, frame < limit, events[frame]?[voice] == nil,
                          frame < (note.releaseFrame ?? limit) || change.continuesAfterRelease == true,
                          let pitch = Note(midiNote: change.midiNote) else {
                        omittedLegatos += 1
                        continue
                    }
                    events[frame, default: [:]][voice] = PatternCell(note: pitch, effect: .init(code: EffectCommand.legatoCode))
                }
                for slide in note.pitchSlides ?? [] {
                    let from = note.frame + slide.firstCall
                    let until = min(limit, note.releaseFrame ?? limit, from + slide.calls)
                    guard from >= note.frame, from < until else { continue }
                    for frame in stride(from: from, to: until, by: max(1, slide.stride ?? 1)) {
                        rates[frame, default: [:]][voice] = slide.rate
                    }
                }
            }
            for reset in imported.drumResets {
                events[reset.frame, default: [:]][reset.voice] = PatternCell(
                    note: Note(midiNote: reset.midiNote), instrument: reset.instrument)
            }
            for trigger in triggers {
                let frame = trigger.cycle / period
                let channel = SIDVoiceLayout.sampleVoiceChannel
                guard (first..<end).contains(frame), let digi = imported.digi,
                      digi.sounds.indices.contains(trigger.sound) else { throw Failure.invalidEvent }
                // The sample channel has one trigger per PAL call. Keep the
                // last one, which interrupts any earlier burst on that call.
                if events[frame]?[channel] != nil { omittedDigis += 1 }
                events[frame, default: [:]][channel] = PatternCell(note: digi.sounds[trigger.sound].instrument.rootNote,
                    instrument: tones.count + trigger.sound)
            }
        }

        static func chooseSpeed(_ notes: [SIDReperformance.Note], origin: Int) -> Int {
            guard !notes.isEmpty else { return 6 }
            for speed in (2...8).reversed() {
                var lastRow = [Int: Int]()
                var delayed = 0
                var fits = true
                for note in notes {
                    let row = (note.frame - origin) / speed
                    let delay = (note.frame - origin) % speed
                    if delay != 0 { delayed += 1 }
                    let release = note.releaseFrame.map { ($0 - origin) / speed }
                    if lastRow[note.voice] == row || (delay != 0 && release == row) {
                        fits = false
                        break
                    }
                    lastRow[note.voice] = release ?? row
                }
                if fits && delayed * 5 <= notes.count { return speed }
            }
            return 1
        }

        mutating func makeRows() -> [PatternRow] {
            var rows: [PatternRow] = []
            let sample = SIDVoiceLayout.sampleVoiceChannel
            var previous = speed
            var base = start
            while base < end {
                let stop = min(end, base + speed + (base == start ? phase : 0))
                defer { base = stop }
                var frame = base
                while frame < stop {
                    var row = PatternRow(channelCount: SIDVoiceLayout.channelCount)
                    for (voice, cell) in events[frame] ?? [:] { row.cells[voice] = cell }
                    var next = frame + 1
                    // Split a row at a sample or legato, or when delay and
                    // cut would need the same effect column.
                    while next < stop {
                        if let changes = events[next] {
                            guard changes.allSatisfy({ voice, cell in
                                voice != sample && cell.effect?.code != EffectCommand.legatoCode
                                    && (row.cells[voice].isEmpty || (cell.note == nil && row.cells[voice].effect == nil))
                            }) else { break }
                            for (voice, cell) in changes {
                                if cell.note != nil { row.cells[voice] = cell }
                                row.cells[voice].effect = .init(code: "E", argument: UInt8((cell.note == nil ? 0xC0 : 0xD0) + next - frame))
                            }
                        }
                        next += 1
                    }
                    let length = next - frame
                    if length != previous {
                        row.cells[sample].effect = .init(code: "F", argument: UInt8(length))
                        previous = length
                    }
                    applySlides(to: &row, frames: frame..<next)
                    rows.append(row)
                    frame = next
                }
            }
            // Fxx persists through an arrangement wrap.
            if previous != speed && rows[0].cells[sample].effect == nil {
                rows[0].cells[sample].effect = .init(code: "F", argument: UInt8(speed))
            }
            return rows
        }

        mutating func applySlides(to row: inout PatternRow, frames: Range<Int>) {
            guard !rates.isEmpty else { return }
            for voice in 0..<SIDVoiceLayout.chipVoiceCount {
                let moves = frames.map { rates[$0]?[voice] ?? 0 }
                guard moves.contains(where: { $0 != 0 }) else { continue }
                // 1xx/2xx rest on tick zero. Preserve the row's total bend
                // as closely as possible without overwriting articulation.
                let ticks = frames.count - 1
                guard ticks > 0, row.cells[voice].effect == nil else { approximatedSlides += 1; continue }
                let rate = Int((Double(moves.reduce(0, +)) / Double(ticks)).rounded()).clamped(to: -255...255)
                if moves[0] != 0 || moves.dropFirst().contains(where: { $0 != rate }) { approximatedSlides += 1 }
                if rate != 0 { row.cells[voice].effect = .init(code: rate > 0 ? "1" : "2", argument: UInt8(abs(rate))) }
            }
        }
    }
}
