import Foundation
import PaulincheCore
import PaulincheEngine
import PaulincheIO
import PaulincheControl

enum CLIError: Error, CustomStringConvertible {
    case invalidArguments(String)
    case missingPath
    case invalidTimeOption(String)
    case unknownCommand(String)
    case unknownProfile(String)
    case unknownDisplayMode(String)
    case targetLabFailed(TargetStatus)
    case targetLabBatchFailed(warnings: Int, errors: Int)
    case unsupportedTargetLabFile(String)
    case missingCompiledPackage
    case emulatorLaunchFailed(Int32)

    var description: String {
        switch self {
            case let .invalidArguments(message):
                message
            case .missingPath:
                "missing path"
            case let .invalidTimeOption(flag):
                "\(flag) requires a finite time in seconds that fits in the frame counter (positive for --seconds, nonnegative for --trim)"
            case let .unknownCommand(command):
                "unknown command \(command)"
            case let .unknownProfile(profile):
                "unknown target profile \(profile)"
            case let .unknownDisplayMode(mode):
                "unknown OCS display mode \(mode); expected debug or showcase"
            case let .targetLabFailed(status):
                "target lab failed with status \(status.rawValue.uppercased())"
            case let .targetLabBatchFailed(warnings, errors):
                "target lab batch failed with \(errors) errors and \(warnings) warnings"
            case let .unsupportedTargetLabFile(path):
                "unsupported target lab file \(path)"
            case .missingCompiledPackage:
                "target lab could not compile an OCS package"
            case let .emulatorLaunchFailed(status):
                "emulator launch failed with exit \(status)"
        }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())

do {
    try run(arguments)
} catch {
    fputs("paulinche: \(error)\n", stderr)
    exit(1)
}

func run(_ arguments: [String]) throws {
    guard let command = arguments.first else {
        try runDemo()
        return
    }

    switch command {
        case "inspect-mod":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let song = try MODImporter.importSong(from: URL(fileURLWithPath: arguments[1]))
            printSummary(song)
            let bank = MODImporter.importedSampleBank(from: song)
            print("Imported bank: \(bank.samples.count) samples")
        case "inspect-xm":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let song = try XMImporter.importSong(from: URL(fileURLWithPath: arguments[1]))
            printSummary(song)
            let bank = XMImporter.importedSampleBank(from: song)
            print("Imported bank: \(bank.samples.count) samples")
        case "inspect-s3m":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let song = try LibXMPModuleImporter.importSong(from: URL(fileURLWithPath: arguments[1]))
            printSummary(song)
            let bank = LibXMPModuleImporter.importedSampleBank(from: song)
            print("Imported bank: \(bank.samples.count) samples")
        case "inspect-hippel":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let conversion = try hippelConversion(path: arguments[1], options: Array(arguments.dropFirst(2)))
            printSummary(conversion.song)
            print("Sub-songs: \(conversion.subSongCount)")
            print("Conversion report:")
            for line in conversion.report {
                print("  - \(line)")
            }
        case "inspect-project":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            printSummary(try ProjectStore.load(from: URL(fileURLWithPath: arguments[1])))
        case "target-lab":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let options = try targetLabOptions(from: arguments)
            let song = try loadTargetLabSong(from: URL(fileURLWithPath: arguments[1]))
            let report = TargetLabAnalyzer.analyze(song: song, profile: options.profile)
            if options.outputsJSON {
                try printTargetLabJSON(report)
            } else {
                printTargetLabReport(report)
            }
            if options.shouldFail(for: report.status) {
                throw CLIError.targetLabFailed(report.status)
            }
        case "compile-ocs":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let options = try targetLabOptions(from: arguments)
            let song = try loadTargetLabSong(from: URL(fileURLWithPath: arguments[1]))
            let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: options.profile)
            guard let package = result.package else {
                printTargetLabReport(result.report)
                throw CLIError.missingCompiledPackage
            }
            if let outputURL = options.outputURL {
                let manifest = try OCSPackageExporter.export(result, to: outputURL)
                print("Exported OCS package: \(outputURL.path)")
                print("Manifest: manifest.json")
                print("Samples: \(manifest.sampleFiles.count)")
                print("Events: \(manifest.eventFile)")
            }
            if options.outputsJSON {
                try printOCSPackageJSON(package)
            } else {
                printOCSPackage(package)
            }
        case "export-ocs-test":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let options = try targetLabOptions(from: arguments)
            let inputURL = URL(fileURLWithPath: arguments[1])
            let outputURL = options.outputURL ?? inputURL
                .deletingPathExtension()
                .appendingPathExtension("ocs-test")
            let song = try loadTargetLabSong(from: inputURL)
            let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: options.profile)
            guard result.package != nil else {
                printTargetLabReport(result.report)
                throw CLIError.missingCompiledPackage
            }
            let manifest = try OCSTestProjectExporter.export(
                result,
                to: outputURL,
                traceFileName: options.traceFileName ?? "paulinche.trace",
                displayMode: options.displayMode
            )
            print("Exported OCS test project: \(outputURL.path)")
            print("Package: \(manifest.packagePath)")
            print("Player: \(manifest.assemblerPath)")
            print("Display: \(manifest.displayMode.title)")
            print("Run: cd \(outputURL.path) && make run")
            if options.runsEmulator {
                try runEmulatorScript(at: outputURL)
            }
        case "target-lab-batch":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let options = try targetLabOptions(from: arguments)
            let entries = targetLabBatchEntries(at: URL(fileURLWithPath: arguments[1]), options: options)
            if options.outputsJSON {
                try printTargetLabBatchJSON(entries)
            } else {
                printTargetLabBatch(entries, profile: options.profile)
            }
            let warnings = entries.filter { $0.status == .warning }.count
            let errors = entries.filter { $0.status == .fail }.count
            if (options.failsOnWarning && (warnings > 0 || errors > 0)) || (options.failsOnError && errors > 0) {
                throw CLIError.targetLabBatchFailed(warnings: warnings, errors: errors)
            }
        case "convert-mod":
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let song = try MODImporter.importSong(from: URL(fileURLWithPath: arguments[1]))
            try ProjectStore.save(song, to: URL(fileURLWithPath: arguments[2]))
            print("Saved \(arguments[2])")
        case "convert-xm":
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let song = try XMImporter.importSong(from: URL(fileURLWithPath: arguments[1]))
            try ProjectStore.save(song, to: URL(fileURLWithPath: arguments[2]))
            print("Saved \(arguments[2])")
        case "convert-s3m":
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let song = try LibXMPModuleImporter.importSong(from: URL(fileURLWithPath: arguments[1]))
            try ProjectStore.save(song, to: URL(fileURLWithPath: arguments[2]))
            print("Saved \(arguments[2])")
        case "convert-hippel":
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let conversion = try hippelConversion(path: arguments[1], options: Array(arguments.dropFirst(3)))
            try ProjectStore.save(conversion.song, to: URL(fileURLWithPath: arguments[2]))
            print("Saved \(arguments[2]) (sub-song \(conversion.subSong + 1) of \(conversion.subSongCount))")
        case "render-hippel":
            // The module replayed directly, to compare with a converted project.
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let options = Array(arguments.dropFirst(3))
            let sampleRate = 44_100.0
            let channels = try HippelReferenceRenderer.renderChannels(
                Data(contentsOf: URL(fileURLWithPath: arguments[1])), subSong: hippelSubSong(options), sampleRate: sampleRate)
            if options.contains("--stems") {
                let outputURL = URL(fileURLWithPath: arguments[2], isDirectory: true)
                try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
                for (channel, samples) in channels.enumerated() {
                    try WAVExporter.writeMonoFloatWAV(
                        samples: samples, sampleRate: sampleRate,
                        to: outputURL.appendingPathComponent(String(format: "channel-%02d.wav", channel + 1)))
                }
                print("Rendered \(channels.count) channel stems to \(outputURL.path)")
            } else {
                let stereo = HippelReferenceRenderer.stereoMix(channels)
                try WAVExporter.writeStereoFloatWAV(left: stereo.left, right: stereo.right, sampleRate: sampleRate,
                                                    to: URL(fileURLWithPath: arguments[2]))
                print("Rendered \(stereo.left.count) stereo frames to \(arguments[2])")
            }
        case "render-tfmx":
            // The TFMX song replayed directly, to compare with a converted project.
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let options = Array(arguments.dropFirst(3))
            let seconds = try renderTimeOption("--seconds", in: options, defaultValue: 600)
            let trim = try renderTimeOption("--trim", in: options, defaultValue: 0)
            let parts = try TFMXImporter.load(from: URL(fileURLWithPath: arguments[1]))
            var rendering = try TFMXReferenceRenderer.render(mdat: parts.mdat, smpl: parts.smpl,
                                                             subSong: hippelSubSong(options), maximumSeconds: seconds)
            // --trim drops the song's start: a conversion starts its notes
            // on the row, the conversion's lead ahead of TFMX.
            if trim > 0 {
                let frames = Int((trim * rendering.sampleRate).rounded())
                rendering.channels = rendering.channels.map { Array($0.dropFirst(frames)) }
            }
            if options.contains("--stems") {
                let outputURL = URL(fileURLWithPath: arguments[2], isDirectory: true)
                try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
                for (channel, samples) in rendering.channels.enumerated() {
                    try WAVExporter.writeMonoFloatWAV(
                        samples: samples, sampleRate: rendering.sampleRate,
                        to: outputURL.appendingPathComponent(String(format: "channel-%02d.wav", channel + 1)))
                }
                print("Rendered \(rendering.channels.count) channel stems to \(outputURL.path) (\(rendering.variant))")
            } else {
                let stereo = TFMXReferenceRenderer.stereoMix(rendering)
                try WAVExporter.writeStereoFloatWAV(left: stereo.left, right: stereo.right, sampleRate: rendering.sampleRate,
                                                    to: URL(fileURLWithPath: arguments[2]))
                print("Rendered \(stereo.left.count) stereo frames to \(arguments[2]) (\(rendering.variant))")
            }
        case "convert-tfmx":
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let url = URL(fileURLWithPath: arguments[1])
            let parts = try TFMXImporter.load(from: url)
            let options = Array(arguments.dropFirst(3))
            let conversion = try TFMXImporter.convert(mdat: parts.mdat, smpl: parts.smpl, title: TFMXImporter.title(for: url),
                                                      subSong: hippelSubSong(options))
            try ProjectStore.save(conversion.song, to: URL(fileURLWithPath: arguments[2]))
            if options.contains("--report") { print(conversion.report.joined(separator: "\n")) }
            print(String(format: "Saved %@ (sub-song %d of %d, lead %.4f s)", arguments[2], conversion.subSong + 1,
                         conversion.subSongCount, conversion.leadSeconds))
        case "inspect-tfmx":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let parts = try TFMXImporter.load(from: URL(fileURLWithPath: arguments[1]))
            print(try TFMXImporter.describe(mdat: parts.mdat, smpl: parts.smpl).joined(separator: "\n"))
        case "analyse-tfmx":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let parts = try TFMXImporter.load(from: URL(fileURLWithPath: arguments[1]))
            let options = Array(arguments.dropFirst(2))
            if options.contains("--classify") {
                print(try TFMXAnalysis.classify(mdat: parts.mdat, smpl: parts.smpl, subSong: hippelSubSong(options),
                                                seconds: optionValue("--seconds", in: options).flatMap(Double.init) ?? 120)
                    .joined(separator: "\n"))
                break
            }
            print(try TFMXAnalysis.analyse(mdat: parts.mdat, smpl: parts.smpl, subSong: hippelSubSong(options),
                                           seconds: optionValue("--seconds", in: options).flatMap(Double.init) ?? 120,
                                           dumpMacro: optionValue("--macro", in: options).flatMap { Int($0, radix: 16) })
                .joined(separator: "\n"))
        case "trace-tfmx":
            // Paula writes tick by tick, as TFMXreplay's tfmxtrace prints them:
            // trace-tfmx <mdat> [song number] [ticks] [variant] [mix|sid [setting]]
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let parts = try TFMXImporter.load(from: URL(fileURLWithPath: arguments[1]))
            let rest = Array(arguments.dropFirst(2))
            print(try TFMXTrace.trace(mdat: parts.mdat, smpl: parts.smpl,
                                      songNumber: rest.first.flatMap(Int.init) ?? 0,
                                      ticks: rest.count > 1 ? Int(rest[1]) ?? 500 : 500,
                                      variant: rest.count > 2 ? rest[2] : nil,
                                      mode: rest.count > 3 ? rest[3] : nil,
                                      mixSetting: rest.count > 4 ? Int(rest[4]) ?? 0 : 0), terminator: "")
        case "render-xm":
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let sampleRate = arguments.count >= 4 ? (Double(arguments[3]) ?? 44_100) : 44_100
            let song = try XMImporter.importSong(from: URL(fileURLWithPath: arguments[1]))
            let audio = OfflineRenderer.render(song: song, options: OfflineRenderOptions(sampleRate: sampleRate, maxSeconds: 180))
            try WAVExporter.writeMonoFloatWAV(samples: audio, sampleRate: sampleRate, to: URL(fileURLWithPath: arguments[2]))
            print("Rendered \(audio.count) frames to \(arguments[2])")
        case "render-project":
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let sampleRate = arguments.count >= 4 ? (Double(arguments[3]) ?? 44_100) : 44_100
            let song = try ProjectStore.load(from: URL(fileURLWithPath: arguments[1]))
            let audio = switch song.soundTarget {
                case .amigaOCS:
                    OfflineRenderer.render(song: song, options: OfflineRenderOptions(sampleRate: sampleRate, maxSeconds: 180))
                case .commodoreSID:
                    try SIDOfflineRenderer.render(song: song, sampleRate: sampleRate)
            }
            try WAVExporter.writeMonoFloatWAV(samples: audio, sampleRate: sampleRate, to: URL(fileURLWithPath: arguments[2]))
            print("Rendered \(audio.count) frames to \(arguments[2])")
        case "render-project-stereo":
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let sampleRate = arguments.count >= 4 ? (Double(arguments[3]) ?? 44_100) : 44_100
            let stereoSeparation = arguments.count >= 5 ? (Double(arguments[4]) ?? 1) : 1
            let wavetableHeadroom = arguments.count >= 6
                ? (Double(arguments[5]) ?? WavetableInstrument.defaultOscillatorHeadroom)
                : WavetableInstrument.defaultOscillatorHeadroom
            let song = try ProjectStore.load(from: URL(fileURLWithPath: arguments[1]))
            let stereo = renderRealtimeStereo(
                song: song,
                sampleRate: sampleRate,
                stereoSeparation: stereoSeparation,
                wavetableHeadroom: wavetableHeadroom
            )
            try WAVExporter.writeStereoFloatWAV(
                left: stereo.left,
                right: stereo.right,
                sampleRate: sampleRate,
                to: URL(fileURLWithPath: arguments[2])
            )
            print(
                "Rendered \(stereo.left.count) stereo frames to \(arguments[2]) "
                    + "separation=\(min(1, max(0, stereoSeparation))) "
                    + "wavetableHeadroom=\(WavetableInstrument.clampedOscillatorHeadroom(wavetableHeadroom))"
            )
        case "render-project-stems":
            guard arguments.count >= 3 else { throw CLIError.missingPath }
            let sampleRate = arguments.count >= 4 ? (Double(arguments[3]) ?? 44_100) : 44_100
            let song = try ProjectStore.load(from: URL(fileURLWithPath: arguments[1]))
            let outputURL = URL(fileURLWithPath: arguments[2], isDirectory: true)
            try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
            for channel in 0..<song.channelCount {
                let stereo = renderRealtimeStereo(
                    song: song,
                    sampleRate: sampleRate,
                    soloedChannels: [channel]
                )
                let mono = zip(stereo.left, stereo.right).map(+)
                let stemURL = outputURL.appendingPathComponent(
                    String(format: "channel-%02d.wav", channel + 1)
                )
                try WAVExporter.writeMonoFloatWAV(samples: mono, sampleRate: sampleRate, to: stemURL)
            }
            print("Rendered \(song.channelCount) channel stems to \(outputURL.path)")
        case "make-stress-project":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let channels = arguments.count >= 3 ? (Int(arguments[2]) ?? 30) : 30
            let rows = arguments.count >= 4 ? (Int(arguments[3]) ?? 128) : 128
            let song = makeStressSong(channelCount: channels, rowCount: rows)
            try ProjectStore.save(song, to: URL(fileURLWithPath: arguments[1]))
            print("Saved stress project \(arguments[1]) channels=\(song.channelCount) rows=\(rows)")
        case "make-synth-demo-project":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let song = WavetableDemoSong.make()
            try ProjectStore.save(song, to: URL(fileURLWithPath: arguments[1]))
            print("Saved synth demo project \(arguments[1]) instruments=\(song.instruments.count)")
        case "make-synth-showcase-project":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let song = WavetableDemoSong.make()
            try ProjectStore.save(song, to: URL(fileURLWithPath: arguments[1]))
            print("Saved synth showcase project \(arguments[1]) instruments=\(song.instruments.count) patterns=\(song.patterns.count)")
        case "make-percussive-chip-demo-project":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let song = PercussiveChipDemoSong.make()
            try ProjectStore.save(song, to: URL(fileURLWithPath: arguments[1]))
            print("Saved percussive chip demo project \(arguments[1]) instruments=\(song.instruments.count) patterns=\(song.patterns.count)")
        case "make-ocs-smoke-projects":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let outputURL = URL(fileURLWithPath: arguments[1], isDirectory: true)
            try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
            let fixtures = OCSPlayerSmokeFixtures.all()
            for fixture in fixtures {
                let url = outputURL.appendingPathComponent(fixture.id).appendingPathExtension("paulinche")
                try ProjectStore.save(fixture.song, to: url)
                print("Saved \(fixture.id): \(url.path)")
                print("  \(fixture.purpose)")
            }
            print("Saved \(fixtures.count) OCS smoke projects to \(outputURL.path)")
        case "make-ocs-parity-projects":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let outputURL = URL(fileURLWithPath: arguments[1], isDirectory: true)
            try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
            let fixtures = OCSPlayerParityFixtures.all()
            for fixture in fixtures {
                let url = outputURL.appendingPathComponent(fixture.id).appendingPathExtension("paulinche")
                try ProjectStore.save(fixture.song, to: url)
                print("Saved \(fixture.id): \(url.path)")
                print("  \(fixture.purpose)")
            }
            print("Saved \(fixtures.count) OCS parity projects to \(outputURL.path)")
        case "make-sid-parity-projects":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let outputURL = URL(fileURLWithPath: arguments[1], isDirectory: true)
            try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
            let fixtures = SIDPlayerParityFixtures.all()
            for fixture in fixtures {
                let url = outputURL.appendingPathComponent(fixture.id).appendingPathExtension("paulinche")
                try ProjectStore.save(fixture.song, to: url)
                print("Saved \(fixture.id): \(url.path)")
                print("  \(fixture.purpose)")
            }
            print("Saved \(fixtures.count) SID parity projects to \(outputURL.path)")
        case "make-sid-factory-tour":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let song = SIDFactoryLibrary.tourSong()
            try ProjectStore.save(song, to: URL(fileURLWithPath: arguments[1]))
            print("Saved the tour of \(song.instruments.count) factory instruments to \(arguments[1])")
        case "sid-call-work":
            // Calibration aid for `SIDCallCostEstimator`: one line of work counts per traced call.
            guard arguments.count >= 3, let calls = Int(arguments[2]) else { throw CLIError.missingPath }
            let song = try ProjectStore.load(from: URL(fileURLWithPath: arguments[1]))
            guard let program = SIDProgramCompiler.compile(song: song).program else { throw CLIError.missingPath }
            let trace = SIDPlaybackReferencePlayer.trace(program: program, calls: calls)
            for work in SIDCallCostEstimator.work(program: program, trace: trace) {
                print(work.values.map(String.init).joined(separator: " "))
            }
        case "sid-call-estimate":
            // Calibration aid for `SIDCallCostEstimator`: the estimated cycles of every traced call.
            guard arguments.count >= 3, let calls = Int(arguments[2]) else { throw CLIError.missingPath }
            let song = try ProjectStore.load(from: URL(fileURLWithPath: arguments[1]))
            guard let program = SIDProgramCompiler.compile(song: song).program else { throw CLIError.missingPath }
            let trace = SIDPlaybackReferencePlayer.trace(program: program, calls: calls)
            for cycles in SIDCallCostEstimator.estimate(program: program, trace: trace) {
                print(cycles)
            }
        case "check-sid-target":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let report = SIDTargetAnalyzer.analyze(song: try ProjectStore.load(from: URL(fileURLWithPath: arguments[1])))
            printSIDTargetReport(report)
            if report.status == .blocked { exit(1) }
        case "export-sid-test":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let options = try targetLabOptions(from: arguments)
            let inputURL = URL(fileURLWithPath: arguments[1])
            let outputURL = options.outputURL ?? inputURL
                .deletingPathExtension()
                .appendingPathExtension("sid-test")
            let manifest = try SIDTestProjectExporter.export(song: try ProjectStore.load(from: inputURL), to: outputURL)
            print("Exported SID test project: \(outputURL.path)")
            print("Player: ABI v\(manifest.playerABI) at $\(String(manifest.loadAddress, radix: 16))")
            print("Trace: \(manifest.traceCalls) calls, \(manifest.onePassCalls) in the first pass")
            for warning in manifest.warnings {
                print("Warning: \(warning)")
            }
            print("Play: cd \(outputURL.path) && make run")
            print("Check: cd \(outputURL.path) && make parity")
            if options.runsEmulator {
                try runMake(target: "run", at: outputURL)
            }
        case "import-sid-sounds":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            try importSIDSounds(arguments: Array(arguments.dropFirst()))
        case "make-ocs-sketch-project":
            guard arguments.count >= 2 else { throw CLIError.missingPath }
            let song = OCSPlayerSmokeFixtures.sketchStarterSong()
            try ProjectStore.save(song, to: URL(fileURLWithPath: arguments[1]))
            print("Saved OCS sketch project \(arguments[1]) instruments=\(song.instruments.count)")
        default:
            throw CLIError.unknownCommand(command)
    }
}

private func printSIDTargetReport(_ report: SIDTargetReport) {
    let status = switch report.status {
        case .passed: "PASS"
        case .passedWithNotes: "PASS WITH NOTES"
        case .blocked: "BLOCKED"
    }
    print("C64 target check: \(status)")
    for issue in report.issues {
        let place = issue.location.map { " at pattern \($0.patternID) row \($0.row) channel \($0.channel + 1)" } ?? ""
        print("  \(issue.severity == .error ? "error" : "note"): \(issue.kind)\(place)")
    }
    if let cost = report.callCost {
        print("  Worst player call: about \(cost.worstCycles) cycles (+/- \(cost.toleranceCycles)) at order \(cost.worstOrder), "
            + "pattern \(cost.worstPatternID), row \(cost.worstRow); target \(cost.targetCycles), limit \(cost.limitCycles)")
        print("  Mean player call: about \(cost.meanCycles) cycles; \(cost.callsOverTarget) of \(cost.callCount) calls above the target"
            + (cost.isTruncated ? " (the arrangement does not close; later calls are unknown)" : ""))
    }
    if let memory = report.memory {
        print("  Memory: \(memory.usedBytes) of \(memory.availableBytes) bytes "
            + "(player \(memory.playerBytes), song \(memory.songDataBytes))")
    }
    for finding in report.findings {
        print("  \(finding.isError ? "error" : "note"): \(finding)")
    }
}

private func renderRealtimeStereo(
    song: PaulincheSong,
    sampleRate: Double,
    stereoSeparation: Double = 1,
    wavetableHeadroom: Double = WavetableInstrument.defaultOscillatorHeadroom,
    soloedChannels: Set<Int> = []
) -> (left: [Float], right: [Float]) {
    let renderer = RealtimeSongRenderer(
        song: song,
        sampleRate: sampleRate,
        stereoSeparation: stereoSeparation,
        wavetableHeadroom: wavetableHeadroom,
        soloedChannels: soloedChannels
    )
    let maximumFrames = Int(sampleRate * 180)
    var left: [Float] = []
    var right: [Float] = []
    left.reserveCapacity(min(maximumFrames, Int(sampleRate * 60)))
    right.reserveCapacity(min(maximumFrames, Int(sampleRate * 60)))
    while !renderer.isFinished, left.count < maximumFrames {
        let sample = renderer.renderStereoOne()
        left.append(sample.left)
        right.append(sample.right)
    }
    return (left, right)
}

struct TargetLabCLIOptions {
    var profile: TargetProfile = .amiga500OCSPAL1MB
    var outputsJSON = false
    var failsOnWarning = false
    var failsOnError = false
    var outputURL: URL?
    var runsEmulator = false
    var traceFileName: String?
    var displayMode: OCSDisplayMode = .debug

    func shouldFail(for status: TargetStatus) -> Bool {
        if failsOnWarning {
            return status >= .warning
        }
        if failsOnError {
            return status == .fail
        }
        return false
    }
}

func targetLabOptions(from arguments: [String]) throws -> TargetLabCLIOptions {
    var options = TargetLabCLIOptions()
    var index = 2
    while index < arguments.count {
        let argument = arguments[index]
        switch argument {
            case "--profile":
                let valueIndex = index + 1
                guard arguments.indices.contains(valueIndex) else {
                    throw CLIError.unknownProfile("")
                }
                let id = arguments[valueIndex]
                guard let profile = TargetProfile.standardProfiles.first(where: { $0.id == id }) else {
                    throw CLIError.unknownProfile(id)
                }
                options.profile = profile
                index += 2
            case "--json":
                options.outputsJSON = true
                index += 1
            case "--output":
                let valueIndex = index + 1
                guard arguments.indices.contains(valueIndex) else {
                    throw CLIError.missingPath
                }
                options.outputURL = URL(fileURLWithPath: arguments[valueIndex])
                index += 2
            case "--fail-on-warning":
                options.failsOnWarning = true
                index += 1
            case "--fail-on-error":
                options.failsOnError = true
                index += 1
            case "--run-emulator":
                options.runsEmulator = true
                index += 1
            case "--trace-name":
                let valueIndex = index + 1
                guard arguments.indices.contains(valueIndex) else {
                    throw CLIError.missingPath
                }
                options.traceFileName = arguments[valueIndex]
                index += 2
            case "--display":
                let valueIndex = index + 1
                guard arguments.indices.contains(valueIndex) else {
                    throw CLIError.unknownDisplayMode("")
                }
                let value = arguments[valueIndex]
                guard let displayMode = OCSDisplayMode(rawValue: value) else {
                    throw CLIError.unknownDisplayMode(value)
                }
                options.displayMode = displayMode
                index += 2
            default:
                throw CLIError.unknownCommand(argument)
        }
    }
    return options
}

struct TargetLabBatchEntry: Codable, Equatable {
    var path: String
    var title: String
    var status: TargetStatus
    var findingCount: Int
    var primaryFinding: String?
    var cpuRasterLines: Double
    var chipRAMBytes: Int
    var error: String?
}

func loadTargetLabSong(from url: URL) throws -> PaulincheSong {
    switch url.pathExtension.lowercased() {
        case "paulinche":
            return try ProjectStore.load(from: url)
        case "mod":
            return try MODImporter.importSong(from: url)
        case "xm":
            return try XMImporter.importSong(from: url)
        case "s3m", "it":
            return try LibXMPModuleImporter.importSong(from: url)
        default:
            // Amiga collections name modules by prefix: `hip.Title`, `mdat.Title`.
            if HippelImporter.hasHippelFileName(url) { return try HippelImporter.importSong(from: url) }
            if TFMXImporter.hasTFMXFileName(url) { return try TFMXImporter.importSong(from: url) }
            throw CLIError.unsupportedTargetLabFile(url.path)
    }
}

func targetLabBatchEntries(at url: URL, options: TargetLabCLIOptions) -> [TargetLabBatchEntry] {
    targetLabInputFiles(at: url).map { file in
        do {
            let song = try loadTargetLabSong(from: file)
            let report = TargetLabAnalyzer.analyze(song: song, profile: options.profile)
            let primaryFinding = report.findings.max { $0.severity < $1.severity }
            return TargetLabBatchEntry(
                path: file.path,
                title: song.title,
                status: report.status,
                findingCount: report.findings.count,
                primaryFinding: primaryFinding.map { "\($0.subject): \($0.message)" },
                cpuRasterLines: report.cpu.worstRasterLines,
                chipRAMBytes: report.memory.usedBytes,
                error: nil
            )
        } catch {
            return TargetLabBatchEntry(
                path: file.path,
                title: file.deletingPathExtension().lastPathComponent,
                status: .fail,
                findingCount: 1,
                primaryFinding: "Import: \(error)",
                cpuRasterLines: 0,
                chipRAMBytes: 0,
                error: String(describing: error)
            )
        }
    }
}

func targetLabInputFiles(at url: URL) -> [URL] {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return [url] }
    guard isDirectory.boolValue else { return [url] }
    let allowedExtensions: Set<String> = ["paulinche", "mod", "xm", "s3m", "it"]
    guard let enumerator = FileManager.default.enumerator(
        at: url,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
    ) else { return [] }
    return enumerator.compactMap { item -> URL? in
        guard let file = item as? URL else { return nil }
        guard allowedExtensions.contains(file.pathExtension.lowercased())
            || HippelImporter.hasHippelFileName(file)
            || TFMXImporter.hasTFMXFileName(file) else { return nil }
        let values = try? file.resourceValues(forKeys: [.isRegularFileKey])
        return values?.isRegularFile == true ? file : nil
    }
    .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
}

/// For projects whose emulator script expects the program to be built.
func runMake(target: String, at projectURL: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/make")
    process.arguments = [target]
    process.currentDirectoryURL = projectURL
    try process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        throw CLIError.emulatorLaunchFailed(process.terminationStatus)
    }
}

func runEmulatorScript(at projectURL: URL) throws {
    let process = Process()
    process.executableURL = projectURL.appendingPathComponent("run-emulator.sh")
    process.currentDirectoryURL = projectURL
    try process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        throw CLIError.emulatorLaunchFailed(process.terminationStatus)
    }
}

func runDemo() throws {
    var state = PaulincheAppState()
    PaulincheCommandExecutor.execute(.transportPlay, state: &state)

    let frame = ControlSurfaceProjector.frame(for: state)
    let encoded = try PaulincheProjectCodec.encode(state.song)
    let decoded = try PaulincheProjectCodec.decode(encoded)

    print("Paulinche basics")
    print("Song: \(decoded.title)")
    print("Transport: \(state.playback.isPlaying ? "playing" : "stopped")")
    print("Surface status: \(frame.status.top) / \(frame.status.bottom)")
}

/// Reads a Hippel module, honouring `--subsong N`.
func hippelConversion(path: String, options: [String]) throws -> HippelImporter.Conversion {
    let url = URL(fileURLWithPath: path)
    return try HippelImporter.convert(Data(contentsOf: url), fallbackTitle: HippelImporter.title(for: url),
                                      subSong: hippelSubSong(options))
}

/// The value after `flag` in `options`.
func optionValue(_ flag: String, in options: [String]) -> String? {
    guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1) else { return nil }
    return options[index + 1]
}

/// The sub-song index for `--subsong N`, which counts from 1.
func hippelSubSong(_ options: [String]) -> Int {
    guard let flag = options.firstIndex(of: "--subsong"), options.indices.contains(flag + 1),
          let number = Int(options[flag + 1])
    else { return 0 }
    return max(0, number - 1)
}

func printSummary(_ song: PaulincheSong) {
    print("Song: \(song.title)")
    print("Orders: \(song.orders.count)")
    print("Patterns: \(song.patterns.count)")
    print("Instruments: \(song.instruments.count)")
    print("Sample loops: \(sampleLoopCount(in: song))")
    print("Tempo/speed: \(song.tempo)/\(song.speed)")
}

func printTargetLabReport(_ report: TargetLabReport) {
    print("Target: \(report.profile.title)")
    print("Status: \(report.status.rawValue.uppercased())")
    print(String(format: "CPU: %.1f / %.1f raster lines (%@)", report.cpu.worstRasterLines, report.cpu.budgetRasterLines, report.cpu.confidence))
    print("Chip RAM: \(formatBytes(report.memory.usedBytes)) / \(formatBytes(report.memory.availableBytes))")
    print("Samples: \(formatBytes(report.memory.sampleBytes))")
    print("Song data: \(formatBytes(report.memory.songDataBytes))")
    print("Player reserve: \(formatBytes(report.memory.playerReservedBytes))")
    print("Instruments:")
    if report.instruments.isEmpty {
        print("  - none")
    } else {
        for instrument in report.instruments {
            let rate = instrument.maxEffectiveSampleRate.map { " max=\(formatHertz($0))" } ?? ""
            print("  - \(String(format: "%02d", instrument.index + 1)) \(instrument.name): \(instrument.mode.title), notes=\(instrument.usedNoteCount), ram=\(formatBytes(instrument.chipRAMBytes))\(rate)")
        }
    }
    print("Findings:")
    if report.findings.isEmpty {
        print("  - none")
    } else {
        for finding in report.findings {
            print("  - [\(finding.severity.rawValue.uppercased())] \(finding.subject): \(finding.message)")
            if let suggestion = finding.suggestion {
                print("    Suggestion: \(suggestion)")
            }
        }
    }
}

func printTargetLabJSON(_ report: TargetLabReport) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(report)
    print(String(decoding: data, as: UTF8.self))
}

func printOCSPackage(_ package: CompiledOCSPackage) {
    print("Compiled OCS package: \(package.songTitle)")
    print("Target: \(package.profile.title)")
    print("Channels: \(package.channelCount)")
    print("Chip RAM: \(formatBytes(package.memory.usedBytes)) / \(formatBytes(package.memory.availableBytes))")
    print("Events:")
    print("  Rows: \(package.eventStats.rowCount)")
    print("  Note triggers: \(package.eventStats.noteTriggerCount)")
    print("  Effects: \(package.eventStats.effectCommandCount)")
    print("  Max row events: \(package.eventStats.maxEventsInRow)")
    print("  Live macros: \(package.eventStats.liveMacroInstrumentCount)")
    print("  Quantized live macros: \(package.eventStats.quantizedLiveMacroInstrumentCount)")
    print("  Bake required: \(package.eventStats.bakeRequiredInstrumentCount)")
    print("  Host-baked only: \(package.eventStats.hostBakedOnlyInstrumentCount)")
    print("Auto-fixes:")
    if package.autoFixes.isEmpty {
        print("  - none")
    } else {
        for fix in package.autoFixes {
            switch fix.kind {
                case .resampledSample:
                    print("  - \(String(format: "%02d", fix.sourceInstrumentIndex + 1)) \(fix.name): \(formatHertz(fix.sourceSampleRate)) -> \(formatHertz(fix.targetSampleRate)), \(fix.sourceFrameCount) -> \(fix.targetFrameCount) frames")
                case .reducedWavetableFrameSize:
                    print("  - \(String(format: "%02d", fix.sourceInstrumentIndex + 1)) \(fix.name): wavetable \(fix.sourceFrameCount) -> \(fix.targetFrameCount) samples/cycle, peak \(formatHertz(fix.sourceSampleRate)) -> \(formatHertz(fix.targetSampleRate))")
            }
        }
    }
    print("Sample assets:")
    if package.sampleAssets.isEmpty {
        print("  - none")
    } else {
        for asset in package.sampleAssets {
            let rate = asset.sourceSampleRate.map { " source=\(formatHertz($0))" } ?? ""
            print("  - \(String(format: "%02d", asset.sourceInstrumentIndex + 1)) \(asset.name): \(asset.role.rawValue), \(formatBytes(asset.byteCount))\(rate)")
        }
    }
    print("Instrument slots:")
    if package.instruments.isEmpty {
        print("  - none")
    } else {
        for slot in package.instruments {
            let asset = slot.sampleAssetID == nil ? "" : " asset"
            print("  - \(String(format: "%02d", slot.sourceIndex + 1)) \(slot.name): \(slot.mode.title), notes=\(slot.usedNoteCount)\(asset)")
        }
    }
}

func printOCSPackageJSON(_ package: CompiledOCSPackage) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(package)
    print(String(decoding: data, as: UTF8.self))
}

func printTargetLabBatch(_ entries: [TargetLabBatchEntry], profile: TargetProfile) {
    print("Target Lab batch: \(profile.title)")
    print("Files: \(entries.count)")
    print("OK: \(entries.filter { $0.status == .ok }.count)")
    print("Warnings: \(entries.filter { $0.status == .warning }.count)")
    print("Errors: \(entries.filter { $0.status == .fail }.count)")
    for entry in entries {
        let name = URL(fileURLWithPath: entry.path).lastPathComponent
        let metric = entry.error.map { " error=\($0)" } ?? String(format: " cpu=%.1f ram=%@", entry.cpuRasterLines, formatBytes(entry.chipRAMBytes))
        let finding = entry.primaryFinding.map { " | \($0)" } ?? ""
        print("- \(entry.status.rawValue.uppercased()) \(name): findings=\(entry.findingCount)\(metric)\(finding)")
    }
}

func printTargetLabBatchJSON(_ entries: [TargetLabBatchEntry]) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(entries)
    print(String(decoding: data, as: UTF8.self))
}

func formatBytes(_ bytes: Int) -> String {
    if bytes >= 1_024 * 1_024 {
        return String(format: "%.1f MB", Double(bytes) / Double(1_024 * 1_024))
    }
    return String(format: "%.0f KB", Double(bytes) / 1_024.0)
}

func formatHertz(_ hertz: Double) -> String {
    String(format: "%.1f kHz", hertz / 1_000.0)
}

func sampleLoopCount(in song: PaulincheSong) -> Int {
    song.instruments.filter { instrument in
        guard case let .sample(sample) = instrument else { return false }
        return sample.loop != nil
    }.count
}

func makeStressSong(channelCount: Int, rowCount: Int) -> PaulincheSong {
    let channels = max(1, channelCount)
    let rows = max(1, rowCount)
    let instrument = Instrument.wavetable(WavetableInstrument(name: "Stress Pulse", outputLevel: 0.2))
    let patternRows = (0..<rows).map { rowIndex in
        PatternRow(cells: (0..<channels).map { channel in
            let pitch = PitchClass(rawValue: (rowIndex + channel) % PitchClass.allCases.count) ?? .c
            let octave = 3 + ((rowIndex / 8 + channel) % 3)
            let hasNote = (rowIndex + channel) % 4 == 0
            return PatternCell(
                note: hasNote ? Note(pitch, octave: octave) : nil,
                instrument: hasNote ? 0 : nil,
                volume: UInt8(24 + ((rowIndex + channel) % 32)),
                effect: (rowIndex + channel) % 9 == 0 ? EffectCommand(code: "C", argument: UInt8(16 + channel % 48)) : nil
            )
        })
    }
    let pattern = Pattern(id: 0, name: "30 Channel Stress", rowCount: rows, channelCount: channels)
    var filledPattern = pattern
    filledPattern.rows = patternRows
    return PaulincheSong(
        title: "30 Channel Stress",
        channelCount: channels,
        tempo: 125,
        speed: 6,
        orders: [OrderEntry(patternID: filledPattern.id)],
        patterns: [filledPattern],
        instruments: [instrument]
    )
}
