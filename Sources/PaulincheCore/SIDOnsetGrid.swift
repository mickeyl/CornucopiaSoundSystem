/// Infer a common row length even when a player inserts a tick between
/// sections. Only use this fallback if the fixed-origin grid did not fit.
enum SIDOnsetGrid {
    static func intervalSpeed(_ onsets: [(frame: Int, voice: Int)]) -> Int? {
        var previous: [Int: Int] = [:]
        var gaps: [Int] = []
        for onset in onsets {
            if let last = previous[onset.voice] { gaps.append(onset.frame - last) }
            previous[onset.voice] = onset.frame
        }
        guard gaps.count >= 12 else { return nil }
        return (2...8).reversed().first { speed in
            gaps.filter { $0.isMultiple(of: speed) }.count * 5 >= gaps.count * 4
        }
    }

    /// One longer opening row can put the whole song on a better grid.
    /// Prefer avoiding shared effect columns to avoiding delayed attacks.
    static func phase(_ notes: [SIDReperformance.Note], origin: Int, speed: Int) -> Int {
        var best = (conflicts: Int.max, delays: Int.max)
        var phase = 0
        for offset in 0..<speed {
            var last: [Int: Int] = [:]
            var conflicts = 0
            var delays = 0
            func row(_ frame: Int) -> Int { max(0, frame - origin - offset) / speed }
            for note in notes {
                let index = row(note.frame)
                let delayed = note.frame != origin + index * speed + (index == 0 ? 0 : offset)
                let release = note.releaseFrame.map(row)
                if delayed { delays += 1 }
                if last[note.voice] == index || (delayed && release == index) { conflicts += 1 }
                last[note.voice] = release ?? index
            }
            if (conflicts, delays) < best {
                best = (conflicts, delays)
                phase = offset
            }
        }
        return phase
    }
}
