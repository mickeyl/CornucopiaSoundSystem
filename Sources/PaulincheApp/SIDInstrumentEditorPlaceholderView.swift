import SwiftUI

/// Stands in for the SID instrument editor until the SID kernel and chip
/// runtime can audition what it edits.
struct SIDInstrumentEditorPlaceholderView: View {
    var body: some View {
        ContentUnavailableView(
            String(localized: "SID Instrument", table: "SID", bundle: .module),
            systemImage: "waveform.path",
            description: Text(String(localized: "This instrument belongs to a C64 SID song. Its editor is not available in this version.", table: "SID", bundle: .module))
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
