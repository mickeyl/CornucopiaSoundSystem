import PaulincheCore

/// Small SID songs for compiler and kernel tests: one 16-row pattern unless a
/// test replaces the arrangement.
enum SIDSongFixture {
    static let sample = Instrument.sample(SampleInstrument(
        name: "Kick",
        metadata: SampleMetadata(frameCount: 4, sampleRate: 8_000, channelCount: 1),
        frames: [0.5, -0.5, 0.25, -0.25]
    ))

    static func song(
        instruments: [Instrument],
        speed: Int = 6,
        groove: [Int] = [],
        settings: SIDSongSettings = SIDSongSettings()
    ) -> PaulincheSong {
        PaulincheSong(
            title: "Fixture",
            speed: speed,
            groove: groove,
            patterns: [Pattern(id: Pattern.defaultID, rowCount: 16)],
            instruments: instruments,
            soundTarget: .commodoreSID,
            sidSettings: settings
        )
    }
}
