import Foundation
import PaulincheCore

/// Editable native projects shipped with the app, including all instrument data.
public enum BundledDemoProject: String, CaseIterable, Sendable {
    case vectorFlight = "Vector Flight"
    case glassTide = "Glass Tide"
    case tiedLines = "Tied Lines"
    case pulseRunner = "Pulse Runner"
    case glidePath = "Glide Path"
    case ringStation = "Ring Station"
    case digiBreak = "Digi Break"

    public static func projects(for soundTarget: SoundTarget) -> [BundledDemoProject] {
        allCases.filter { $0.soundTarget == soundTarget }
    }

    public var soundTarget: SoundTarget {
        switch self {
            case .vectorFlight, .glassTide, .tiedLines: .amigaOCS
            case .pulseRunner, .glidePath, .ringStation, .digiBreak: .commodoreSID
        }
    }

    /// What each project demonstrates, for menu help and status lines.
    public var summary: String {
        switch self {
            case .vectorFlight: "Song bank motion and hybrid drums"
            case .glassTide: "Sample-window banks scanning computed PCM"
            case .tiedLines: "Legato ties next to retriggers and glides"
            case .pulseRunner: "C64: pulse-width lead, filter-swept bass, drums and chords on one voice"
            case .glidePath: "C64: one theme played plain, glided, tied and bent by the effect column"
            case .ringStation: "C64: ring-modulated bells, a hard-sync sweep, order repeats and jumps"
            case .digiBreak: "C64: sampled drums and a looped choir on the fourth voice"
        }
    }

    public func loadSong() throws -> PaulincheSong {
        guard let url = Bundle.module.url(forResource: rawValue, withExtension: "paulinche") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try PaulincheProjectCodec.decode(Data(contentsOf: url))
    }
}
