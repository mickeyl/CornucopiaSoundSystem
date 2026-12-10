import Foundation
import PaulincheCore

/// The one-line description of a SID instrument shown in instrument lists and
/// the editor header.
enum SIDInstrumentSummary {
    static func label(for instrument: SIDInstrument) -> String {
        let count = instrument.sequence.steps.count
        let unit = count == 1
            ? String(localized: "step", table: "SID", bundle: .module)
            : String(localized: "steps", table: "SID", bundle: .module)
        let steps = AppUnitFormatter.integer(count, unit: unit)
        return String(localized: "SID voice, \(steps)", table: "SID", bundle: .module)
    }
}
