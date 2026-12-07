import Foundation

/// The volume envelope and frequency sequence a note triggers: what a tracker
/// would call its instrument.
struct HippelProgramKey: Hashable, Comparable, CustomStringConvertible, Sendable {
    var envelope: Int
    /// Out-of-range numbers play the player's default sequence.
    var frequency: Int

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.envelope, lhs.frequency) < (rhs.envelope, rhs.frequency)
    }

    var description: String { String(format: "V%02d/F%02d", envelope, frequency) }
}

struct HippelNoteEvent: Equatable, Sendable {
    var row: Int
    var channel: Int
    /// The note byte without its legato bit.
    var note: Int
    /// The position's note transpose in force when the note starts.
    var trackTranspose: Int
    /// Bit-7 notes change the pitch without restarting the program.
    var isLegato: Bool
    var program: HippelProgramKey
    /// Signed portamento speed while the note's info byte has bit 5.
    var portamento: Int?
    /// Percent; 100 is unattenuated.
    var volumeFade: Int
}

/// One pass of a sub-song on a uniform row grid.
struct HippelTimeline: Sendable {
    struct Span: Equatable, Sendable {
        var position: Int
        var firstRow: Int
        var rowCount: Int
    }

    /// A per-channel value that changes when the channel enters a position.
    struct ChannelChange: Equatable, Sendable {
        var row: Int
        var channel: Int
        var value: Int
    }

    var ticksPerRow: Int
    /// Rows at which the row length changes, with the new length in ticks.
    var speedChanges: [Int: Int]
    var rowCount: Int
    var events: [HippelNoteEvent]
    /// The patterns follow the first voice's positions; with drift the other
    /// voices enter theirs on other rows.
    var spans: [Span]
    var transposeChanges: [ChannelChange]
    var fadeChanges: [ChannelChange]
    var voiceCount = HippelModule.channelCount
    /// Player ticks per second at the start.
    var tickRate = 50.0
    /// Rows at which the seven-voice player's tick rate changes, in Hz.
    var tickRateChanges: [Int: Double] = [:]
    /// The first position at which the voices enter on different rows, and
    /// the largest such difference in rows.
    var drift: (position: Int, rows: Int)?

    /// Ticks from the song start to the start of `row`.
    func tick(atRow row: Int) -> Int {
        var ticks = 0
        var length = ticksPerRow
        var current = 0
        for change in speedChanges.sorted(by: { $0.key < $1.key }) where change.key < row {
            ticks += (change.key - current) * length
            current = change.key
            length = change.value
        }
        return ticks + (row - current) * length
    }
}

/// Replays the module's track reader (NostalgicPlayer's `ReadNextRow` for
/// TFMX and `ReadNextRowCoso` for COSO) for one pass of a sub-song.
enum HippelTrackReader {
    private struct Voice {
        var nextPosition: Int
        var track: [UInt8]
        var trackPosition = 0
        var noteTranspose: Int
        var envelopeTranspose: Int8
        var rowCounter = 0
        var rowSpeed = 0
        var previousInfo: UInt8 = 0
        var program = HippelProgramKey(envelope: 0, frequency: 0)
        var volumeFade = 100
    }

    private static let maximumSpeedTicks = 200_000

    static func read(_ module: HippelModule, subSong index: Int) throws -> HippelTimeline {
        guard module.subSongs.indices.contains(index) else {
            throw HippelImportError.missingSubSong(requested: index, available: module.subSongs.count)
        }
        let song = module.subSongs[index]
        let variant = module.variant

        func position(_ number: Int) throws -> [HippelModule.PositionVoice] {
            guard module.positions.indices.contains(number) else { throw HippelImportError.truncated("position \(number)") }
            return module.positions[number]
        }
        func track(_ number: Int) throws -> [UInt8] {
            guard module.tracks.indices.contains(number), !module.tracks[number].isEmpty else {
                throw HippelImportError.truncated("track \(number)")
            }
            return module.tracks[number]
        }

        let voiceCount = module.voiceCount
        let sevenVoices = voiceCount == HippelModule.sevenVoiceCount
        let first = try position(song.startPosition)
        // The seven-voice player enters the start position with its first
        // read, which runs the position's commands.
        var voices = try (0..<voiceCount).map { channel in
            var voice = Voice(nextPosition: song.startPosition + (sevenVoices ? 0 : 1), track: try track(first[channel].track),
                              noteTranspose: Int(first[channel].noteTranspose), envelopeTranspose: first[channel].envelopeTranspose)
            if sevenVoices { voice.trackPosition = voice.track.count }
            return voice
        }
        var speed = song.speed
        var speedChanges: [Int: Int] = [:]
        var tickRate = module.tickRate
        var tickRateChanges: [Int: Double] = [:]
        var events: [HippelNoteEvent] = []
        var transposeChanges: [HippelTimeline.ChannelChange] = []
        var fadeChanges: [HippelTimeline.ChannelChange] = []
        var entryTicks: [[Int: Int]] = Array(repeating: sevenVoices ? [:] : [song.startPosition: 0], count: voiceCount)
        var playOrder = sevenVoices ? [] : [song.startPosition]
        var ended = false
        var tick = 0

        /// The seven-voice player's position commands (`ParsePositionCommand`);
        /// false when the command stops the song.
        func runPositionCommand(_ entry: HippelModule.PositionVoice, voice: inout Voice, channel: Int, number: Int) -> Bool {
            let argument = Int(entry.command & 0x0f)
            switch entry.command & 0xf0 {
                case 0x80:
                    return false
                case 0xd0:
                    // The tempo is the command byte of the next voice, or of
                    // the first voice of the next position.
                    let source = channel + 1 < voiceCount
                        ? module.positions.indices.contains(number) ? module.positions[number][channel + 1] : nil
                        : module.positions.indices.contains(number + 1) ? module.positions[number + 1][0] : nil
                    if let source {
                        let rate = HippelModule.sevenVoiceTickRate(tempo: Int8(bitPattern: source.command))
                        if rate != tickRate {
                            tickRate = rate
                            tickRateChanges[tick] = rate
                        }
                    }
                case 0xe0:
                    if argument > 0, argument != speed {
                        speed = argument
                        speedChanges[tick + 1] = argument
                    }
                case 0xf0:
                    voice.volumeFade = argument == 0 ? 64 : (15 - argument + 1) * 6
                    fadeChanges.append(.init(row: tick, channel: channel, value: voice.volumeFade))
                default:
                    break
            }
            return true
        }

        /// Moves a voice to its next position; false once the pass is over.
        func enterNextPosition(_ voice: inout Voice, channel: Int) throws -> Bool {
            if voice.nextPosition >= song.lastPosition { return false }
            let entry = try position(voice.nextPosition)[channel]
            let previousTranspose = voice.noteTranspose
            voice.noteTranspose = Int(entry.noteTranspose)
            switch module.format {
                case _ where sevenVoices:
                    voice.envelopeTranspose = entry.envelopeTranspose
                    guard runPositionCommand(entry, voice: &voice, channel: channel, number: voice.nextPosition) else { return false }
                case .tfmx:
                    // An envelope transpose of -128 stops the song.
                    if entry.envelopeTranspose == -128 { return false }
                    voice.envelopeTranspose = entry.envelopeTranspose
                case .coso:
                    let command = UInt8(bitPattern: entry.envelopeTranspose)
                    if variant.positionEffects, command > 127 {
                        let argument = Int(command & 0x0f)
                        switch command >> 4 {
                            case 0x0f:
                                voice.volumeFade = argument == 0 ? 100 : (15 - argument + 1) * 6
                                fadeChanges.append(.init(row: tick, channel: channel, value: voice.volumeFade))
                            case 0x08:
                                return false
                            case 0x0e:
                                // The running row keeps its length; the next one uses the new speed.
                                if argument > 0, argument != speed {
                                    speed = argument
                                    speedChanges[tick + 1] = argument
                                }
                            default:
                                break
                        }
                    } else {
                        voice.envelopeTranspose = entry.envelopeTranspose
                    }
            }
            voice.track = try track(entry.track)
            voice.trackPosition = 0
            if voice.noteTranspose != previousTranspose {
                transposeChanges.append(.init(row: tick, channel: channel, value: voice.noteTranspose))
            }
            // A voice that started the song again keeps its first entries.
            if entryTicks[channel][voice.nextPosition] == nil { entryTicks[channel][voice.nextPosition] = tick }
            if channel == 0 { playOrder.append(voice.nextPosition) }
            voice.nextPosition += 1
            return true
        }

        /// SetupEnvelope's choice of envelope and frequency sequence.
        func trigger(_ voice: inout Voice, info: UInt8, previousInfo: UInt8, usesPreviousInfo: Bool) {
            var envelope = Int(UInt8(truncatingIfNeeded: Int(info & 0x1f) + Int(voice.envelopeTranspose)))
            if envelope >= module.envelopes.count { envelope = 0 }
            var frequency = Int(module.envelopes[envelope].frequencyNumber)
            if !variant.frequencyResetCheck || frequency != 0x80 {
                if usesPreviousInfo, info & 0x40 != 0 { frequency = Int(previousInfo) }
            } else {
                // 0x80 continues the running frequency sequence.
                frequency = voice.program.frequency
            }
            voice.program = HippelProgramKey(envelope: envelope, frequency: frequency)
        }

        func readTFMXRow(_ voice: inout Voice, channel: Int) throws -> Bool {
            if voice.trackPosition + 1 >= voice.track.count || voice.track[voice.trackPosition] & 0x7f == 1 {
                guard try enterNextPosition(&voice, channel: channel) else { return false }
            }
            let value = voice.track[voice.trackPosition]
            let note = Int(value & 0x7f)
            if note != 0 {
                let info = voice.track[voice.trackPosition + 1]
                let previousInfo = voice.track[(voice.trackPosition == 0 ? voice.track.count : voice.trackPosition) - 1]
                if value < 0x80 {
                    trigger(&voice, info: info, previousInfo: previousInfo, usesPreviousInfo: variant.frequencyFromPreviousInfo)
                }
                events.append(HippelNoteEvent(
                    row: tick, channel: channel, note: note, trackTranspose: voice.noteTranspose,
                    isLegato: value >= 0x80, program: voice.program,
                    portamento: info & 0x20 != 0 ? Int(Int8(bitPattern: previousInfo)) : nil,
                    volumeFade: voice.volumeFade))
            }
            voice.trackPosition += 2
            return true
        }

        func readCOSORow(_ voice: inout Voice, channel: Int) throws -> Bool {
            voice.rowCounter -= 1
            guard voice.rowCounter < 0 else { return true }
            voice.rowCounter = voice.rowSpeed
            while true {
                let value = voice.trackPosition < voice.track.count ? voice.track[voice.trackPosition] : 0xff
                switch value {
                    case 0xff:
                        guard try enterNextPosition(&voice, channel: channel) else { return false }
                    case 0xfe, 0xfd:
                        guard voice.trackPosition + 1 < voice.track.count else { throw HippelImportError.truncated("track") }
                        voice.rowSpeed = Int(Int8(bitPattern: voice.track[voice.trackPosition + 1]))
                        voice.rowCounter = voice.rowSpeed
                        voice.trackPosition += 2
                        if value == 0xfd { return true }
                    default:
                        guard voice.trackPosition + 1 < voice.track.count else { throw HippelImportError.truncated("track") }
                        let info = voice.track[voice.trackPosition + 1]
                        if info & 0xe0 != 0 {
                            guard voice.trackPosition + 2 < voice.track.count else { throw HippelImportError.truncated("track") }
                            voice.previousInfo = voice.track[voice.trackPosition + 2]
                            voice.trackPosition += 3
                        } else {
                            voice.trackPosition += 2
                        }
                        if value < 0x80 {
                            trigger(&voice, info: info, previousInfo: voice.previousInfo, usesPreviousInfo: true)
                        }
                        events.append(HippelNoteEvent(
                            row: tick, channel: channel, note: Int(value & 0x7f), trackTranspose: voice.noteTranspose,
                            isLegato: value >= 0x80, program: voice.program,
                            portamento: info & 0x20 != 0 ? Int(Int8(bitPattern: voice.previousInfo)) : nil,
                            volumeFade: voice.volumeFade))
                        return true
                }
            }
        }

        func readRow(channel: Int) throws -> Bool {
            module.format == .tfmx
                ? try readTFMXRow(&voices[channel], channel: channel)
                : try readCOSORow(&voices[channel], channel: channel)
        }

        // The pass ends when the first voice wraps. A voice that wraps
        // earlier, because its tracks are shorter, starts the song again like
        // the player does; one that would wrap later is cut there.
        while !ended {
            try Task.checkCancellation()
            guard tick < maximumSpeedTicks else { throw HippelImportError.truncated("song never wraps") }
            for channel in voices.indices {
                if try readRow(channel: channel) { continue }
                guard channel > 0 else {
                    ended = true
                    break
                }
                voices[channel].nextPosition = song.startPosition
                voices[channel].trackPosition = voices[channel].track.count
                voices[channel].rowCounter = 0
                guard try readRow(channel: channel) else { throw HippelImportError.emptySong }
            }
            if !ended { tick += 1 }
        }

        // The wrapping read already belongs to the next pass.
        let speedTicks = tick
        guard speedTicks > 0 else { throw HippelImportError.emptySong }
        events.removeAll { $0.row >= speedTicks }
        transposeChanges.removeAll { $0.row >= speedTicks }
        fadeChanges.removeAll { $0.row >= speedTicks }
        speedChanges = speedChanges.filter { $0.key < speedTicks }
        tickRateChanges = tickRateChanges.filter { $0.key < speedTicks }

        var spans: [HippelTimeline.Span] = []
        var drift: (position: Int, rows: Int)?
        for (index, number) in playOrder.enumerated() {
            let entry = entryTicks[0][number] ?? 0
            let offsets = entryTicks.compactMap { $0[number] }.map { abs($0 - entry) }
            if let largest = offsets.max(), largest > 0 {
                drift = (drift?.position ?? number, max(drift?.rows ?? 0, largest))
            }
            let next = index + 1 < playOrder.count ? (entryTicks[0][playOrder[index + 1]] ?? speedTicks) : speedTicks
            spans.append(.init(position: number, firstRow: entry, rowCount: next - entry))
        }

        // Coarsen the grid to the largest step every row-level change sits
        // on, so voices with long row speeds do not stretch the patterns.
        var step = 0
        for value in events.map(\.row) + spans.flatMap({ [$0.firstRow, $0.rowCount] }) + Array(speedChanges.keys)
            + Array(tickRateChanges.keys) + transposeChanges.map(\.row) + fadeChanges.map(\.row) + [speedTicks]
        {
            step = gcd(step, value)
        }
        let largestSpeed = max(song.speed, speedChanges.values.max() ?? 0)
        step = max(1, step)
        while step > 1, step * largestSpeed > 31 {
            step = (2...step).first { step % $0 == 0 }.map { step / $0 } ?? 1
        }
        func coarse(_ row: Int) -> Int { row / step }
        return HippelTimeline(
            ticksPerRow: song.speed * step,
            speedChanges: Dictionary(uniqueKeysWithValues: speedChanges.map { (coarse($0.key), $0.value * step) }),
            rowCount: speedTicks / step,
            events: events.map { var event = $0; event.row = coarse(event.row); return event },
            spans: spans.map { .init(position: $0.position, firstRow: coarse($0.firstRow), rowCount: max(1, $0.rowCount / step)) },
            transposeChanges: transposeChanges.map { .init(row: coarse($0.row), channel: $0.channel, value: $0.value) },
            fadeChanges: fadeChanges.map { .init(row: coarse($0.row), channel: $0.channel, value: $0.value) },
            voiceCount: voiceCount,
            tickRate: module.tickRate,
            tickRateChanges: Dictionary(uniqueKeysWithValues: tickRateChanges.map { (coarse($0.key), $0.value) }),
            drift: drift.map { ($0.position, $0.rows / step) })
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var (x, y) = (abs(a), abs(b))
        while y != 0 { (x, y) = (y, x % y) }
        return x
    }
}
