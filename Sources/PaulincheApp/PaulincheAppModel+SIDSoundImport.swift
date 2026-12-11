import AppKit
import PaulincheCore
import PaulincheIO
import UniformTypeIdentifiers

extension PaulincheAppModel {
    /// File menu: records a `.sid` tune in the C64 emulator and opens a new
    /// C64 song with instruments fitted to its sounds.
    func importSIDSoundsWithPanel() {
        let panel = NSOpenPanel()
        panel.title = SIDStrings.text("Import Sounds from SID File")
        if let type = UTType(filenameExtension: "sid") { panel.allowedContentTypes = [type] }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importSIDSounds(from: url)
    }

    func importSIDSounds(from url: URL) {
        guard !isImportingSIDSounds else { return }
        isImportingSIDSounds = true
        let name = url.lastPathComponent
        statusMessage = SIDStrings.text("Recording \(name) in the C64 emulator…")
        Task { @MainActor in
            // The emulator plays the tune faster than real time, but it
            // still takes seconds.
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try SIDTuneSoundImport(fileURL: url) }
            }.value
            isImportingSIDSounds = false
            switch outcome {
                case let .success(imported):
                    guard !imported.result.sounds.isEmpty else {
                        statusMessage = SIDStrings.text("\(name) has no sounds to import")
                        return
                    }
                    guard openImportedSIDSounds(imported.song, tune: imported.title) else { return }
                    statusMessage = SIDSoundImportText.summary(of: imported)
                case let .failure(error):
                    statusMessage = SIDSoundImportText.failure(error, fileName: name)
            }
        }
    }
}
