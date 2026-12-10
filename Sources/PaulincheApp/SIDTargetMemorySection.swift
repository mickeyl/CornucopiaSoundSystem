import PaulincheIO
import SwiftUI

struct SIDTargetMemorySection: View {
    let memory: SIDTargetReport.Memory

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(SIDStrings.text("Memory"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(SIDStrings.text(
                    "\(SIDTargetReportText.kilobytes(memory.usedBytes)) of \(SIDTargetReportText.kilobytes(memory.availableBytes))"
                ))
                .font(Design.Typography.valueCompact)
            }
            SIDTargetBudgetBar(value: memory.usedBytes, target: nil, limit: memory.availableBytes)
            Text(SIDStrings.text(
                "Player \(SIDTargetReportText.kilobytes(memory.playerBytes)), song \(SIDTargetReportText.kilobytes(memory.songDataBytes))."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}
