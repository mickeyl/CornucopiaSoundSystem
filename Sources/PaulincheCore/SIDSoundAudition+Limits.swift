extension SIDSoundAudition {
    /// Why a sound alone on the chip can sound unlike the same sound in the
    /// tune, although its score counts every call as matching.
    public enum Limit: Equatable, Sendable {
        /// The sound is ring modulated or synced by the voice before it,
        /// and that voice is silent here.
        case partnerVoiceMissing
        /// A table that carries on across notes starts from its head here;
        /// in the tune it is wherever earlier notes left it.
        case tablesStartOver
    }

    private static let syncAndRingBits: UInt8 = 0x06

    public static func limits(of sound: SIDSoundImport.Sound) -> [Limit] {
        var limits: [Limit] = []
        if sound.example.frames.contains(where: { $0.voice.control & syncAndRingBits != 0 }) {
            limits.append(.partnerVoiceMissing)
        }
        let instrument = sound.instrument
        if instrument.pulseTable?.continuesAcrossNotes == true
            || instrument.filterProgram?.table?.continuesAcrossNotes == true {
            limits.append(.tablesStartOver)
        }
        return limits
    }
}
