import SwiftUI

struct KeyboardShortcutsView: View {
    @State private var selectedScope: ShortcutOverviewScope = .all

    private var visibleSections: [ShortcutOverviewSection] {
        ShortcutOverviewContent.sections.filter { section in
            selectedScope == .all || section.scope == selectedScope
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ShortcutOverviewToggleBar(selectedScope: $selectedScope)

            Divider()

            List {
                ForEach(visibleSections) { section in
                    Section {
                        ForEach(section.items) { item in
                            ShortcutOverviewRow(item: item)
                        }
                    } header: {
                        Label(section.title, systemImage: section.systemImage)
                            .font(.headline)
                            .foregroundStyle(.primary)
                    }
                }
            }
            .listStyle(.inset)
        }
        .frame(minWidth: 760, minHeight: 540)
    }
}

private struct ShortcutOverviewToggleBar: View {
    @Binding var selectedScope: ShortcutOverviewScope

    var body: some View {
        HStack(spacing: Design.Spacing.md) {
            Picker("Shortcut group", selection: $selectedScope) {
                ForEach(ShortcutOverviewScope.allCases) { scope in
                    Text(scope.title)
                        .tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Spacer(minLength: Design.Spacing.md)
        }
        .padding(.horizontal, Design.Spacing.lg)
        .padding(.vertical, Design.Spacing.md)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct ShortcutOverviewRow: View {
    let item: ShortcutOverviewItem

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.Spacing.md) {
            Text(item.keys)
                .font(Design.Typography.valueCompact)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .padding(.horizontal, Design.Spacing.sm)
                .padding(.vertical, 3)
                .frame(width: 128, alignment: .leading)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: Design.Radius.tile))

            Text(item.title)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
                .frame(width: 220, alignment: .leading)

            Text(item.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private enum ShortcutOverviewScope: String, CaseIterable, Identifiable {
    case all
    case global
    case library
    case arrangement
    case pattern
    case instruments

    var id: String { rawValue }

    var title: String {
        switch self {
            case .all: "All"
            case .global: "Global"
            case .library: "Library"
            case .arrangement: "Arrangement"
            case .pattern: "Pattern"
            case .instruments: "Instruments"
        }
    }
}

private struct ShortcutOverviewSection: Identifiable {
    let id: String
    let scope: ShortcutOverviewScope
    let title: String
    let systemImage: String
    let items: [ShortcutOverviewItem]
}

private struct ShortcutOverviewItem: Identifiable {
    let id: String
    let keys: String
    let title: String
    let detail: String

    init(_ keys: String, _ title: String, _ detail: String) {
        self.id = "\(keys)-\(title)-\(detail)"
        self.keys = keys
        self.title = title
        self.detail = detail
    }
}

private enum ShortcutOverviewContent {
    static let sections: [ShortcutOverviewSection] = [
        ShortcutOverviewSection(
            id: "file",
            scope: .global,
            title: "File & Project",
            systemImage: "doc",
            items: [
                ShortcutOverviewItem(
                    "⌘N",
                    FileMenuStrings.text("New AMIGA Song"),
                    FileMenuStrings.text("Create an empty song for the four Paula channels of the Amiga.")
                ),
                ShortcutOverviewItem(
                    "⇧⌘N",
                    SIDStrings.text("New C64 Song"),
                    SIDStrings.text("Create a song for the C64 sound chip with starter instruments.")
                ),
                ShortcutOverviewItem(
                    "⌘O", FileMenuStrings.text("Open Song"), "Open a saved \(visibleProjectTypeName) or supported module."
                ),
                ShortcutOverviewItem(
                    "⌘W", FileMenuStrings.text("Close Song"), "Close the current song and return to an empty project."
                ),
                ShortcutOverviewItem("⌘S", FileMenuStrings.text("Save Song"), "Write the current project."),
                ShortcutOverviewItem("⇧⌘S", "Save As", "Save the current project under a new location."),
                ShortcutOverviewItem("⇧⌘I", "Import Module", "Import a ProTracker/FastTracker/Scream Tracker, Hippel or TFMX module."),
                ShortcutOverviewItem("⌥⌘I", "Import Module Samples", "Open the sample import assistant for a module."),
                ShortcutOverviewItem("⌃⌘I", "Slice Audio", "Open the Audio Slice Editor."),
            ]
        ),
        ShortcutOverviewSection(
            id: "windows-help",
            scope: .global,
            title: "Windows & Help",
            systemImage: "rectangle.2.swap",
            items: [
                ShortcutOverviewItem("⌘/", "Keyboard Shortcuts", "Open this shortcut overview window."),
                ShortcutOverviewItem("⌘?", "\(visibleApplicationShortName) Help", "Open the in-app help window."),
                ShortcutOverviewItem("⌘E", "Edit Instrument", "Open the selected instrument in the Instrument Editor."),
            ]
        ),
        ShortcutOverviewSection(
            id: "undo",
            scope: .global,
            title: "Undo",
            systemImage: "arrow.uturn.backward",
            items: [
                ShortcutOverviewItem("⌘Z", "Undo", "Reverse the last undoable edit."),
                ShortcutOverviewItem("⇧⌘Z", "Redo", "Reapply the last undone edit."),
            ]
        ),
        ShortcutOverviewSection(
            id: "transport",
            scope: .global,
            title: "Transport",
            systemImage: "play.circle",
            items: [
                ShortcutOverviewItem("Space", "Play Pattern / Pause", "Start the current pattern at row 0, pause, or resume."),
                ShortcutOverviewItem("⇧Space", "Play from Cursor", "Start at the current cursor or playhead position."),
                ShortcutOverviewItem(".", "Stop", "Stop playback; press again to return to the song start."),
                ShortcutOverviewItem("⌘R", "Run From Start", "Start playback from the beginning."),
                ShortcutOverviewItem("R", "Record Edit", "Toggle record/edit mode."),
                ShortcutOverviewItem("⌘click Record", "Record with Count-in", "Arm recording, play a one-bar count-in, then start realtime playback."),
                ShortcutOverviewItem("L", "Loop Mode", "Cycle Off → Pattern → Arrangement; record arming does not change it."),
                ShortcutOverviewItem("Return", "Audition Focused Element", "Preview the focused library item, pattern, or instrument."),
                ShortcutOverviewItem("⇧Return", "Loop Audition", "Preview looped where supported."),
            ]
        ),
        ShortcutOverviewSection(
            id: "focus",
            scope: .global,
            title: "Focus Areas",
            systemImage: "viewfinder",
            items: [
                ShortcutOverviewItem("⌥Tab", "Next Focus Area", "Cycle Library, Arrangement, Instruments, and Pattern."),
                ShortcutOverviewItem("⌥⇧Tab", "Previous Focus Area", "Cycle focus backward."),
                ShortcutOverviewItem("Delete", "Delete / Clear Focused Selection", "Clear a selected pattern rectangle or complete cell, delete focused song items with confirmation, or remove the selected library root from the Library."),
            ]
        ),
        ShortcutOverviewSection(
            id: "library",
            scope: .library,
            title: "Library",
            systemImage: "folder.badge.plus",
            items: [
                ShortcutOverviewItem("↑ / ↓", "Move Selection", "Select the previous or next library entry."),
                ShortcutOverviewItem("Page ↑ / ↓", "Move by Page", "Jump several entries."),
                ShortcutOverviewItem("Home / End", "Boundary", "Jump to the first or last visible entry."),
                ShortcutOverviewItem("Return", "Preview", "Preview the selected library entry."),
                ShortcutOverviewItem("⇧Return", "Loop Preview", "Preview looped when the sample has loop metadata."),
                ShortcutOverviewItem("Delete", "Remove Library", "In Libraries view, remove the selected root from Paulinche without deleting files."),
                ShortcutOverviewItem("Piano keys", "Chromatic Preview", "Play the selected entry at the current edit octave."),
            ]
        ),
        ShortcutOverviewSection(
            id: "arrangement",
            scope: .arrangement,
            title: "Arrangement",
            systemImage: "square.grid.3x2",
            items: [
                ShortcutOverviewItem("← / →", "Move by Position", "Select the previous or next position."),
                ShortcutOverviewItem("↑ / ↓", "Move by Row", "Move through the arrangement grid."),
                ShortcutOverviewItem("Page ↑ / ↓", "Move by Page", "Jump several positions."),
                ShortcutOverviewItem("Home / End", "Boundary", "Jump to the first or last position."),
                ShortcutOverviewItem("Return", "Play Pattern", "Audition the selected pattern."),
                ShortcutOverviewItem("⇧Return", "Loop Pattern", "Audition the selected pattern looped."),
                ShortcutOverviewItem("Delete", "Delete Position", "Delete the selected position after confirmation."),
            ]
        ),
        ShortcutOverviewSection(
            id: "pattern-navigation",
            scope: .pattern,
            title: "Pattern Navigation",
            systemImage: "tablecells",
            items: [
                ShortcutOverviewItem("↑ / ↓", "Move Row", "Move the cursor by the current step size."),
                ShortcutOverviewItem("← / →", "Move Channel", "Move between pattern channels."),
                ShortcutOverviewItem("Tab / ⇧Tab", "Move Column", "Move through pattern fields and channels with wrap-around."),
                ShortcutOverviewItem("[ / ]", "Move Field", "Move between note, instrument, volume, and effect fields."),
                ShortcutOverviewItem("⌘1 … ⌘5", "Focus Field", "Jump to note, instrument, volume, effect, or effect argument."),
                ShortcutOverviewItem("Return", "Audition Row", "Audition all notes in the focused pattern row."),
                ShortcutOverviewItem("⇧Return", "Audition Channel", "Audition only the focused row's selected channel."),
                ShortcutOverviewItem("⌥Return", "Edit Note Instrument", "Open the Instrument Editor for the instrument under the focused note."),
                ShortcutOverviewItem("Page ↑ / ↓", "Move by Page", "Jump several pattern rows."),
                ShortcutOverviewItem("Home / End", "Boundary", "Jump to the first or last row."),
            ]
        ),
        ShortcutOverviewSection(
            id: "pattern-editing",
            scope: .pattern,
            title: "Pattern Editing",
            systemImage: "pencil.line",
            items: [
                ShortcutOverviewItem("Piano keys", "Enter / Audition Notes", "Record notes when record edit is armed; otherwise audition the selected instrument."),
                ShortcutOverviewItem(", / /", "Adjust Focused Field", "Decrease or increase the note, instrument, volume, or effect value."),
                ShortcutOverviewItem("Mouse drag", "Select Rectangle", "Select a contiguous rectangle across pattern rows and channels."),
                ShortcutOverviewItem("⇧click", "Extend Rectangle", "Extend the existing rectangle to the clicked pattern cell."),
                ShortcutOverviewItem("⇧↑ / ⇧↓", "Extend Rows", "Extend or shrink the rectangular selection by row."),
                ShortcutOverviewItem("⌘⇧↑ / ⌘⇧↓", "Select to Pattern Edge", "Select the current channel from the focused row through the first or last pattern row."),
                ShortcutOverviewItem("⇧← / ⇧→", "Extend Channels", "Extend or shrink the rectangular selection by channel."),
                ShortcutOverviewItem("⌥⇧↑ / ⌥⇧↓", "Select All Channels", "Extend the selected rows across all channels."),
                ShortcutOverviewItem("⌘⌥A", "Select Entire Channel", "Select every row in the current pattern channel."),
                ShortcutOverviewItem("⌘A", "Select Pattern", "Select every row and channel in the current pattern."),
                ShortcutOverviewItem("⌘X / ⌘C / ⌘V", "Cut / Copy / Paste", "Edit the focused cell or the selected rectangle; pasted rectangles begin at the new cursor position."),
                ShortcutOverviewItem("Delete", "Clear Rectangle / Cell", "Clear the selected rectangle, or clear the focused cell and move down."),
                ShortcutOverviewItem("⇧Delete", "Clear Cell Up", "Clear the focused cell and move up."),
                ShortcutOverviewItem("⌥Delete", "Clear Focused Field", "Clear only the focused field and move down; clearing a note preserves its instrument, volume, and effect."),
                ShortcutOverviewItem("⌥↑ / ⌥↓", "Transpose Semitone", "Transpose and audition notes in the selected rectangle, or the note under the cursor."),
                ShortcutOverviewItem("⌥⇧↑ / ⌥⇧↓", "Transpose Octave", "Transpose and audition the same notes by one octave."),
                ShortcutOverviewItem("⌘Arrow keys", "Move Rectangle / Cell", "Move the selected rectangle, or the focused cell when there is no selection, by one row or channel."),
                ShortcutOverviewItem("⌘Mouse drag", "Move Cell", "Drag the clicked cell content to another row or channel."),
                ShortcutOverviewItem("- / =", "Step Size", "Decrease or increase the pattern step size."),
            ]
        ),
        ShortcutOverviewSection(
            id: "instruments",
            scope: .instruments,
            title: "Instruments",
            systemImage: "pianokeys",
            items: [
                ShortcutOverviewItem("↑ / ↓", "Move Selection", "Select the previous or next visible instrument."),
                ShortcutOverviewItem("Page ↑ / ↓", "Move by Page", "Jump several instruments."),
                ShortcutOverviewItem("Home / End", "Boundary", "Jump to the first or last visible instrument."),
                ShortcutOverviewItem("Return", "Preview", "Preview the selected instrument."),
                ShortcutOverviewItem("⇧Return", "Loop Preview", "Preview looped when supported."),
                ShortcutOverviewItem("⌘E", "Edit", "Open the selected instrument in the Instrument Editor."),
                ShortcutOverviewItem("Delete", "Delete Instrument", "Delete the selected instrument after confirmation."),
            ]
        ),
    ]
}
