import Foundation
import PaulincheCore

/// Plays a `.sid` file in VICE's `vsid` and takes down what it writes to the
/// chip. The tune's code runs in the emulator alone; the app sees its
/// register writes and nothing else.
public enum SIDTuneRecorder {
    public enum RecordingError: Error, Equatable, Sendable {
        case notASIDFile
        case moreThanOneChip
        /// `vsid` was not found; it comes with VICE.
        case emulatorMissing
        case emulatorWroteNothing
        case refused(SIDWriteFramer.Refusal)
    }

    public struct Recording: Sendable {
        public var header: SIDFileHeader.Contents
        /// The tune of the file that was played, counted from 1.
        public var song: Int
        public var capture: SIDRegisterCapture
        public var originalProfile: SIDTargetProfile { header.usesNTSC ? .ntscRecording : .c64PAL }
        public var originalCapture: SIDRegisterCapture? = nil
        public var digi: SIDVolumeDigiImport? = nil
    }

    /// Cycles the emulator needs before the tune's first call.
    static let bootCycles = 3_000_000

    public static func record(
        fileURL: URL,
        song: Int? = nil,
        seconds: Double = 90,
        profile: SIDTargetProfile = .c64PAL,
        emulatorURL: URL? = nil
    ) throws -> Recording {
        guard let header = SIDFileHeader.Contents(data: try Data(contentsOf: fileURL)) else {
            throw RecordingError.notASIDFile
        }
        guard !header.usesMoreThanOneChip else { throw RecordingError.moreThanOneChip }
        guard let emulator = emulatorURL ?? emulator() else { throw RecordingError.emulatorMissing }
        let song = min(max(1, song ?? header.startSong), header.songCount)

        let source: SIDTargetProfile = header.usesNTSC ? .ntscRecording : profile
        let dumpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-sid-recording-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: dumpURL) }
        let process = Process()
        process.executableURL = emulator
        process.arguments = [
            "-default", "-console", "-silent", "-warp",
            "-limitcycles", String(bootCycles + Int(seconds * Double(source.clockHz))),
            "-tune", String(song),
            "-sounddev", "dump", "-soundarg", dumpURL.path,
            fileURL.path,
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        guard let dump = try? String(contentsOf: dumpURL, encoding: .ascii) else {
            throw RecordingError.emulatorWroteNothing
        }
        do {
            let capture = try SIDVolumeDigiImport.record(writes: writes(inDump: dump), profile: source)
            return Recording(header: header, song: song, capture: capture.melodic, originalCapture: capture.original, digi: capture.digi)
        } catch let refusal as SIDWriteFramer.Refusal {
            throw RecordingError.refused(refusal)
        }
    }

    /// The emulator's dump has one write per line: cycles since the write
    /// before, register, value.
    static func writes(inDump dump: String) -> [SIDTimedWrite] {
        var writes: [SIDTimedWrite] = []
        var cycle = 0
        for line in dump.split(separator: "\n") {
            let fields = line.split(separator: " ").compactMap { Int($0) }
            guard fields.count == 3, let register = UInt8(exactly: fields[1]), let value = UInt8(exactly: fields[2]) else {
                continue
            }
            cycle += fields[0]
            writes.append(SIDTimedWrite(cycle: cycle, register: register, value: value))
        }
        return writes
    }

    /// `vsid` on the search path or where Homebrew and VICE's own bundles
    /// put it.
    public static func emulator() -> URL? {
        let fileManager = FileManager.default
        let searchPath = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var folders = searchPath + ["/opt/homebrew/bin", "/usr/local/bin"]
        for applications in ["/Applications", NSHomeDirectory() + "/Applications"] {
            let bundles = (try? fileManager.contentsOfDirectory(atPath: applications)) ?? []
            folders += bundles.filter { $0.hasPrefix("vice-") }.sorted().map { "\(applications)/\($0)/bin" }
        }
        return folders.lazy
            .map { URL(fileURLWithPath: $0).appendingPathComponent("vsid") }
            .first { fileManager.isExecutableFile(atPath: $0.path) }
    }
}
