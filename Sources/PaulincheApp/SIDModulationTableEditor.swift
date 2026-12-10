import PaulincheCore
import SwiftUI

/// The segments of a pulse or filter table with a picture of what they do,
/// what follows the last one and whether the table carries on across notes.
struct SIDModulationTableEditor<Target: SIDModulationTarget, SetEditor: View>: View {
    typealias Table = SIDModulationTable<Target>

    var table: Table
    /// The value the table starts from.
    var start: Int
    /// What a segment starts from when it is switched to setting.
    var seed: Target.Setting
    var edit: (_ mutate: (inout Table) -> Void) -> Void
    @ViewBuilder var setEditor: (_ setting: Target.Setting, _ change: @escaping (Target.Setting) -> Void) -> SetEditor

    private static var previewCallLimit: Int { 600 }

    var body: some View {
        SIDModulationCurve(values: [start] + table.values(from: start, calls: previewCalls), range: Target.valueRange)
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            .frame(height: 54)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: Design.Radius.panel))
            .accessibilityHidden(true)

        Text(durationText)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.tertiary)

        Grid(alignment: .leading, horizontalSpacing: Design.Spacing.sm, verticalSpacing: Design.Spacing.xs) {
            ForEach(Array(table.segments.enumerated()), id: \.offset) { index, segment in
                SIDModulationSegmentRow<Target, SetEditor>(
                    index: index,
                    segment: segment,
                    reachedValue: reachedValues[index],
                    isLoopStart: table.loopStart == index,
                    canRemove: table.segments.count > 1,
                    seed: seed,
                    onChange: { changed in
                        edit { table in
                            guard table.segments.indices.contains(index) else { return }
                            table.segments[index] = changed
                        }
                    },
                    onRemove: { remove(at: index) },
                    setEditor: setEditor
                )
            }
        }

        HStack(spacing: Design.Spacing.md) {
            Button(SIDStrings.text("Add Segment"), systemImage: "plus") {
                edit { $0.segments.append($0.segments.last ?? .move(delta: 0, calls: 1)) }
            }
            .controlSize(.small)
            .disabled(table.segments.count >= Table.segmentCountRange.upperBound)

            Picker(SIDStrings.text("After the Last Segment"), selection: Binding(
                get: { table.loopStart },
                set: { loopStart in edit { $0.loopStart = loopStart } }
            )) {
                Text(SIDStrings.text("Hold the last value")).tag(Int?.none)
                ForEach(table.segments.indices, id: \.self) { index in
                    Text(SIDStrings.text("Loop from segment \(index + 1)")).tag(Int?.some(index))
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }

        Toggle(SIDStrings.text("Carry on across notes of this instrument"), isOn: Binding(
            get: { table.continuesAcrossNotes },
            set: { carries in edit { $0.continuesAcrossNotes = carries } }
        ))
        .toggleStyle(.checkbox)
    }

    private func remove(at index: Int) {
        edit { table in
            guard table.segments.count > 1, table.segments.indices.contains(index) else { return }
            table.segments.remove(at: index)
            // Keeps the loop on the segment it pointed at when an earlier one goes.
            guard let loopStart = table.loopStart else { return }
            if loopStart > index {
                table.loopStart = loopStart - 1
            } else if loopStart >= table.segments.count {
                table.loopStart = table.segments.count - 1
            }
        }
    }

    private func calls(of segment: Table.Segment) -> Int {
        switch segment {
            case .set: 1
            case let .move(_, calls): calls
        }
    }

    private var passCalls: Int { table.segments.reduce(0) { $0 + calls(of: $1) } }

    private var loopCalls: Int? {
        table.loopStart.map { table.segments[$0...].reduce(0) { $0 + calls(of: $1) } }
    }

    /// The first pass and one more turn of the loop, or a stretch of the
    /// held value behind a table that ends.
    private var previewCalls: Int {
        min(Self.previewCallLimit, passCalls + (loopCalls ?? max(8, passCalls / 4)))
    }

    private var reachedValues: [Int] {
        let values = table.values(from: start, calls: passCalls)
        var end = 0
        return table.segments.map { segment in
            end += calls(of: segment)
            return values[end - 1]
        }
    }

    private var durationText: String {
        let pass = SIDCallTime.text(calls: Double(passCalls))
        guard let loopCalls else { return SIDStrings.text("\(pass), then the value stays") }
        return SIDStrings.text("\(pass), with a loop of \(SIDCallTime.text(calls: Double(loopCalls)))")
    }
}
