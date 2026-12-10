import PaulincheCore

/// What the realtime engine needs of a song renderer, whichever sound target
/// it plays. The engine picks the renderer once per song and runs its render
/// loop specialized for that type, so nothing here is dispatched per sample.
protocol RealtimeSongRendering: AnyObject {
    var isMetronomeEnabled: Bool { get set }
    var position: PlaybackPosition { get }
    var rowProgress: Double { get }
    var levels: [Double] { get }
    var activeTones: [RealtimePlaybackTone] { get }
    var isFinished: Bool { get }
    var referenceOrigin: PlaybackPosition { get }
    var referenceElapsedSeconds: Double { get }

    func renderStereoOne() -> RealtimeStereoSample
    func nextMetronomeSample() -> Float
    func beginMeteringInterval()
    func setStereoSeparation(_ value: Double)
    func setWavetableHeadroom(_ value: Double)
    func setChannelMix(mutedChannels: Set<Int>, soloedChannels: Set<Int>)
    func setLoopMode(_ mode: LoopMode)
    func setPlaybackRange(startOrder: Int, endOrderExclusive: Int?)
}

extension RealtimeSongRenderer: RealtimeSongRendering {}
extension SIDSongRenderer: RealtimeSongRendering {}
