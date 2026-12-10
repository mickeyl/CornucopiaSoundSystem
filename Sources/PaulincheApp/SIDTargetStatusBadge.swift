import PaulincheIO
import SwiftUI

struct SIDTargetStatusBadge: View {
    let status: SIDTargetReport.Status

    var body: some View {
        Text(SIDTargetReportText.statusLabel(status))
            .font(.caption.monospaced())
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: Design.Radius.tile))
    }

    private var color: Color {
        switch status {
            case .passed: .green
            case .passedWithNotes: .orange
            case .blocked: .red
        }
    }
}
