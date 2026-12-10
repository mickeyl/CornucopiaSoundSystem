import PaulincheIO
import SwiftUI

struct SIDTargetCallCostSection: View {
    let cost: SIDTargetReport.CallCost

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(SIDStrings.text("Most expensive player call"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(SIDStrings.text("≈ \(SIDTargetReportText.cycles(cost.worstCycles))"))
                    .font(Design.Typography.valueCompact)
            }
            SIDTargetBudgetBar(value: cost.worstCycles, target: cost.targetCycles, limit: cost.limitCycles)
            Text(SIDTargetReportText.place(of: cost))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(SIDStrings.text(
                "Target \(SIDTargetReportText.cycles(cost.targetCycles)), limit \(SIDTargetReportText.cycles(cost.limitCycles)). The estimate may be off by \(SIDTargetReportText.cycles(cost.toleranceCycles))."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Text(SIDStrings.text(
                "On average \(SIDTargetReportText.cycles(cost.meanCycles)); \(cost.callsOverTarget) of \(cost.callCount) calls above the target."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            if cost.isTruncated {
                Text(SIDStrings.text("The arrangement never comes back to its start; only these calls were looked at."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
