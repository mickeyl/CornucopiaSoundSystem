import Foundation

/// Runs `make <target>` in an exported project, the way its README tells a
/// user to, and keeps at most one such run alive: starting the next one ends
/// the emulator the previous one opened.
@MainActor
final class ExportedProjectRunner {
    struct Failure: Equatable {
        var exitStatus: Int32
        /// Last line the build or the emulator wrote, which names the reason.
        var reason: String
    }

    enum LaunchError: Error, CustomStringConvertible {
        case missingMakefile

        var description: String {
            switch self {
                case .missingMakefile: "the project has no Makefile"
            }
        }
    }

    static let logFileName = "run.log"
    /// An app started from the Finder does not see Homebrew's tools.
    private static let toolDirectories = ["/opt/homebrew/bin", "/usr/local/bin"]

    private var process: Process?

    func run(
        target: String,
        in projectURL: URL,
        onSuccess: (@MainActor () -> Void)? = nil,
        onFailure: @escaping @MainActor (Failure) -> Void
    ) throws {
        guard FileManager.default.fileExists(atPath: projectURL.appendingPathComponent("Makefile").path) else {
            throw LaunchError.missingMakefile
        }
        stop()

        let logURL = projectURL.appendingPathComponent(Self.logFileName)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let log = try FileHandle(forWritingTo: logURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/make")
        process.arguments = [target]
        process.currentDirectoryURL = projectURL
        var environment = ProcessInfo.processInfo.environment
        let inheritedPath = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = (Self.toolDirectories + [inheritedPath]).joined(separator: ":")
        process.environment = environment
        process.standardOutput = log
        process.standardError = log
        process.terminationHandler = { finished in
            try? log.close()
            // A run this runner ended itself is neither a failure nor done.
            guard finished.terminationReason == .exit else { return }
            guard finished.terminationStatus != 0 else {
                if let onSuccess { Task { @MainActor in onSuccess() } }
                return
            }
            let failure = Failure(exitStatus: finished.terminationStatus, reason: Self.lastLine(of: logURL))
            Task { @MainActor in onFailure(failure) }
        }
        try process.run()
        self.process = process
    }

    func stop() {
        guard let process, process.isRunning else { return }
        // make hands the signal on to the emulator it started.
        process.terminate()
        self.process = nil
    }

    /// make's own closing line only repeats the exit status; the line before
    /// it is what the failing tool said.
    nonisolated static func lastLine(of logURL: URL) -> String {
        guard let data = try? Data(contentsOf: logURL) else { return "" }
        return String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty && !$0.hasPrefix("make:") && !$0.hasPrefix("make[") } ?? ""
    }
}
