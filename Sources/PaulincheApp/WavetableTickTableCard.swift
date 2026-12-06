import PaulincheCore
import SwiftUI

/// Shows an imported per-tick program. The table replaces the modulation
/// settings, so the card says so and offers to drop it.
struct WavetableTickTableCard: View {
    @Bindable var model: PaulincheAppModel
    let instrumentIndex: Int
    let table: WavetableTickTable

    private func text(_ key: String) -> String {
        NSLocalizedString(key, tableName: "Synthesis", bundle: .module, comment: "")
    }

    private var summary: String {
        let ticks = table.entries.count
        let loop = table.loopStart.map { String(format: text("then loops from tick %d"), $0 + 1) }
            ?? text("then holds the last tick")
        return String(format: text("%d ticks of frame, pitch and volume, %@."), ticks, loop)
    }

    var body: some View {
        EditorCard(title: text("Tick Table")) {
            Text(summary)
                .font(.caption)
            Text(text("An imported program that sets the bank frame, the pitch and the volume on every tick. While it is present, the sequence, LFO and envelope settings below do not apply."))
                .font(.caption2).foregroundStyle(.secondary)
            Button(text("Remove Tick Table")) { model.removeWavetableTickTable(at: instrumentIndex) }
        }
    }
}
