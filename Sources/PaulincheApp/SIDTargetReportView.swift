import PaulincheCore
import PaulincheIO
import SwiftUI

/// The C64 target check of a SID song: what the song costs the machine,
/// estimated before any export, and what keeps it from playing there.
struct SIDTargetReportView: View {
    @Bindable var model: PaulincheAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.lg) {
            HStack {
                Text(SIDStrings.text("C64 Target Check"))
                    .font(.headline)
                Spacer()
                if let report = model.sidTargetReport {
                    SIDTargetStatusBadge(status: report.status)
                }
            }
            Text(SIDStrings.text("Estimated from the player’s trace on this Mac, before any export. An exported test project measures the same in the emulator."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let report = model.sidTargetReport {
                Divider()
                if let cost = report.callCost {
                    SIDTargetCallCostSection(cost: cost)
                }
                if let memory = report.memory {
                    SIDTargetMemorySection(memory: memory)
                }
                findings(of: report)
            }

            Divider()
            HStack {
                Button(SIDStrings.text("Check Again")) {
                    model.runTargetLabCheck()
                }
                Spacer()
                Button(SIDStrings.text("Export C64 Test Project…")) {
                    model.isShowingTargetLabReport = false
                    model.exportC64TestProjectWithPanel()
                }
                .disabled(model.sidTargetReport?.status == .blocked)
                Button(SIDStrings.text("Play in C64 Emulator")) {
                    model.isShowingTargetLabReport = false
                    model.playSongInC64Emulator()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.sidTargetReport?.status == .blocked)
            }
        }
        .frame(width: 460, alignment: .leading)
        .padding(Design.Spacing.lg)
    }

    @ViewBuilder
    private func findings(of report: SIDTargetReport) -> some View {
        VStack(alignment: .leading, spacing: Design.Spacing.sm) {
            if report.issues.isEmpty, report.findings.isEmpty {
                Label(SIDStrings.text("Nothing to note. The song fits the C64 player."), systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            ForEach(Array(report.issues.prefix(Self.listedIssues).enumerated()), id: \.offset) { _, issue in
                SIDTargetFindingRow(isError: issue.severity == .error, text: SIDCompileIssueDescription.text(for: issue))
            }
            if report.issues.count > Self.listedIssues {
                Text(SIDStrings.text("\(report.issues.count - Self.listedIssues) more of the same kind are not listed."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(report.findings.enumerated()), id: \.offset) { _, finding in
                SIDTargetFindingRow(isError: finding.isError, text: SIDTargetReportText.message(for: finding))
            }
        }
    }

    private static let listedIssues = 8
}
