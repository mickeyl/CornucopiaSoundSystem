import Foundation
import SwiftUI

/// Marketing versions, rather than build numbers, identify a release's news.
struct WhatsNewHistory {
    let defaults: UserDefaults
    private let key = "Paulinche.WhatsNew.seenVersions"

    func hasSeen(_ version: String) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(version)
    }

    func markSeen(_ version: String) {
        var versions = defaults.stringArray(forKey: key) ?? []
        guard !versions.contains(version) else { return }
        versions.append(version)
        defaults.set(versions, forKey: key)
    }
}

enum ContributorCredits {
    static var hippelAndTFMX: String {
        String(localized: "Special thanks to Martin 'The Equalizer' Leissler for contributing the Hippel and TFMX importers.", table: "WhatsNew", bundle: .module)
    }
}

struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.xl) {
            HStack(spacing: Design.Spacing.md) {
                Image(systemName: "sparkles")
                    .font(.largeTitle)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Design.Spacing.xs) {
                    Text(news("What's New"))
                        .font(.title.bold())
                    Text(verbatim: "\(visibleApplicationShortName) \(AppVersion.current)")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }

            feature("waveform", "Hippel & TFMX", "Import classic Jochen Hippel and Chris Huelsbeck songs, then play and edit them on your Mac.")
            feature("music.note.list", "Seven voices on Mac", "Seven-voice songs keep all their channels. OCS export remains limited to four channels.")
            feature("hourglass", "A clear import workflow", "Hippel and TFMX conversions show their progress, pause editing and playback, and can be cancelled.")

            Divider()
            VStack(alignment: .leading, spacing: Design.Spacing.sm) {
                Text(news("Thank you, Martin!"))
                    .font(.headline)
                Text(ContributorCredits.hippelAndTFMX)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(news("Let's Make Music")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Design.Spacing.xxl)
        .frame(width: 560)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: Design.Spacing.md) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Design.Spacing.xs) {
                Text(news(title)).font(.headline)
                Text(news(detail))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func news(_ key: String) -> String {
        NSLocalizedString(key, tableName: "WhatsNew", bundle: .module, comment: "")
    }
}
