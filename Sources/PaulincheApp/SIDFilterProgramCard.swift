import PaulincheCore
import SwiftUI

/// What the chip's filter does from the moment a note of this instrument is
/// triggered: a start state and an optional table that moves it from there.
struct SIDFilterProgramCard: View {
    var program: SIDFilterProgram?
    var isRouted: Bool
    var edit: SIDInstrumentEdit

    private var shown: SIDFilterProgram { program ?? SIDFilterProgram() }
    private var shownTable: SIDFilterTable { shown.table ?? Self.seedTable(from: shown.start) }

    var body: some View {
        EditorCard(
            title: SIDStrings.text("Filter Program"),
            isOn: Binding(
                get: { program != nil },
                set: { isOn in edit { $0.filterProgram = isOn ? SIDFilterProgram() : nil } }
            )
        ) {
            if program != nil, !isRouted {
                Label(
                    SIDStrings.text("This voice is not routed through the filter; the program still changes what other routed voices hear."),
                    systemImage: "info.circle"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            SIDFilterSettingEditor(setting: shown.start) { continuous, mutate in
                edit(continuous: continuous) {
                    guard var program = $0.filterProgram else { return }
                    mutate(&program.start)
                    $0.filterProgram = program
                }
            }

            Toggle(SIDStrings.text("Move the filter after the trigger"), isOn: Binding(
                get: { shown.table != nil },
                set: { isOn in
                    edit { $0.filterProgram?.table = isOn ? Self.seedTable(from: shown.start) : nil }
                }
            ))
            .toggleStyle(.checkbox)

            Group {
                SIDModulationTableEditor<SIDFilterCutoffTarget, SIDFilterSegmentEditor>(
                    table: shownTable,
                    start: shown.start.cutoff,
                    seed: shown.start,
                    edit: { mutate in
                        edit {
                            guard var table = $0.filterProgram?.table else { return }
                            mutate(&table)
                            $0.filterProgram?.table = table
                        }
                    },
                    setEditor: { setting, change in
                        SIDFilterSegmentEditor(setting: setting, onChange: change)
                    }
                )

                Menu(SIDStrings.text("Start From")) {
                    Button(SIDStrings.text("Sweep Down, Then Hold")) {
                        edit { $0.filterProgram?.table = SIDFilterTable(segments: [.move(delta: -24, calls: 30)]) }
                    }
                    Button(SIDStrings.text("Sweep Up, Then Hold")) {
                        edit { $0.filterProgram?.table = SIDFilterTable(segments: [.move(delta: 24, calls: 30)]) }
                    }
                    Button(SIDStrings.text("Wobble")) {
                        edit {
                            $0.filterProgram?.table = SIDFilterTable(
                                segments: [.move(delta: 40, calls: 6), .move(delta: -40, calls: 12), .move(delta: 40, calls: 6)],
                                loopStart: 0
                            )
                        }
                    }
                }
                .controlSize(.small)
                .fixedSize()

                Text(SIDStrings.text("A segment adds to the cutoff on every call it lasts, or sets cutoff, resonance and mode in one call. The table moves only while a note of this instrument holds the filter."))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(shown.table == nil)
            .opacity(shown.table == nil ? 0.35 : 1)
        }
    }

    private static func seedTable(from start: SIDFilterSetting) -> SIDFilterTable {
        SIDFilterTable(segments: [.move(delta: start.cutoff > 1_024 ? -24 : 24, calls: 30)])
    }
}
