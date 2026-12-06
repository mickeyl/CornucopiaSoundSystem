import Foundation

/// Temporary: statistics on how a song's notes play, to design the converter.
public enum TFMXAnalysis {
    public static func analyse(mdat: Data, smpl: Data, subSong: Int, seconds: Double, dumpMacro: Int? = nil) throws -> [String] {
        let module = try TFMXModule(mdat: mdat, smpl: smpl)
        let trace = try TFMXSongTrace(module: module, subSong: subSong, maximumSeconds: seconds)
        var counts: [String: (count: Int, ticks: Int)] = [:]
        var onsets: [Int: Int] = [:]
        var macroKinds: [Int: Set<String>] = [:]
        var dumps: [String] = []
        let voiceCount = trace.sevenVoices ? 8 : 4
        for voice in 0..<voiceCount {
            let notes = trace.events.filter { event in
                guard event.voice == voice, case let .note(_, _, _, _, started) = event.kind else { return false }
                return started
            }
            for (index, note) in notes.enumerated() {
                guard case let .note(_, macro, _, _, _) = note.kind else { continue }
                let end = index + 1 < notes.count ? notes[index + 1].tick : trace.ticks.count
                let range = note.tick..<max(note.tick + 1, end)
                let blocks = trace.blocks[voice].filter { range.contains($0.tick) }
                let starts = blocks.filter(\.started)
                var kind: [String] = []
                if starts.isEmpty {
                    kind.append("no-start")
                } else {
                    onsets[starts[0].tick - note.tick, default: 0] += 1
                    let first = starts[0]
                    let after = blocks.drop { $0 != first }.dropFirst()
                    let regions = Set(after.map { "\($0.lc):\($0.bytes)" })
                    if starts.count > 1 { kind.append("multi-start") }
                    if regions.count > 1 { kind.append("sweep\(min(regions.count, 9))") }
                    if regions.count == 1, let loop = after.first {
                        let silent = (0..<Int(loop.bytes)).allSatisfy {
                            let address = Int(loop.lc) + $0
                            return address >= module.smpl.count || module.smpl[address] == 0
                        }
                        kind.append(silent ? "one-shot" : loop.lc == first.lc && loop.bytes == first.bytes ? "loop-all" : "loop")
                    }
                    if regions.isEmpty { kind.append("single") }
                }
                let states = range.map { trace.states[voice][$0] }
                if macro == dumpMacro {
                    dumps.append("v\(voice) t\(note.tick) \(note.kind) " + kind.joined(separator: " ") + "\n    P "
                        + states.map { $0.dma ? "\($0.period)" : "-" }.joined(separator: " ") + "\n    V "
                        + states.map { "\($0.volume)" }.joined(separator: " ") + "\n    B "
                        + blocks.map { "\($0.tick - note.tick):\(String($0.lc, radix: 16)):\($0.bytes)\($0.started ? "*" : "")" }.joined(separator: " "))
                }
                let audible = states.filter { $0.dma && $0.volume > 0 }
                let periods = Set(audible.map(\.period))
                let volumes = Set(audible.map(\.volume))
                kind.append(periods.count <= 1 ? "pitch-const" : periods.count <= 3 ? "pitch-few" : "pitch-vary")
                kind.append(volumes.count <= 1 ? "vol-const" : "vol-vary")
                let key = kind.joined(separator: " ")
                counts[key, default: (0, 0)].count += 1
                counts[key, default: (0, 0)].ticks += range.count
                macroKinds[macro, default: []].insert(kind.prefix(kind.count - 2).joined(separator: " "))
            }
        }
        let total = max(1, counts.values.reduce(0) { $0 + $1.ticks })
        var lines = ["ticks \(trace.ticks.count), rows \(trace.rowTicks.count), \(trace.sevenVoices ? 7 : 4) voices"]
        for (key, value) in counts.sorted(by: { $0.value.ticks > $1.value.ticks }) {
            lines.append(String(format: "  %5.1f%% %5d  %@", 100 * Double(value.ticks) / Double(total), value.count, key))
        }
        lines.append("  onsets " + onsets.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: " "))
        for (macro, kinds) in macroKinds.sorted(by: { $0.key < $1.key }) {
            lines.append(String(format: "  macro %02X: ", macro) + kinds.sorted().joined(separator: " | "))
        }
        return lines + dumps.prefix(40)
    }

    /// Ticks per kind of sound, over the song's notes as the converter sees them.
    public static func classify(mdat: Data, smpl: Data, subSong: Int, seconds: Double) throws -> [String] {
        let module = try TFMXModule(mdat: mdat, smpl: smpl)
        let trace = try TFMXSongTrace(module: module, subSong: subSong, maximumSeconds: seconds)
        let (notes, lead) = TFMXSongBuilder.instances(trace)
        var onsets: [Int: Int] = [:]
        for note in notes { if let onset = note.onset { onsets[onset, default: 0] += 1 } }
        var ticks: [String: Int] = [:]
        for note in notes {
            let states = trace.states[note.voice]
            guard let onset = note.onset else {
                let tick = min(note.end - 1, note.tick + lead)
                let audible = (tick..<note.end).contains { states[$0].dma && states[$0].volume > 0 }
                ticks[audible ? "no-start" : "no-start-silent", default: 0] += note.end - note.tick
                continue
            }
            let start = note.tick + onset
            let blocks = trace.blocks[note.voice].filter { $0.tick >= start && $0.tick < note.end }
            let starts = blocks.filter(\.started).count
            let reloads = blocks.filter { !$0.started }
            let regions = Set(reloads.map { "\($0.lc):\($0.bytes)" })
            let longest = reloads.map(\.bytes).max() ?? 0
            let audible = (start..<note.end).filter { states[$0].dma && states[$0].volume > 0 }
            // The first audible tick may still show the note before.
            let periods = Set(audible.dropFirst().map { states[$0].period })
            var kind = starts > 1 ? "multi" : regions.count > 1 ? (longest <= 512 ? "sweep-short" : "sweep-long")
                : regions.isEmpty ? "single" : (longest <= 512 ? "loop-short" : "loop-long")
            if periods.count > 1 {
                let sequence = audible.dropFirst().map { states[$0].period }
                var counts: [Int: Int] = [:]
                for period in sequence { counts[period, default: 0] += 1 }
                let main = counts.max { ($0.value, -$0.key) < ($1.value, -$1.key) }!.key
                let cents = sequence.map { abs(1200 * log2(Double($0) / Double(main))) }.max() ?? 0
                var turns = 0, direction = 0
                for (a, b) in zip(sequence, sequence.dropFirst()) where a != b {
                    let d = b > a ? 1 : -1
                    if direction != 0, d != direction { turns += 1 }
                    direction = d
                }
                let changes = zip(sequence, sequence.dropFirst()).filter { $0 != $1 }.count
                let shape = turns == 0 ? "slide" : turns >= 2 && cents < 150 && periods.count >= 3 ? "vibrato"
                    : periods.count <= 4 && cents >= 50 ? "steps" : "other"
                kind += " pitch-\(shape)" + (cents < 10 ? "<10c" : cents < 50 ? "<50c" : cents < 200 ? "<200c" : ">200c")
                _ = changes
            }
            ticks[kind, default: 0] += note.end - start
        }
        let total = max(1, ticks.values.reduce(0, +))
        return ["lead \(lead), onsets " + onsets.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: " ")]
            + ticks.sorted { $0.value > $1.value }.map { String(format: "%6.2f%% %7d %@", 100 * Double($0.value) / Double(total), $0.value, $0.key) }
    }
}
