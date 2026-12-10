import PaulincheCore
import SwiftUI

/// One segment of a pulse or filter table as a row of its grid.
struct SIDModulationSegmentRow<Target: SIDModulationTarget, SetEditor: View>: View {
    typealias Segment = SIDModulationTable<Target>.Segment

    var index: Int
    var segment: Segment
    /// The value this segment leaves on the table's first pass.
    var reachedValue: Int
    var isLoopStart: Bool
    var canRemove: Bool
    /// What a segment starts from when it is switched to setting.
    var seed: Target.Setting
    var onChange: (Segment) -> Void
    var onRemove: () -> Void
    @ViewBuilder var setEditor: (_ setting: Target.Setting, _ change: @escaping (Target.Setting) -> Void) -> SetEditor

    private enum Kind: Hashable {
        case move
        case set
    }

    var body: some View {
        GridRow {
            HStack(spacing: 2) {
                Text(String(format: "%02d", index + 1))
                    .font(Design.Typography.valueCompact)
                    .foregroundStyle(.secondary)
                Image(systemName: "repeat")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                    .opacity(isLoopStart ? 1 : 0)
                    .help(SIDStrings.text("The table loops back to this segment."))
                    .accessibilityHidden(!isLoopStart)
            }

            Picker(SIDStrings.text("Action"), selection: Binding(get: { kind }, set: { onChange(converted(to: $0)) })) {
                Text(SIDStrings.text("Move")).tag(Kind.move)
                Text(SIDStrings.text("Set")).tag(Kind.set)
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()

            switch segment {
                case let .move(delta, calls):
                    HStack(spacing: Design.Spacing.xs) {
                        SIDIntegerField(
                            title: SIDStrings.text("Change per call"),
                            value: delta,
                            range: SIDModulationTable<Target>.deltaRange
                        ) { onChange(.move(delta: $0, calls: calls)) }
                        Text(SIDStrings.text("per call, for"))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        SIDIntegerField(
                            title: SIDStrings.text("calls"),
                            value: calls,
                            range: SIDModulationTable<Target>.callsRange
                        ) { onChange(.move(delta: delta, calls: $0)) }
                        Text(SIDCallTime.text(calls: Double(calls)))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                case let .set(setting):
                    setEditor(setting) { onChange(.set($0)) }
            }

            Text(verbatim: "\u{2192} \(reachedValue)")
                .font(Design.Typography.valueCompact)
                .foregroundStyle(.tertiary)
                .help(SIDStrings.text("The value after this segment, the first time through."))

            Button(action: onRemove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .disabled(!canRemove)
            .help(SIDStrings.text("Remove this segment"))
            .accessibilityLabel(SIDStrings.text("Remove this segment"))
        }
    }

    private var kind: Kind {
        switch segment {
            case .move: .move
            case .set: .set
        }
    }

    private func converted(to kind: Kind) -> Segment {
        switch (segment, kind) {
            case (.move, .move), (.set, .set): segment
            case (.move, .set): .set(seed)
            case (.set, .move): .move(delta: 0, calls: 1)
        }
    }
}
