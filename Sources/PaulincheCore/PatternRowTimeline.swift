import Foundation

/// Maps fractional pattern rows to playback seconds using the same tempo,
/// speed, and groove rules as the realtime renderer.
public struct PatternRowTimeline: Equatable, Sendable {
    public let rowCount: Int

    private let soundTarget: SoundTarget
    private let tempo: Int
    private let baseSpeed: Int
    private let groove: [Int]
    private let rowStartSeconds: [Double]

    public init(rowCount: Int, song: PaulincheSong) {
        self.rowCount = max(0, rowCount)
        self.soundTarget = song.soundTarget
        self.tempo = song.tempo
        self.baseSpeed = song.speed
        self.groove = song.groove

        var starts = [Double]()
        starts.reserveCapacity(self.rowCount + 1)
        starts.append(0)
        for row in 0..<self.rowCount {
            starts.append(starts[starts.count - 1] + Self.rowDuration(
                soundTarget: song.soundTarget,
                tempo: song.tempo,
                baseSpeed: song.speed,
                groove: song.groove,
                rowStreamIndex: row
            ))
        }
        self.rowStartSeconds = starts
    }

    public func seconds(atRowPosition rawPosition: Double) -> Double {
        guard rawPosition.isFinite else { return 0 }
        let position = max(0, rawPosition)
        let row = Int(floor(position))
        let fraction = position - Double(row)
        let start = secondsAtRowStart(row)
        return start + fraction * duration(ofRow: row)
    }

    public func rowPosition(atSeconds rawSeconds: Double) -> Double {
        guard rawSeconds.isFinite else { return 0 }
        let seconds = max(0, rawSeconds)
        guard seconds > 0 else { return 0 }

        if let patternEnd = rowStartSeconds.last, seconds < patternEnd {
            var lower = 0
            var upper = rowStartSeconds.count - 1
            while lower + 1 < upper {
                let middle = (lower + upper) / 2
                if rowStartSeconds[middle] <= seconds {
                    lower = middle
                } else {
                    upper = middle
                }
            }
            let duration = max(Double.leastNonzeroMagnitude, duration(ofRow: lower))
            return Double(lower) + ((seconds - rowStartSeconds[lower]) / duration)
        }

        var row = rowCount
        var start = rowStartSeconds.last ?? 0
        while true {
            let duration = max(Double.leastNonzeroMagnitude, duration(ofRow: row))
            if seconds < start + duration {
                return Double(row) + ((seconds - start) / duration)
            }
            start += duration
            row += 1
        }
    }

    public func elapsedSeconds(fromRow startRow: Int, toRowPosition position: Double) -> Double {
        max(0, seconds(atRowPosition: position) - seconds(atRowPosition: Double(max(0, startRow))))
    }

    public func rowPosition(startingAtRow startRow: Int, after elapsedSeconds: Double) -> Double {
        let start = seconds(atRowPosition: Double(max(0, startRow)))
        return rowPosition(atSeconds: start + max(0, elapsedSeconds))
    }

    private func secondsAtRowStart(_ row: Int) -> Double {
        let row = max(0, row)
        if rowStartSeconds.indices.contains(row) {
            return rowStartSeconds[row]
        }

        var seconds = rowStartSeconds.last ?? 0
        guard row > rowCount else { return seconds }
        for index in rowCount..<row {
            seconds += duration(ofRow: index)
        }
        return seconds
    }

    private func duration(ofRow row: Int) -> Double {
        Self.rowDuration(
            soundTarget: soundTarget,
            tempo: tempo,
            baseSpeed: baseSpeed,
            groove: groove,
            rowStreamIndex: max(0, row)
        )
    }

    private static func rowDuration(
        soundTarget: SoundTarget,
        tempo: Int,
        baseSpeed: Int,
        groove: [Int],
        rowStreamIndex: Int
    ) -> Double {
        PlaybackTiming.playbackRowSeconds(
            soundTarget: soundTarget,
            tempo: tempo,
            baseSpeed: baseSpeed,
            groove: groove,
            rowStreamIndex: rowStreamIndex
        )
    }
}
