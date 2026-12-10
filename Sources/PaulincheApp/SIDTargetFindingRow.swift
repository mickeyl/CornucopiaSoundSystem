import SwiftUI

struct SIDTargetFindingRow: View {
    let isError: Bool
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.Spacing.sm) {
            Image(systemName: isError ? "xmark.octagon.fill" : "info.circle.fill")
                .foregroundStyle(isError ? .red : .orange)
                .frame(width: 16, alignment: .trailing)
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
