import SwiftUI

/// A compact field for one integer of a table row, held inside its range.
struct SIDIntegerField: View {
    var title: String
    var value: Int
    var range: ClosedRange<Int>
    var onChange: (Int) -> Void

    var body: some View {
        TextField(
            "0",
            value: Binding(get: { value }, set: { onChange(min(range.upperBound, max(range.lowerBound, $0))) }),
            formatter: Self.formatter
        )
        .editorNumericFieldStyle()
        .accessibilityLabel(title)
    }

    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.allowsFloats = false
        return formatter
    }()
}
