import Foundation
import PaulincheCore

public struct PlaybackTimelineEntry: Equatable, Sendable {
    public var startTime: Double
    public var endTime: Double
    public var order: Int
    public var row: Int

    public init(startTime: Double, endTime: Double, order: Int, row: Int) {
        self.startTime = startTime
        self.endTime = endTime
        self.order = order
        self.row = row
    }
}

public enum PlaybackTimelineBuilder {
    public static func build(
        song: PaulincheSong,
        maxSeconds: Double = 300,
        sampleRate: Double? = nil,
        followsPatternFlow: Bool = true
    ) -> [PlaybackTimelineEntry] {
        guard maxSeconds > 0 else { return [] }
        var entries: [PlaybackTimelineEntry] = []
        var tempo = song.tempo
        var speed = song.speed
        var time = 0.0
        var rowStreamIndex = 0
        var orderIndex = 0
        var rowIndex = 0
        var repetition = 0
        var repeatCounterOrder = -1
        var playsRemaining = 0
        var loopStart = 0
        var loopRemaining: Int?
        let modulation = SongBankModulationPlan(song: song)
        let patterns = Dictionary(song.patterns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Bound backward Bxx jumps as well as malformed, zero-duration songs.
        while song.orders.indices.contains(orderIndex), time < maxSeconds, entries.count < 100_000 {
            guard let pattern = patterns[song.orders[orderIndex].patternID],
                  pattern.rows.indices.contains(rowIndex) else { break }
            let row = pattern.rows[rowIndex]
            applyTimingEffects(row: row, tempo: &tempo, speed: &speed)
            let streamIndex = modulation.rowStreamIndex(order: orderIndex, repetition: repetition, row: rowIndex)
                ?? rowStreamIndex
            var duration = PlaybackTiming.playbackRowSeconds(
                soundTarget: song.soundTarget, tempo: tempo, baseSpeed: speed, groove: song.groove, rowStreamIndex: streamIndex
            )
            if let sampleRate, sampleRate > 0 {
                duration = Double(max(1, Int(duration * sampleRate))) / sampleRate
            }
            var delay = 1
            var jump: Int?
            var patternBreak: Int?
            var loopDestination: Int?
            var foundDelay = false
            for cell in row.cells where followsPatternFlow {
                guard let effect = cell.effect else { continue }
                switch effect.code.uppercased() {
                    case "B": jump = Int(effect.argument)
                    case "D": patternBreak = min(63, Int(effect.argument >> 4) * 10 + Int(effect.argument & 15))
                    case "E":
                        let value = Int(effect.argument & 15)
                        if effect.argument >> 4 == 14, !foundDelay {
                            delay = value + 1
                            foundDelay = true
                        }
                        if effect.argument >> 4 == 6, loopDestination == nil {
                            if value == 0 {
                                loopStart = rowIndex
                            } else {
                                if loopRemaining == nil { loopRemaining = value }
                                if let remaining = loopRemaining, remaining > 0 {
                                    loopRemaining = remaining - 1
                                    loopDestination = loopStart
                                } else {
                                    loopRemaining = nil
                                }
                            }
                        }
                    default: break
                }
            }
            duration *= Double(delay)
            entries.append(PlaybackTimelineEntry(
                startTime: time, endTime: time + duration, order: orderIndex, row: rowIndex
            ))
            time += duration
            rowStreamIndex = streamIndex + 1
            if let loopDestination {
                rowIndex = min(max(0, loopDestination), pattern.rows.count - 1)
                continue
            }
            if jump != nil || patternBreak != nil {
                orderIndex = min(max(0, jump ?? (orderIndex + 1)), song.orders.count)
                let count = song.orders.indices.contains(orderIndex)
                    ? patterns[song.orders[orderIndex].patternID]?.rows.count ?? 0 : 0
                rowIndex = min(max(0, patternBreak ?? 0), max(0, count - 1))
                repetition = 0
                continue
            }
            rowIndex += 1
            if rowIndex >= pattern.rows.count {
                rowIndex = 0
                if repeatCounterOrder != orderIndex {
                    repeatCounterOrder = orderIndex
                    playsRemaining = song.repeatCount(forOrder: orderIndex)
                }
                playsRemaining -= 1
                if playsRemaining > 0 {
                    repetition += 1
                } else {
                    repetition = 0
                    orderIndex += 1
                }
            }
        }
        return entries
    }

    public static func entry(at time: Double, in timeline: [PlaybackTimelineEntry]) -> PlaybackTimelineEntry? {
        timeline.last { time >= $0.startTime && time < $0.endTime } ?? timeline.last
    }

    private static func applyTimingEffects(row: PatternRow, tempo: inout Int, speed: inout Int) {
        for cell in row.cells {
            guard let effect = cell.effect, effect.code.uppercased() == "F" else { continue }
            let value = Int(effect.argument)
            guard value > 0 else { continue }
            if value <= 31 {
                speed = value
            } else {
                tempo = value
            }
        }
    }
}
