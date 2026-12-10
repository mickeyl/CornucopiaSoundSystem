import SwiftUI

/// One chip register value: label, what the number means on the chip, an
/// editable integer and a slider over the whole register range.
struct SIDRegisterRow: View {
    var title: String
    var value: Int
    var range: ClosedRange<Int>
    /// Slider and stepper move in multiples of this, for values the player
    /// only takes in even numbers.
    var step: Int = 1
    var detail: String? = nil
    var onChange: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Design.Spacing.xs) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer(minLength: Design.Spacing.sm)

                if let detail {
                    Text(detail)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                TextField(
                    "0",
                    value: Binding(get: { value }, set: { onChange(snapped($0)) }),
                    formatter: Self.integerFormatter
                )
                .editorNumericFieldStyle()
            }

            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { onChange(snapped(Int($0.rounded()))) }
                ),
                in: Double(range.lowerBound)...Double(max(range.upperBound, range.lowerBound + 1))
            )
            .controlSize(.small)
            // A range of one value leaves nothing to drag; SwiftUI's slider
            // needs a non-empty span either way.
            .disabled(range.lowerBound == range.upperBound)
            .accessibilityLabel(title)
        }
    }

    private func snapped(_ candidate: Int) -> Int {
        let clamped = min(range.upperBound, max(range.lowerBound, candidate))
        return max(range.lowerBound, (clamped / step) * step)
    }

    private static let integerFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.allowsFloats = false
        return formatter
    }()
}
