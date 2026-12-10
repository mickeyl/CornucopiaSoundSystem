import PaulincheCore

extension SoundTarget {
    /// The machine a song of this target plays on, short enough for a badge.
    var platformBadge: String {
        switch self {
            case .amigaOCS: FileMenuStrings.text("AMIGA")
            case .commodoreSID: FileMenuStrings.text("C64")
        }
    }
}
