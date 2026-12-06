import Foundation

/// Plays a TFMX song through the replayer port and Paula, voice by voice,
/// to compare a converted song with the original.
public enum TFMXReferenceRenderer {
    public struct Rendering: Sendable {
        /// One stem per song channel: voices 0-3, or in 7-voice songs voices
        /// 0, 1, 2 and 4-7 (with voice 3, heard until the mixer starts, in
        /// the stem of voice 4).
        public var channels: [[Float]]
        public var sampleRate: Double
        /// Stems on the left side of an Amiga: voices 0 and 3, and in
        /// 7-voice songs the mixed voices, which voice 3 plays.
        public var leftChannels: Set<Int>
        public var variant: String
        /// Seconds into the song where it loops back to, when it loops.
        public var loopStart: Double?
    }

    /// Renders sub-song `subSong` (an index into the song's playable
    /// sub-songs) once through: to its first loop or its end.
    public static func render(mdat: Data, smpl: Data, subSong: Int = 0, sampleRate: Double = 44_100,
                              maximumSeconds: Double = 600) throws -> Rendering {
        let module = try TFMXModule(mdat: mdat, smpl: smpl)
        guard module.subSongs.indices.contains(subSong) else { throw TFMXImportError.noSubSong(subSong) }
        let variant = TFMXVariant.detect(module)
        let paula = TFMXPaula(memory: module.smpl)
        let replayer = TFMXReplayer(module: module, behaviour: TFMXBehaviour(variant, module: module), paula: paula)
        replayer.start(module.subSongs[subSong])

        var voices = Array(repeating: [Float](), count: 8)
        var carry = 0.0
        var frameCount = 0
        let limit = Int(maximumSeconds * sampleRate)
        var sevenVoices = false
        while !replayer.ended, frameCount < limit {
            replayer.tick()
            if replayer.loops > 0 { break }
            sevenVoices = sevenVoices || replayer.sevenVoices
            carry += replayer.tickSeconds() * sampleRate
            let frames = min(Int(carry), limit - frameCount)
            carry -= Double(frames)
            for index in voices.indices { voices[index] += repeatElement(0, count: frames) }
            paula.render(into: &voices, offset: frameCount, frames: frames, sampleRate: sampleRate)
            frameCount += frames
        }

        let channels: [[Float]]
        let left: Set<Int>
        if sevenVoices {
            var mixed = voices[4]
            for index in mixed.indices { mixed[index] += voices[3][index] }
            channels = [voices[0], voices[1], voices[2], mixed, voices[5], voices[6], voices[7]]
            left = [0, 3, 4, 5, 6]
        } else {
            channels = Array(voices[0..<4])
            left = [0, 3]
        }
        return Rendering(channels: channels, sampleRate: sampleRate, leftChannels: left, variant: variant.name,
                         loopStart: replayer.loops > 0 && replayer.loopStart >= 0 ? replayer.loopStart : nil)
    }

    /// The stems mixed to stereo, each side's voices at `separation` (1 =
    /// hard left and right, as on an Amiga).
    public static func stereoMix(_ rendering: Rendering, separation: Float = 0.7) -> (left: [Float], right: [Float]) {
        let count = rendering.channels.map(\.count).max() ?? 0
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        let near = 0.5 + separation / 2, far = 0.5 - separation / 2
        for (index, channel) in rendering.channels.enumerated() {
            let onLeft = rendering.leftChannels.contains(index)
            let (l, r) = onLeft ? (near, far) : (far, near)
            for frame in channel.indices {
                left[frame] += channel[frame] * l * 0.5
                right[frame] += channel[frame] * r * 0.5
            }
        }
        return (left, right)
    }
}
