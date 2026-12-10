import Foundation
import PaulincheCore

/// Turns player calls and seconds into the short durations the SID editors
/// print next to their register values.
enum SIDCallTime {
    static var callsPerSecond: Double { SIDTargetProfile.c64PAL.playerCallsPerSecond }

    static func seconds(calls: Double) -> Double {
        calls / callsPerSecond
    }

    static func text(seconds: Double) -> String {
        if seconds < 1 {
            AppUnitFormatter.decimal(seconds * 1_000, fractionDigits: 0, unit: "ms")
        } else {
            AppUnitFormatter.decimal(seconds, fractionDigits: seconds < 10 ? 1 : 0, unit: "s")
        }
    }

    static func text(calls: Double) -> String {
        text(seconds: seconds(calls: calls))
    }
}
