import Foundation

/// Lookups in the SID string table.
enum SIDStrings {
    static func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "SID", bundle: .module)
    }
}
