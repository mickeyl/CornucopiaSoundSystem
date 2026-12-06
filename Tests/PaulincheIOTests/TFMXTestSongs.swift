import Foundation
@testable import PaulincheIO

/// Tiny TFMX songs built in memory, each exercising a few replayer
/// features. A Swift port of the self-test songs of TFMXreplay by James
/// Chapman (`tests/selftest.py`, MIT licence).
enum TFMXTestSongs {
    static let idle = 0xFF00
    /// The track keeps its pattern running.
    static let keep = 0x8000
    static let stop = long(0x07)
    static let hold = long(0xF3, 0x7F) + long(0xF0)

    /// The variants the songs are traced with, in the order of the expected traces.
    static let variants = ["pro", "turrican2", "t3small", "hexuma", "gemx", "masterblazer", "1.5", "xout", "rocknroll"]

    // MARK: - Building songs

    static func long(_ b0: Int, _ b1: Int = 0, _ b2: Int = 0, _ b3: Int = 0) -> [UInt8] {
        [b0, b1, b2, b3].map { UInt8($0 & 0xFF) }
    }

    /// A command with a 16-bit argument in b2 and b3.
    static func long(_ b0: Int, _ b1: Int, word: Int) -> [UInt8] {
        long(b0, b1, word >> 8, word)
    }

    /// Pattern numbers, or whole track words such as `keep`.
    static func track(_ tracks: Int...) -> [Int] {
        tracks.map { $0 < 0x80 ? $0 << 8 : $0 } + Array(repeating: idle, count: 8 - tracks.count)
    }

    static func command(_ command: Int, _ w3: Int = 0, _ w4: Int = 0) -> [Int] {
        [0xEFFE, command, w3, w4, 0, 0, 0, 0]
    }

    private static func be16(_ value: Int) -> [UInt8] { [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)] }
    private static func be32(_ value: Int) -> [UInt8] { be16(value >> 16) + be16(value) }

    /// `lines`: trackstep lines of 8 words. `subSongs`: (start, end, tempo)
    /// for each, or nil for one sub-song of every line.
    static func song(
        _ lines: [[Int]], _ patterns: [[UInt8]], _ macros: [[UInt8]], tempo: Int = 0,
        magic: String = "TFMX-SONG ", packed: Bool = false, subSongs: [(Int, Int, Int)]? = nil
    ) -> Data {
        var header = [UInt8](repeating: 0, count: 0x200)
        let magicBytes = Array(magic.utf8)
        header.replaceSubrange(0..<magicBytes.count, with: magicBytes)
        if magic != "TFMX " {
            let text = Array("TFMXreplay test".utf8)
            header.replaceSubrange(0x10..<0x10 + text.count, with: text)
        }
        for (index, entry) in (subSongs ?? [(0, lines.count - 1, tempo)]).enumerated() {
            header.replaceSubrange(0x100 + 2 * index..<0x102 + 2 * index, with: be16(entry.0))
            header.replaceSubrange(0x140 + 2 * index..<0x142 + 2 * index, with: be16(entry.1))
            header.replaceSubrange(0x180 + 2 * index..<0x182 + 2 * index, with: be16(entry.2))
        }
        let base = packed ? 0x200 : 0x800
        var body = lines.flatMap { $0.flatMap(be16) }
        var patternAt: [Int] = [], macroAt: [Int] = []
        for pattern in patterns {
            patternAt.append(base + body.count)
            body += pattern
        }
        for macro in macros {
            macroAt.append(base + body.count)
            body += macro
        }
        func table(_ offsets: [Int]) -> [UInt8] {
            (offsets + Array(repeating: 0, count: 128 - offsets.count)).flatMap(be32)
        }
        if packed {
            header.replaceSubrange(0x1D0..<0x1DC, with: be32(base) + be32(base + body.count) + be32(base + body.count + 0x200))
            return Data(header + body + table(patternAt) + table(macroAt))
        }
        // The tables at 0x400 and 0x600.
        return Data(header + [UInt8](repeating: 0, count: 0x200) + table(patternAt) + table(macroAt) + body)
    }

    /// Silence, a square wave at 4, a saw at $44, and a ramp for SID at $404, past its buffers.
    static func samples() -> Data {
        var data = [UInt8](repeating: 0, count: 0x600)
        for index in 0..<64 { data[4 + index] = index < 32 ? 0x40 : 0xC0 }
        for index in 0..<64 { data[0x44 + index] = UInt8((4 * index - 128) & 0xFF) }
        for index in 0..<256 { data[0x404 + index] = UInt8(index) }
        return Data(data)
    }

    static func sound(_ b1: Int = 0, volume: Int = 0x30, note: Int = 0x18, begin: Int = 4, length: Int = 32) -> [UInt8] {
        long(0x00, b1) + long(0x02, 0, word: begin) + long(0x03, 0, word: length) + long(0x0E, 0, 0, volume)
            + long(0x09, note) + long(0x01)
    }

    static func wait(_ ticks: Int = 0) -> [UInt8] { long(0x04, 0, word: ticks) }
    static func volume(_ value: Int) -> [UInt8] { long(0x0E, 0, 0, value) }

    static func note(_ macro: Int, _ voice: Int = 0, velocity: Int = 0xF, number: Int = 0x18, finetune: Int = 0) -> [UInt8] {
        long(number, macro, velocity << 4 | voice, finetune)
    }

    static func rows(_ count: Int) -> [UInt8] { long(0xF3, count - 1) }

    static func one(_ pattern: [UInt8], _ macros: [[UInt8]], tempo: Int = 0) -> Data {
        song([track(0)], [pattern], macros, tempo: tempo)
    }

    // MARK: - The songs, with the ticks each is traced for

    /// A held note, a deferred cut, an immediate cut, then a note with finetune on another voice.
    static func retrigger() -> (Data, Int) {
        let plain = sound() + stop
        let deferred = long(0x00, 1) + long(0x02, 0, 0, 4) + long(0x03, 0, 0, 32) + long(0x0D, 0, 0, 0x14) + long(0x08)
            + long(0x01) + stop
        let keeps = long(0x13) + long(0x02, 0, 0, 0x44) + long(0x03, 0, 0, 16) + volume(0x28) + long(0x08, 2) + long(0x01) + stop
        let pattern = note(0) + rows(4) + note(1, velocity: 5) + rows(4) + note(2) + rows(4) + note(0, 1, finetune: 0x20)
            + rows(4) + hold
        return (one(pattern, [plain, deferred, keeps]), 32)
    }

    /// Volume markers either side of each command show whether it ended the tick.
    static func tickEnders() -> (Data, Int) {
        var macro = sound(1) + wait(1)
        let commands = [wait(), long(0x08), long(0x09, 0x18), long(0x17, 0, 0x01, 0xAC), long(0x1F), long(0x13), long(0x0D, 0, 0, 0x10)]
        for (index, command) in commands.enumerated() {
            macro += volume(0x10 + 2 * index) + command + volume(0x11 + 2 * index) + wait()
        }
        return (one(note(0) + hold, [macro + stop]), 30)
    }

    static func effects() -> (Data, Int) {
        let vibrato = sound() + long(0x0C, 6, 0, 0x10) + stop
        let uneven = sound() + long(0x0C, 5, 0, 0xFC) + stop
        let slide = sound() + wait(2) + long(0x0B, 1, 0, 0x10) + long(0x09, 0x20) + stop
        let envelope = sound() + long(0x0F, 4, 1, 0x10) + stop
        let pattern = note(0) + note(1, 1) + note(2, 2) + note(3, 3) + rows(10) + long(0xC0 + 0x20, 2, 0, 8)
            + long(0xC0 + 0x10, 1, 1, 8) + long(0xF7, 3, 0x20, 0x30) + long(0xF6, 8, 3, 8) + hold
        return (one(pattern, [vibrato, uneven, slide, envelope]), 60)
    }

    static func sampleCommands() -> (Data, Int) {
        let sweep = sound() + long(0x11, 3, 0, 2) + wait(8) + long(0x18, 0, 0, 16) + wait(3) + long(0x12, 0, 0xFF, 0xF8)
            + wait(3) + long(0x19) + stop
        let once = sound() + long(0x11, 0, 0, 4) + wait(3) + long(0x03, 0, 0, 0) + wait(3) + long(0x0A) + stop
        let dmaWait = sound(length: 8) + long(0x1A, 0, 0, 0) + volume(0x10) + long(0x1A, 0, 0, 2) + volume(0x20)
            + long(0x1A, 0, 0, 1) + stop
        return (one(note(0) + note(1, 1) + note(2, 2) + hold, [sweep, once, dmaWait]), 40)
    }

    static func loops() -> (Data, Int) {
        let macroLoop = sound() + wait() + volume(0x10) + wait() + volume(0x11) + wait() + long(0x05, 2, 0, 7) + volume(0x30) + stop
        // A 14 with a timeout inside a 10 loop: the two share one counter.
        let shared = sound() + volume(0x12) + long(0x14, 0, 0, 3) + volume(0x13) + wait() + long(0x10, 2, 0, 6)
            + volume(0x31) + stop
        let pattern = note(0) + note(1, 1) + rows(2) + long(0xF1, 2, 0, 2) + rows(1) + long(0xF5, 0, 1) + long(0xF0)
        let stopping = long(0xF3, 3) + long(0xF0)
        let lines = [track(0), track(1), command(1, 1, 2), command(1, 0, 1), command(0)]
        return (song(lines, [pattern, stopping], [macroLoop, shared]), 80)
    }

    static func keyUp() -> (Data, Int) {
        let macro = sound() + volume(0x10) + long(0x14) + volume(0x30) + stop
        return (one(note(0) + rows(2) + long(0xF5) + hold, [macro], tempo: 2), 20)
    }

    static func macroFlow() -> (Data, Int) {
        let target = volume(0x21) + wait() + volume(0x22) + long(0x16) + volume(0x23) + stop
        let gosub = sound() + long(0x15, 1) + volume(0x24) + wait() + long(0x06, 1, 0, 2) + stop
        let split = sound() + long(0x1C, 0x10, 0, 8) + volume(0x25) + wait() + volume(0x26) + long(0x1D, 0x30, 0, 12)
            + volume(0x27) + wait() + volume(0x28) + long(0x21, 3, 3, 0) + stop
        let other = sound(note: 0x20) + long(0x1F) + stop
        return (one(note(0) + note(2, 1) + hold, [gosub, target, split, other]), 30)
    }

    static func patternFlow() -> (Data, Int) {
        let first = note(0) + rows(1) + long(0xF2, 1, 0, 1) + long(0xFF)
        let second = long(0xFF) + note(0, 1) + rows(1) + long(0xF8, 2, 0, 0) + long(0xFD, 0, 0, 1) + long(0xFC, 1, 2, 3)
            + note(0, 2) + rows(2) + note(0, 2) + rows(1) + long(0xFB, 3, 2, 0) + rows(3) + long(0xF0)
        let sub = note(0, 3) + rows(1) + long(0xF9)
        let played = note(0, 3, number: 0x20) + long(0xF4)
        return (song([track(0), track(keep, 0)], [first, second, sub, played], [sound() + stop]), 30)
    }

    static func fades() -> (Data, Int) {
        let lines = [command(4, 2, 0x10), track(0), command(4, 0, 0x30), track(0, 1), command(4, 1, 0x40), track(0)]
        let fade = long(0xFA, 1, 0, 0x08) + rows(6) + long(0xF0)
        return (song(lines, [note(0) + rows(8) + long(0xF0), fade], [sound() + long(0x0D, 0, 0, 0xE8) + stop]), 60)
    }

    static func tempoChange() -> (Data, Int) {
        let lines = [track(0), command(2, 1), track(0), command(2, 0, 125), track(0), command(0)]
        return (song(lines, [note(0) + rows(3) + long(0xF0)], [sound() + stop], tempo: 125), 50)
    }

    static func songEnd() -> (Data, Int) {
        (one(note(0) + rows(2) + long(0xF4), [sound() + stop]), 140)
    }

    static func sid() -> (Data, Int) {
        let macro = long(0x29, 1) + long(0x22, 0, word: 0x404) + long(0x23, 0x20, 0, 0x0F) + long(0x24, 0, 0x01, 0x00)
            + long(0x25, 4, 0x10, 0x00) + long(0x26, 0, 0, 0x40) + long(0x27, 3, 0, 0x10) + long(0x28, 2, 0x10, 0x08)
            + sound() + wait(8) + long(0x29, 0) + long(0x19) + stop
        return (one(note(0, 1) + hold, [macro]), 16)
    }

    static func sevenVoice() -> (Data, Int) {
        let lines = [command(3, 0xFF00, 0x00EE), track(0), command(3, 0xFF00, 0x0010), track(0)]
        let pattern = note(0, 0) + note(0, 4) + note(1, 5, number: 0x1C) + note(2, 6) + note(1, 7) + rows(8)
            + long(0xF5, 0, 4) + rows(4) + long(0xF0)
        let vibrato = sound(length: 64) + long(0x0C, 6, 0, 0x10) + long(0x14) + long(0x13) + stop
        let macros = [sound(length: 64) + stop, vibrato, sound(volume: 0x40, length: 16) + long(0x0F, 2, 2, 0x10) + stop]
        return (song(lines, [pattern], macros), 40)
    }

    static let all: [(name: String, build: @Sendable () -> (Data, Int))] = [
        ("retrigger", retrigger), ("tick_enders", tickEnders), ("effects", effects), ("sample_commands", sampleCommands),
        ("loops", loops), ("key_up", keyUp), ("macro_flow", macroFlow), ("pattern_flow", patternFlow), ("fades", fades),
        ("tempo_change", tempoChange), ("song_end", songEnd), ("sid", sid), ("seven_voice", sevenVoice),
    ]

    // MARK: - Songs that decide the detected variant

    static let plain = note(0) + long(0xF0)
    static let waits = long(0x98, 0, 0xF0, 3) + long(0xF0)

    static func oneWith(_ pattern: [UInt8], magic: String = "TFMX-SONG ", packed: Bool = false) -> Data {
        song([track(0)], [pattern], [sound() + stop], magic: magic, packed: packed)
    }

    static let detection: [(name: String, build: @Sendable () -> Data)] = [
        ("rocknroll", { oneWith(plain, magic: "TFMX ") }),
        ("masterblazer", { oneWith(waits, magic: "tfmxsong") }),
        ("7v", { song([command(3, 0xFF00, 0), track(0)], [waits], [sound() + stop]) }),
        ("gemx", { song([track(0)], [waits], Array(repeating: long(0x00, 0, 0, 0x10) + stop, count: 10)) }),
        ("packed", { oneWith(waits, packed: true) }),
        ("xout", { oneWith(plain) }),
        ("1.5", { oneWith(waits) }),
    ]

    /// The trace of a song as TFMXreplay's self-test prints it: every variant in turn.
    static func trace(_ name: String, _ build: () -> (Data, Int)) throws -> String {
        let (mdat, ticks) = build()
        var out = ""
        for variant in variants {
            out += "== \(variant)\n" + (try TFMXTrace.trace(mdat: mdat, smpl: samples(), ticks: ticks, variant: variant))
        }
        if name == "seven_voice" {
            out += "== mix\n" + (try TFMXTrace.trace(mdat: mdat, smpl: samples(), ticks: ticks, variant: "pro", mode: "mix"))
        }
        return out
    }
}
