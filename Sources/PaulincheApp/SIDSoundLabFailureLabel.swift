import SwiftUI

/// Why the lab's last recording, command or play did nothing.
struct SIDSoundLabFailureLabel: View {
    var text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}
