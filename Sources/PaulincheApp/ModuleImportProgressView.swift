import PaulincheCore
import SwiftUI

/// Propagates cancellation to the conversion running outside the main actor.
enum ModuleImportWorker {
    static func load(_ conversion: @escaping @Sendable () throws -> PaulincheSong) async throws -> PaulincheSong {
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try conversion()
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}

struct ModuleImportProgressView: View {
    let fileName: String
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.lg) {
            HStack(spacing: Design.Spacing.md) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: Design.Spacing.xs) {
                    Text(String(localized: "Importing module...", table: "Import", bundle: .module))
                        .font(.headline)
                    Text(verbatim: fileName)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }
            Text(String(localized: "The song is being converted. Editing and playback will be available when the import finishes.", table: "Import", bundle: .module))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(String(localized: "Cancel Import", table: "Import", bundle: .module), action: cancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(Design.Spacing.xxl)
        .frame(width: 440)
        .interactiveDismissDisabled()
    }
}
