import AppKit
import PaulincheCore
import PaulincheIO
import UniformTypeIdentifiers

/// The C64 side of the export: a SID song as a test project, and that project
/// playing in VICE on the real 6510 player.
extension PaulincheAppModel {
    /// Exports into the caches and plays from there: the shortest way from
    /// the pattern editor to the song on the target machine.
    func playSongInC64Emulator() {
        guard song.soundTarget == .commodoreSID else { return }
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Paulinche", isDirectory: true)
            .appendingPathComponent("C64 Preview", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            statusMessage = SIDStrings.text("C64 export failed: \("\(error)")")
            return
        }
        exportC64TestProject(to: directory.appendingPathComponent(c64TestProjectFileName), opensEmulator: true)
    }

    func exportC64TestProjectWithPanel(opensEmulator: Bool = false) {
        guard song.soundTarget == .commodoreSID else { return }
        let panel = NSSavePanel()
        panel.title = SIDStrings.text("Export C64 Test Project")
        panel.allowedContentTypes = [.paulincheC64TestProject]
        panel.nameFieldStringValue = c64TestProjectFileName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exportC64TestProject(to: url, opensEmulator: opensEmulator)
    }

    func stopC64Emulator() {
        exportedProjectRunner.stop()
    }

    private var c64TestProjectFileName: String {
        let trimmedTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmedTitle.isEmpty ? "Untitled" : trimmedTitle.replacingOccurrences(of: "/", with: "-")
        return "\(baseName).sid-test"
    }

    private func exportC64TestProject(to url: URL, opensEmulator: Bool) {
        // The emulator of an earlier run may still play from this folder.
        exportedProjectRunner.stop()
        do {
            try SIDTestProjectExporter.export(song: song, to: url)
        } catch let SIDTestProjectExporter.ExportError.compilationFailed(issues) {
            statusMessage = SIDStrings.text("C64 check failed: \(SIDCompileIssueDescription.summary(of: issues))")
            return
        } catch {
            statusMessage = SIDStrings.text("C64 export failed: \("\(error)")")
            return
        }
        guard opensEmulator else {
            statusMessage = SIDStrings.text("Exported \(url.lastPathComponent)")
            return
        }
        do {
            try exportedProjectRunner.run(target: "run", in: url) { [weak self] failure in
                self?.statusMessage = SIDStrings.text(
                    "C64 build or VICE start failed (exit \(Int(failure.exitStatus))): \(failure.reason)"
                )
            }
            statusMessage = SIDStrings.text("Building \(url.lastPathComponent) and starting it in VICE")
        } catch {
            statusMessage = SIDStrings.text("VICE start failed: \("\(error)")")
        }
    }
}
