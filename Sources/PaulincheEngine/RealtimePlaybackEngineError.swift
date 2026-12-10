import PaulincheCore

public enum RealtimePlaybackEngineError: Error, Equatable, Sendable {
    /// The engine has no playback backend for the song's sound target.
    case unsupportedSoundTarget(SoundTarget)
}
