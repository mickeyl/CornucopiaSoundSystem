import PaulincheCore
import SwiftUI

/// What the chip's filter does from the moment a note of this instrument is
/// triggered: a start state and an optional cutoff move.
struct SIDFilterProgramCard: View {
    var program: SIDFilterProgram?
    var isRouted: Bool
    var edit: SIDInstrumentEdit

    private var shown: SIDFilterProgram { program ?? SIDFilterProgram() }
    private var shownSweep: SIDFilterProgram.Sweep { shown.sweep ?? Self.seedSweep(from: shown.start.cutoff) }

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

            Toggle(SIDStrings.text("Move the cutoff after the trigger"), isOn: Binding(
                get: { shown.sweep != nil },
                set: { isOn in
                    edit { $0.filterProgram?.sweep = isOn ? Self.seedSweep(from: shown.start.cutoff) : nil }
                }
            ))
            .toggleStyle(.checkbox)

            Group {
                SIDRegisterRow(
                    title: SIDStrings.text("Target Cutoff"),
                    value: shownSweep.target,
                    range: SIDFilterSetting.cutoffRange
                ) { value in
                    edit(continuous: true) { $0.filterProgram?.sweep?.target = value }
                }

                SIDRegisterRow(
                    title: SIDStrings.text("Speed"),
                    value: shownSweep.speed,
                    range: SIDFilterProgram.Sweep.speedRange,
                    detail: sweepText
                ) { value in
                    edit(continuous: true) { $0.filterProgram?.sweep?.speed = value }
                }
            }
            .disabled(shown.sweep == nil)
            .opacity(shown.sweep == nil ? 0.35 : 1)
        }
    }

    private var sweepText: String? {
        let distance = abs(shownSweep.target - shown.start.cutoff)
        guard distance > 0 else { return nil }
        return SIDCallTime.text(calls: (Double(distance) / Double(shownSweep.speed)).rounded(.up))
    }

    private static func seedSweep(from cutoff: Int) -> SIDFilterProgram.Sweep {
        SIDFilterProgram.Sweep(target: cutoff > 512 ? cutoff / 4 : 1_536, speed: 24)
    }
}
