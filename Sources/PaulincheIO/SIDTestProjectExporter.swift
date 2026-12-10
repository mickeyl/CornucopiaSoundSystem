import Foundation
import PaulincheCore

/// Exports a SID song as a self-contained C64 project: the 6510 player, the
/// song data, a runnable wrapper with a display that shows the song playing,
/// and everything needed to prove in VICE that the player writes exactly what
/// the host kernel writes.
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
        public var chipModel: String
        public var loadAddress: Int
        public var zeroPageAddress: Int
        public var zeroPageBytes: Int
        /// Player calls of one run through the arrangement.
        public var onePassCalls: Int
        /// Player calls the reference trace and the trace build cover.
        public var traceCalls: Int
        public var softCallCycleBudget: Int
        public var hardCallCycleBudget: Int
        /// What `SIDCallCostEstimator` expects the most expensive traced call
        /// to cost; `make parity` prints how far the measurement lies from it.
        public var estimatedWorstCallCycles: Int
        public var warnings: [String]
        /// "PSID", or "RSID" for a song with samples.
        public var sidFileKind: String
    }

    public static let playerABI = 0
    public static let loadAddress = 0x1000
    public static let zeroPageAddress = 0xfb
    public static let zeroPageBytes = 4
    /// Calls traced beyond the first pass, so the wrap to the start of the
    /// arrangement is part of every comparison.
    public static let callsBeyondFirstPass = 32
    /// Where the init of a `.sid` file with samples lies: in front of the
    /// player, far enough for the frame interrupt it sets up.
    public static let sidFileInitAddress = loadAddress - 0x60
    public static let sidFileHeaderName = "sid-header.bin"
    /// The file `make sid` builds, relative to the project.
    public static let sidFilePath = "build/song.sid"

    private static let resources = [
        ("SIDPlayer", "asm", "player.asm"),
        ("SIDStandalone", "asm", "standalone.asm"),
        ("SIDShowcase", "asm", "showcase.asm"),
        ("sid_parity", "py", "parity.py"),
        ("SIDFile", "asm", "sidfile.asm"),
        ("sid_file_check", "py", "check-sid-file.py"),
    ]

    @discardableResult
    public static func export(
        song: PaulincheSong,
        to outputURL: URL,
        profile: SIDTargetProfile = .c64PAL,
        sidFileInfo: SIDFileHeader.Info? = nil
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
            chipModel: song.sidSettings.chipModel.rawValue,
            loadAddress: loadAddress,
            zeroPageAddress: zeroPageAddress,
            zeroPageBytes: zeroPageBytes,
            onePassCalls: onePass.calls.count,
            traceCalls: trace.calls.count,
            softCallCycleBudget: profile.softCallCycleBudget,
            hardCallCycleBudget: profile.hardCallCycleBudget,
            estimatedWorstCallCycles: SIDCallCostEstimator.estimate(program: program, trace: trace).max() ?? 0,
            warnings: compilation.warnings.map { "\($0.kind)" },
            sidFileKind: program.samples.isEmpty ? "PSID" : "RSID"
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
        try writeText(
            SIDShowcaseTextWriter.write(song: song, program: program),
            to: stagingURL.appendingPathComponent("showcase-text.asm")
        )
        try writeText(SIDReferenceTraceText.text(of: trace, samples: program.samples), to: stagingURL.appendingPathComponent("reference-trace.txt"))
        try sidFileHeader(song: song, program: program, info: sidFileInfo)
            .write(to: stagingURL.appendingPathComponent(sidFileHeaderName), options: [.atomic])
        try writeText(makefile(manifest: manifest, profile: profile), to: stagingURL.appendingPathComponent("Makefile"))
        try writeText(readme(manifest: manifest), to: stagingURL.appendingPathComponent("README.md"))
        let runScriptURL = stagingURL.appendingPathComponent("run-emulator.sh")
        try writeText(runEmulatorScript(chipModel: song.sidSettings.chipModel), to: runScriptURL)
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

    /// A song with samples needs the machine's timer interrupt and so its
    /// own init, which makes the file an RSID.
    static func sidFileHeader(song: PaulincheSong, program: SIDCompiledProgram, info: SIDFileHeader.Info?) -> Data {
        SIDFileHeader.data(
            info: info ?? SIDFileHeader.Info(title: song.title),
            chipModel: song.sidSettings.chipModel,
            initAddress: program.samples.isEmpty ? loadAddress : sidFileInitAddress,
            playAddress: program.samples.isEmpty ? loadAddress + 3 : nil
        )
    }

    private static func writeText(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: [.atomic])
    }

    /// VICE names its SID emulation by engine and model in one number; these
    /// are reSID with either chip.
    static func viceEngineModel(for chipModel: SIDChipModel) -> Int {
        switch chipModel {
            case .mos6581: 256
            case .csg8580: 257
        }
    }

    private static func runEmulatorScript(chipModel: SIDChipModel) -> String {
        """
        #!/usr/bin/env sh
        set -eu

        SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
        PROGRAM=${1:-"$SCRIPT_DIR/build/song.prg"}
        # reSID with the chip the song is written for: 256 is the 6581, 257 the 8580.
        ENGINE_MODEL=${SID_ENGINE_MODEL:-\(viceEngineModel(for: chipModel))}

        if [ -n "${VICE_BIN:-}" ]; then
            VICE="$VICE_BIN"
        elif command -v x64sc >/dev/null 2>&1; then
            VICE=$(command -v x64sc)
        else
            VICE=
            for candidate in \\
                /opt/homebrew/bin/x64sc \\
                /usr/local/bin/x64sc \\
                /Applications/vice-*/bin/x64sc \\
                "$HOME"/Applications/vice-*/bin/x64sc
            do
                if [ -x "$candidate" ]; then
                    VICE="$candidate"
                    break
                fi
            done
        fi

        if [ -z "$VICE" ]; then
            echo "Missing x64sc. Install VICE (brew install vice) or set VICE_BIN=/path/to/x64sc." >&2
            exit 127
        fi

        if [ ! -f "$PROGRAM" ]; then
            echo "Missing $PROGRAM. Run make first." >&2
            exit 2
        fi

        # VICE's default sound fragment (32 frames) starves on outputs with a long
        # I/O cycle, Bluetooth headsets above all: the emulator then waits for the
        # sound buffer forever and the C64 stands still. The largest fragment and
        # a longer buffer play on every output; a song needs no short latency.
        exec "$VICE" -pal -sidenginemodel "$ENGINE_MODEL" -soundfragsize 4 -soundbufsize 100 \\
            -autostartprgmode 1 -autostart "$PROGRAM"

        """
    }

    private static func makefile(manifest: Manifest, profile: SIDTargetProfile) -> String {
        """
        # Generated by Paulinche.
        ASSEMBLER ?= $(shell command -v 64tass || command -v tass64)
        PYTHON ?= python3
        BUILD ?= build

        TRACE_CALLS = \(manifest.traceCalls)
        FRAME_CYCLES = \(profile.cyclesPerPlayerCall)
        SOFT_BUDGET = \(manifest.softCallCycleBudget)
        HARD_BUDGET = \(manifest.hardCallCycleBudget)
        ESTIMATED_WORST = \(manifest.estimatedWorstCallCycles)

        SOURCES = standalone.asm showcase.asm showcase-text.asm player.asm song-config.asm song-data.asm
        ASFLAGS = --cbm-prg -a -q -D PLAYER_BASE=\(manifest.loadAddress) -D PLAYER_ZP=\(manifest.zeroPageAddress)
        PARITY = $(PYTHON) parity.py --reference reference-trace.txt \\
        \t--frame-cycles $(FRAME_CYCLES) --soft-budget $(SOFT_BUDGET) --hard-budget $(HARD_BUDGET) \\
        \t--estimated-worst $(ESTIMATED_WORST)

        .PHONY: all plain sid check-sid run run-plain parity parity-showcase clean

        all: $(BUILD)/song.prg

        plain: $(BUILD)/song-plain.prg

        $(BUILD)/song.prg: MODE = -D TRACE=0 -D SHOWCASE=1
        $(BUILD)/song-plain.prg: MODE = -D TRACE=0 -D SHOWCASE=0
        $(BUILD)/trace.prg: MODE = -D TRACE=1 -D TRACE_CALLS=$(TRACE_CALLS) -D SHOWCASE=0
        $(BUILD)/trace-showcase.prg: MODE = -D TRACE=1 -D TRACE_CALLS=$(TRACE_CALLS) -D SHOWCASE=1

        $(BUILD)/%.prg: $(SOURCES)
        \t@test -n "$(ASSEMBLER)" || { echo "Missing 64tass. Install it (brew install tass64) or set ASSEMBLER=/path/to/64tass." >&2; exit 127; }
        \t@mkdir -p $(BUILD)
        \t$(ASSEMBLER) $(ASFLAGS) $(MODE) -o $@ -L $(BUILD)/$*.lst standalone.asm

        sid: $(BUILD)/song.sid

        $(BUILD)/sidimage.prg: sidfile.asm player.asm song-config.asm song-data.asm
        \t@test -n "$(ASSEMBLER)" || { echo "Missing 64tass. Install it (brew install tass64) or set ASSEMBLER=/path/to/64tass." >&2; exit 127; }
        \t@mkdir -p $(BUILD)
        \t$(ASSEMBLER) $(ASFLAGS) -D TRACE=0 -D SIDFILE_INIT=\(sidFileInitAddress) -o $@ -L $(BUILD)/sidimage.lst sidfile.asm

        $(BUILD)/song.sid: \(sidFileHeaderName) $(BUILD)/sidimage.prg
        \tcat \(sidFileHeaderName) $(BUILD)/sidimage.prg > $@

        check-sid: $(BUILD)/song.sid
        \t$(PYTHON) check-sid-file.py --sid-file $< --reference reference-trace.txt \\
        \t\t--frame-cycles $(FRAME_CYCLES) --dump $(BUILD)/dump-sid.txt

        run: $(BUILD)/song.prg
        \t./run-emulator.sh $<

        run-plain: $(BUILD)/song-plain.prg
        \t./run-emulator.sh $<

        parity: $(BUILD)/trace.prg
        \t$(PARITY) --program $< --dump $(BUILD)/dump.txt

        parity-showcase: $(BUILD)/trace-showcase.prg
        \t$(PARITY) --program $< --dump $(BUILD)/dump-showcase.txt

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
        | `make` | `build/song.prg`, the song as a runnable C64 program with its display |
        | `make run` | plays `build/song.prg` in `x64sc` |
        | `make plain`, `make run-plain` | the same song behind a blank screen: the smallest program around the player |
        | `make parity` | runs the trace build headless and compares every SID register write with `reference-trace.txt` |
        | `make parity-showcase` | the same comparison with the display on |
        | `make sid` | `build/song.sid`, the song as a `.sid` file for SID players (\(manifest.sidFileKind)) |
        | `make check-sid` | plays that file in `vsid` and compares its register writes with `reference-trace.txt` |

        `run-emulator.sh` finds `x64sc` on the `PATH` or in a VICE folder under `/Applications`; `VICE_BIN=/path/to/x64sc` names another one. It starts reSID with the song's chip (\(manifest.chipModel)); `SID_ENGINE_MODEL=256` plays it on a 6581, `257` on an 8580.

        ## The display

        - Order and row the player is at, and for each chip voice the note, the tracker's instrument number, the waveforms of its control register (`T`riangle, `S`aw, `P`ulse, `N`oise) and a bar that follows the gate.
        - The grey band in the lower border is the player call itself; the line below the voices counts the raster lines it takes, now and at its peak.
        - The fourth line is the sample voice; its bar is lit while a sample plays. Samples are 4-bit values that a timer interrupt writes to the volume register, so the chip voices dip with them, and a stock 8580 plays them very quietly.

        ## Files

        - `player.asm`: the Cornucopia SID player (MIT license, see its header).
        - `standalone.asm`: BASIC stub and frame loop around the player; `TRACE=1` builds the bounded parity program, `SHOWCASE=1` adds the display.
        - `showcase.asm`: the display (MIT license); `showcase-text.asm`: its texts for this song, generated.
        - `song-config.asm`, `song-data.asm`: the song, generated.
        - `sidfile.asm`: the C64 image of the `.sid` file (MIT license); `sid-header.bin`: its header with title, author and release, generated. A song with samples becomes an RSID, which sets up its own frame interrupt; any other a PSID.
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
