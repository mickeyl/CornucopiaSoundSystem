import Foundation
import PaulincheCore

/// Renders exactly one arrangement row of the real song — every effect, the
/// groove phase, and the instrument memory of the rows before it — followed
/// by a short ring-out tail in which no further row fires. This is what the
/// pattern grid's click/row audition plays, so what you hear on a click is
/// bit-for-bit what playback would do on that row.
public enum PatternRowPreviewRenderer {
    public struct Options: Equatable, Sendable {
        public var sampleRate: Double
        public var tailSeconds: Double
        public var fadeOutSeconds: Double

        public init(
            sampleRate: Double = 44_100,
            tailSeconds: Double = 1.2,
            fadeOutSeconds: Double = 0.15
        ) {
            self.sampleRate = max(8_000, sampleRate)
            self.tailSeconds = min(5, max(0, tailSeconds))
            self.fadeOutSeconds = min(1, max(0, fadeOutSeconds))
        }
    }

    /// The mono row preview, or an empty buffer when the row stays silent.
    /// `soloChannel` restricts the render to a single channel (the clicked
    /// cell); nil plays the whole row.
    public static func render(
        song: PaulincheSong,
        order: Int,
        row: Int,
        soloChannel: Int? = nil,
        mutedChannels: Set<Int> = [],
        options: Options = Options()
    ) -> [Float] {
        guard song.orders.indices.contains(order) else { return [] }
        // This renders through the Paula voices. A SID row needs the player
        // kernel and the chip; until its audition exists it stays silent
        // rather than sounding like something the target cannot do.
        guard song.soundTarget == .amigaOCS else { return [] }
        // Pattern-loop mode keeps the renderer alive past the pattern's last
        // row — the wrapped rows are event-suppressed, so the tail of a
        // last-row audition rings out instead of being cut at the song end.
        let renderer = RealtimeSongRenderer(
            song: song,
            sampleRate: options.sampleRate,
            startOrder: order,
            startRow: row,
            loopMode: .pattern,
            mutedChannels: mutedChannels,
            soloedChannels: soloChannel.map { [$0] } ?? [],
            rowEventLimit: 1
        )

        // The audited row's length including EDx-style pattern delays is only
        // known to the renderer, so follow its position instead of
        // pre-computing; the cap covers the one-row pattern whose wrap lands
        // on the start position again (largest delay multiplier is 16).
        let chunkFrames = 512
        let rowSecondsEstimate = PlaybackTiming.playbackRowSeconds(
            tempo: song.tempo,
            baseSpeed: song.speed,
            groove: song.groove,
            rowStreamIndex: row
        )
        let maxRowFrames = Int(options.sampleRate * min(10, (rowSecondsEstimate * 17) + 0.1))
        var buffer: [Float] = []
        buffer.reserveCapacity(Int(options.sampleRate * (1 + options.tailSeconds)))
        let startPosition = renderer.position
        while renderer.position == startPosition, !renderer.isFinished, buffer.count < maxRowFrames {
            buffer.append(contentsOf: renderer.render(frames: chunkFrames))
        }

        let tailFrames = Int(options.sampleRate * options.tailSeconds)
        if tailFrames > 0, !renderer.isFinished {
            buffer.append(contentsOf: renderer.render(frames: tailFrames))
        }

        applyFadeOut(&buffer, frames: Int(options.sampleRate * options.fadeOutSeconds))
        trimTrailingSilence(&buffer)
        return buffer.contains(where: { $0 != 0 }) ? buffer : []
    }

    private static func applyFadeOut(_ buffer: inout [Float], frames: Int) {
        guard frames > 0, !buffer.isEmpty else { return }
        let fadeFrames = min(frames, buffer.count)
        let start = buffer.count - fadeFrames
        for index in 0..<fadeFrames {
            buffer[start + index] *= Float(fadeFrames - index) / Float(fadeFrames)
        }
    }

    private static func trimTrailingSilence(_ buffer: inout [Float], threshold: Float = 0.0005) {
        var lastAudible = -1
        for index in stride(from: buffer.count - 1, through: 0, by: -1) where abs(buffer[index]) > threshold {
            lastAudible = index
            break
        }
        buffer.removeSubrange((lastAudible + 1)..<buffer.count)
    }
}
