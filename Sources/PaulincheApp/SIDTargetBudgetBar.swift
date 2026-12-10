import SwiftUI

/// A value against a limit, with an optional target mark inside the bar.
struct SIDTargetBudgetBar: View {
    let value: Int
    let target: Int?
    let limit: Int

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(color)
                    .frame(width: geometry.size.width * share(of: value))
                if let target {
                    Rectangle()
                        .fill(.primary.opacity(0.55))
                        .frame(width: 1.5)
                        .offset(x: geometry.size.width * share(of: target))
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    private func share(of amount: Int) -> Double {
        guard limit > 0 else { return 0 }
        return min(1, max(0, Double(amount) / Double(limit)))
    }

    private var color: Color {
        if value > limit { return .red }
        if let target, value > target { return .orange }
        return .green
    }
}
