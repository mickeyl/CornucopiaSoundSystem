import AppKit
import SwiftUI

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    // Wide enough for the full app splash artwork to sit uncropped.
    private let dialogWidth: CGFloat = 760
    private var heroHeight: CGFloat { (dialogWidth * 941 / 1672).rounded() }

    var body: some View {
        VStack(spacing: 0) {
            // The splash carries its own identity — show it whole, nothing over it.
            AboutHeroImage()
                .frame(width: dialogWidth, height: heroHeight)
                .clipped()

            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(visibleApplicationFullName)
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("\(visibleApplicationShortName) tracker for macOS")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .top, spacing: 18) {
                    AboutMetric(title: "Format", value: "Hybrid MOD")
                    AboutMetric(title: "Channels", value: "4")
                    AboutMetric(title: "Engine", value: "Realtime")
                    AboutMetric(title: "Version", value: versionString)
                }

                Divider()

                Text("Sample playback, legacy MOD import, and wavetable instruments in one native macOS tracker.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(ContributorCredits.hippelAndTFMX)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Spacer()
                    Button("Done") {
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(width: dialogWidth, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var versionString: String {
        AppVersion.displayString
    }
}

private struct AboutHeroImage: View {
    private let image: NSImage?

    init() {
        self.image = Bundle.module.url(forResource: "splash-app", withExtension: "png")
            .flatMap(NSImage.init(contentsOf:))
    }

    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.08, blue: 0.12),
                    Color(red: 0.0, green: 0.42, blue: 0.95),
                    Color(red: 0.92, green: 0.22, blue: 0.64),
                    Color(red: 0.06, green: 0.08, blue: 0.11),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

private struct AboutMetric: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.body, design: .monospaced).weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
