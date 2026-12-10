/// The machine a song is written for. It selects the instrument kinds a song
/// may hold, the playback kernel and the exporter; it is unrelated to
/// `SongPlaybackMode`, which only picks the OCS effect dialect.
public enum SoundTarget: String, Codable, CaseIterable, Equatable, Sendable {
    case amigaOCS
    case commodoreSID

    /// Whether a song of this target may hold the instrument at all. A SID
    /// song takes chip-voice instruments and the samples of its sample voice;
    /// an OCS song takes everything Paula can play.
    public func accepts(_ instrument: Instrument) -> Bool {
        switch (self, instrument) {
            case (.amigaOCS, .sample), (.amigaOCS, .wavetable): true
            case (.commodoreSID, .sid), (.commodoreSID, .sample): true
            case (.amigaOCS, .sid), (.commodoreSID, .wavetable): false
        }
    }

    /// Tracker channels a song of this target must have, or nil when the
    /// target leaves the count to the song.
    public var fixedChannelCount: Int? {
        switch self {
            case .amigaOCS: nil
            case .commodoreSID: SIDVoiceLayout.channelCount
        }
    }
}

/// Fixed mapping of the four tracker channels of a SID song: channels 0...2
/// drive the chip's three voices, channel 3 is the `$D418` sample voice.
public enum SIDVoiceLayout {
    public static let chipVoiceCount = 3
    public static let sampleVoiceChannel = 3
    public static let channelCount = 4

    public enum Voice: Equatable, Sendable {
        case chip(Int)
        case sample
    }

    public static func voice(forChannel channel: Int) -> Voice? {
        switch channel {
            case 0..<chipVoiceCount: .chip(channel)
            case sampleVoiceChannel: .sample
            default: nil
        }
    }

    /// Whether the instrument can sound on the channel: chip-voice
    /// instruments on the chip voices, samples on the sample voice.
    public static func accepts(_ instrument: Instrument, onChannel channel: Int) -> Bool {
        switch (voice(forChannel: channel), instrument) {
            case (.chip, .sid), (.sample, .sample): true
            default: false
        }
    }
}
