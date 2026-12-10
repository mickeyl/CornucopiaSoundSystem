import Foundation
import PaulincheCore

/// Exports a SID song as a self-contained C64 project: the 6510 player, the
/// song data, a runnable wrapper, and everything needed to prove in VICE that
/// the player writes exactly what the host kernel writes.
public enum SIDTestProjectExporter {
    public enum ExportError: Error, CustomStringConvertible {
        case compilationFailed([SIDCompileIssue])
        case missingResource(String)
        case emptyTrace

        public var description: String {
            switch self {
                case let .compilationFailed(issues):
                    "the song does not compile for the SID target: " + issues.map { "\($0)" }.joined(separator: "; ")
                case let .missingResource(name):
                    "missing bundled resource \(name)"
                case .emptyTrace:
                    "the song plays no player call"
            }
        }
    }

    public struct Manifest: Codable, Equatable, Sendable {
        public var title: String
        public var playerABI: Int
        public var profile: String
        public var loadAddress: Int
        public var zeroPageAddress: Int
        public var zeroPageBytes: Int
        /// Player calls of one run through the arrangement.
        public var onePassCalls: Int
        /// Player calls the reference trace and the trace build cover.
        public var traceCalls: Int
        public var softCallCycleBudget: Int
        public var hardCallCycleBudget: Int
        public var warnings: [String]
    }

    public static let playerABI = 0
    public static let loadAddress = 0x1000
    public static let zeroPageAddress = 0xfb
    public static let zeroPageBytes = 4
    /// Calls traced beyond the first pass, so the wrap to the start of the
    /// arrangement is part of every comparison.
    public static let callsBeyondFirstPass = 32

    private static let resources = [
        ("SIDPlayer", "asm", "player.asm"),
        ("SIDStandalone", "asm", "standalone.asm"),
        ("sid_parity", "py", "parity.py"),
    ]

    @discardableResult
    public static func export(
        song: PaulincheSong,
        to outputURL: URL,
        profile: SIDTargetProfile = .c64PAL
    ) throws -> Manifest {
        let compilation = SIDProgramCompiler.compile(song: song, profile: profile)
        guard let program = compilation.program else {
            throw ExportError.compilationFailed(compilation.errors)
        }
        let onePass = SIDPlaybackReferencePlayer.traceOnePass(program: program, songTitle: song.title)
        guard !onePass.calls.isEmpty else { throw ExportError.emptyTrace }
        let trace = SIDPlaybackReferencePlayer.trace(
            program: program,
            songTitle: song.title,
            calls: onePass.calls.count + callsBeyondFirstPass
        )
        let manifest = Manifest(
            title: song.title,
            playerABI: playerABI,
            profile: profile.id,
            loadAddress: loadAddress,
            zeroPageAddress: zeroPageAddress,
            zeroPageBytes: zeroPageBytes,
            onePassCalls: onePass.calls.count,
            traceCalls: trace.calls.count,
            softCallCycleBudget: profile.softCallCycleBudget,
            hardCallCycleBudget: profile.hardCallCycleBudget,
            warnings: compilation.warnings.map { "\($0.kind)" }
        )

        let fileManager = FileManager.default
        let stagingURL = outputURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(outputURL.lastPathComponent).tmp-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: stagingURL) }
        try fileManager.createDirectory(at: stagingURL, withIntermediateDirectories: true)

        for (name, fileExtension, target) in resources {
            guard let url = Bundle.module.url(forResource: name, withExtension: fileExtension) else {
                throw ExportError.missingResource("\(name).\(fileExtension)")
            }
            try fileManager.copyItem(at: url, to: stagingURL.appendingPathComponent(target))
        }
        let songData = SIDSongDataWriter.write(program, title: song.title)
        try writeText(songData.configuration, to: stagingURL.appendingPathComponent("song-config.asm"))
        try writeText(songData.data, to: stagingURL.appendingPathComponent("song-data.asm"))
        try writeText(SIDReferenceTraceText.text(of: trace), to: stagingURL.appendingPathComponent("reference-trace.txt"))
        try writeText(makefile(manifest: manifest, profile: profile), to: stagingURL.appendingPathComponent("Makefile"))
        try writeText(readme(manifest: manifest), to: stagingURL.appendingPathComponent("README.md"))
        let runScriptURL = stagingURL.appendingPathComponent("run-emulator.sh")
        try writeText(runEmulatorScript, to: runScriptURL)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runScriptURL.path)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: stagingURL.appendingPathComponent("test-project.json"), options: [.atomic])

        if fileManager.fileExists(atPath: outputURL.path) {
            try fileManager.removeItem(at: outputURL)
        }
        try fileManager.moveItem(at: stagingURL, to: outputURL)
        return manifest
    }

    private static func writeText(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: [.atomic])
    }

    private static let runEmulatorScript = """
        #!/bin/sh
        set -e
        cd "$(dirname "$0")"
        exec make parity

        """

    private static func makefile(manifest: Manifest, profile: SIDTargetProfile) -> String {
        """
        # Generated by Paulinche.
        ASSEMBLER ?= $(shell command -v 64tass || command -v tass64)
        EMULATOR ?= x64sc
        PYTHON ?= python3
        BUILD ?= build

        TRACE_CALLS = \(manifest.traceCalls)
        FRAME_CYCLES = \(profile.cyclesPerPlayerCall)
        SOFT_BUDGET = \(manifest.softCallCycleBudget)
        HARD_BUDGET = \(manifest.hardCallCycleBudget)

        SOURCES = standalone.asm player.asm song-config.asm song-data.asm
        ASFLAGS = --cbm-prg -a -q -D PLAYER_BASE=\(manifest.loadAddress) -D PLAYER_ZP=\(manifest.zeroPageAddress)

        .PHONY: all run parity clean

        all: $(BUILD)/song.prg

        $(BUILD)/song.prg: $(SOURCES)
        \t@mkdir -p $(BUILD)
        \t$(ASSEMBLER) $(ASFLAGS) -D TRACE=0 -o $@ -L $(BUILD)/song.lst standalone.asm

        $(BUILD)/trace.prg: $(SOURCES)
        \t@mkdir -p $(BUILD)
        \t$(ASSEMBLER) $(ASFLAGS) -D TRACE=1 -D TRACE_CALLS=$(TRACE_CALLS) -o $@ -L $(BUILD)/trace.lst standalone.asm

        run: $(BUILD)/song.prg
        \t$(EMULATOR) -pal -autostart $<

        parity: $(BUILD)/trace.prg
        \t$(PYTHON) parity.py --program $< --reference reference-trace.txt --dump $(BUILD)/dump.txt \\
        \t\t--frame-cycles $(FRAME_CYCLES) --soft-budget $(SOFT_BUDGET) --hard-budget $(HARD_BUDGET)

        clean:
        \trm -rf $(BUILD)

        """
    }

    private static func readme(manifest: Manifest) -> String {
        """
        # \(manifest.title) — C64 SID test project

        Generated by Paulinche. The project needs `64tass` and VICE (`x64sc`).

        | Command | Result |
        | --- | --- |
        | `make` | `build/song.prg`, the song as a runnable C64 program |
        | `make run` | plays `build/song.prg` in `x64sc` |
        | `make parity` | runs the trace build headless and compares every SID register write with `reference-trace.txt` |

        ## Files

        - `player.asm`: the Cornucopia SID player (MIT license, see its header).
        - `standalone.asm`: BASIC stub and frame loop around the player; `TRACE=1` builds the bounded parity program.
        - `song-config.asm`, `song-data.asm`: the song, generated.
        - `reference-trace.txt`: what the host player kernel writes, one player call per line: \(manifest.traceCalls) calls, of which the first \(manifest.onePassCalls) are one run through the arrangement.
        - `parity.py`: the comparator.

        ## Player ABI v\(manifest.playerABI)

        - `init` at `$\(hex(manifest.loadAddress))`, `play` at `$\(hex(manifest.loadAddress + 3))`; call `play` once per PAL frame.
        - Zero page `$\(hex(manifest.zeroPageAddress))` to `$\(hex(manifest.zeroPageAddress + manifest.zeroPageBytes - 1))`, used only inside the two calls.
        - `play` takes and masks no interrupt. A hard restart waits 300 cycles inside the call; call `play` where no badline falls into it, as `standalone.asm` does at raster line `$fb`.
        - Cycle budget per call: \(manifest.softCallCycleBudget) as target, \(manifest.hardCallCycleBudget) as limit. `make parity` reports the measured worst case.

        """
    }

    private static func hex(_ value: Int) -> String {
        String(value, radix: 16)
    }
}
