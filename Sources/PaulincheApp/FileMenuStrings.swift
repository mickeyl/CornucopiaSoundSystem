import Foundation

/// Lookups in the string table of the File menu and its status lines.
enum FileMenuStrings {
    static func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "FileMenu", bundle: .module)
    }
}
