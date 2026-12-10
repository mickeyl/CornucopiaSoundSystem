import Foundation
import PaulincheCore
import PaulincheIO

/// The sentences of the C64 target report.
enum SIDTargetReportText {
    static func cycles(_ value: Int) -> String {
        AppUnitFormatter.integer(value, unit: SIDStrings.text("cycles"))
    }

    static func kilobytes(_ bytes: Int) -> String {
        AppUnitFormatter.decimal(Double(bytes) / 1_024, fractionDigits: 1, unit: "KB")
    }

    static func statusLabel(_ status: SIDTargetReport.Status) -> String {
        switch status {
            case .passed: SIDStrings.text("PASS")
            case .passedWithNotes: SIDStrings.text("NOTES")
            case .blocked: SIDStrings.text("BLOCKED")
        }
    }

    static func place(of cost: SIDTargetReport.CallCost) -> String {
        SIDStrings.text("Order \(cost.worstOrder), pattern \(cost.worstPatternID), row \(cost.worstRow)")
    }

    static func message(for finding: SIDTargetReport.Finding) -> String {
        switch finding {
            case let .callOverLimit(cycles, limit):
                SIDStrings.text(
                    "The most expensive player call needs about \(Self.cycles(cycles)); the limit is \(Self.cycles(limit)). Thin out the rows that start notes on all voices while effects run."
                )
            case let .callNearLimit(_, limit):
                SIDStrings.text(
                    "The most expensive player call lies within the estimate’s tolerance of the limit of \(Self.cycles(limit)). Export the song and measure it with make parity."
                )
            case let .callOverTarget(_, target, calls):
                SIDStrings.text(
                    "\(calls) player calls exceed the target of \(Self.cycles(target)). They stay under the limit, so the song plays."
                )
            case let .memoryExceeded(usedBytes, availableBytes):
                SIDStrings.text(
                    "Player and song need \(kilobytes(usedBytes)); the C64 has \(kilobytes(availableBytes)) for them."
                )
            case let .sampleVoiceLoad(processorPercent, longestCallCycles):
                SIDStrings.text(
                    "The sample voice takes up to \(AppUnitFormatter.integer(processorPercent, unit: "%")) of the processor while a sample plays; the longest player call then lasts about \(Self.cycles(longestCallCycles))."
                )
            case let .modulationSourceSilent(channel, sourceChannel, patternID, row):
                SIDStrings.text(
                    "Channel \(channel + 1) uses ring modulation or sync in pattern \(patternID), row \(row), but channel \(sourceChannel + 1) has not played a note by then. Both follow that channel’s oscillator and do nothing while it stands still."
                )
        }
    }
}
