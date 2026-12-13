import Foundation
import CryptoKit
import PaulincheCore
import PaulincheEngine
import PaulincheIO

/// `import-sid-sounds <file.sid> [--song N] [--seconds S] [--output song.paulinche] [--render folder] [--report folder] [--json]`
///
/// Records the tune in `vsid`, fits instruments to its sounds and reports
/// how well each repeats what the tune wrote.
func importSIDSounds(arguments: [String]) throws {
    if arguments.contains("--help") || arguments.contains("-h") {
        print("""
        Record a SID tune and fit its sounds without running the app.

        paulinche import-sid-sounds /path/tune.sid --seconds 180 --report /tmp/listening
        paulinche import-sid-sounds /path/tune.sid --json

        --song N          Subtune (default: file's starting subtune)
        --seconds S       Recording length (default: 90 seconds)
        --output FILE     Save fitted instruments as a project
        --arrangement FILE Save the recorded interval as an experimental editable song
        --render DIR      Render whole recording and re-performance to WAV
        --report DIR      Write standalone index.html, per-sound WAVs and manifest.json
        --literal-pitch   Keep all pitch movement in instruments (baseline comparison)
        --pitch-prototype Add experimental compact pitch curves to --report (no export)
        --inspect N       Print sound N call by call (1-based)
        --json            Print machine-readable results; progress goes to stderr
        -h, --help        Show help

        Requires vsid (Homebrew vice). Report output files are replaced in DIR;
        use a new directory for each revision to retain before/after baselines.
        Exit status: 0 success, 1 failure.
        """)
        return
    }
    let fileURL = URL(fileURLWithPath: arguments[0])
    var song: Int?
    var seconds = 90.0
    var outputURL: URL?
    var arrangementURL: URL?
    var renderURL: URL?
    var reportURL: URL?
    var outputsJSON = false
    var inspected: Int?
    var recognizesPerformanceSlides = true
    var studiesPitchCurves = false
    var index = 1
    func value() throws -> String {
        guard index + 1 < arguments.count else { throw CLIError.missingPath }
        index += 1
        return arguments[index]
    }
    while index < arguments.count {
        switch arguments[index] {
            case "--song": song = Int(try value())
            case "--seconds": seconds = Double(try value()) ?? seconds
            case "--arrangement": arrangementURL = URL(fileURLWithPath: try value())
            case "--output": outputURL = URL(fileURLWithPath: try value())
            case "--render": renderURL = URL(fileURLWithPath: try value(), isDirectory: true)
            case "--report": reportURL = URL(fileURLWithPath: try value(), isDirectory: true)
            case "--literal-pitch": recognizesPerformanceSlides = false
            case "--pitch-prototype": studiesPitchCurves = true
            case "--json": outputsJSON = true
            case "--inspect": inspected = Int(try value())
            default: throw CLIError.unknownCommand(arguments[index])
        }
        index += 1
    }

    if let arrangementURL, arrangementURL.standardizedFileURL == outputURL?.standardizedFileURL {
        throw CLIError.invalidArguments("Use separate paths for --arrangement and --output")
    }
    if studiesPitchCurves && reportURL == nil {
        throw CLIError.invalidArguments("--pitch-prototype requires --report DIR; prototypes cannot be saved or exported")
    }
    if reportURL != nil { fputs("Recording SID tune and fitting instruments...\n", stderr) }
    let imported = try SIDTuneSoundImport(fileURL: fileURL, song: song, seconds: seconds, recognizesPerformanceSlides: recognizesPerformanceSlides)
    let recording = imported.recording
    let result = imported.result
    let title = imported.title

    if let arrangementURL {
        let sketch = try SIDSongSketch(imported: result, title: title)
        try ProjectStore.save(sketch.song, to: arrangementURL)
        let report = SIDTargetAnalyzer.analyze(song: sketch.song)
        let summary = [
            "Experimental arrangement: \(sketch.song.patterns.count) patterns",
            "\(sketch.song.orders.count) orders", "speed \(sketch.song.speed)", "start frame \(sketch.firstFrame)",
            "approximated slide rows \(sketch.approximatedSlides)", "omitted legatos \(sketch.omittedLegatos)",
            "omitted digi triggers \(sketch.omittedDigiTriggers)", "C64 target: \(report.status)"
        ]
        fputs(summary.joined(separator: ", ") + "\n", stderr)
    }
    if outputsJSON {
        try printSIDSoundImportJSON(result, recording: recording)
    } else {
        printSIDSoundImport(result, recording: recording, title: title)
    }
    if let inspected, result.sounds.indices.contains(inspected - 1) {
        printSIDSound(result.sounds[inspected - 1], in: result, capture: recording.capture)
    }
    if let outputURL {
        try ProjectStore.save(imported.song, to: outputURL)
        if !outputsJSON { print("Saved \(outputURL.path)") }
    }
    if let reportURL {
        let sourceHash = SHA256.hash(data: try Data(contentsOf: fileURL)).map { String(format: "%02x", $0) }.joined()
        try SIDSoundListeningReport.write(imported: imported, sourceSHA256: sourceHash, to: reportURL, studiesPitchCurves: studiesPitchCurves)
        if !outputsJSON { print("Listening report: \(reportURL.appendingPathComponent("index.html").path)") }
    }
    if let renderURL {
        let sampleRate = 44_100.0
        try FileManager.default.createDirectory(at: renderURL, withIntermediateDirectories: true)
        let recorded = try SIDCaptureRenderer.render(
            (recording.originalCapture ?? recording.capture), chipModel: result.settings.chipModel, profile: recording.originalProfile, sampleRate: sampleRate
        )
        try WAVExporter.writeMonoFloatWAV(
            samples: recorded, sampleRate: sampleRate, to: renderURL.appendingPathComponent("recorded.wav")
        )
        if let playback = result.playback(hardRestart: result.settings.hardRestart) {
            let played = try SIDCaptureRenderer.render(
                playback, chipModel: result.settings.chipModel, sampleRate: sampleRate
            )
            try WAVExporter.writeMonoFloatWAV(
                samples: played, sampleRate: sampleRate, to: renderURL.appendingPathComponent("imported.wav")
            )
        }
        if !outputsJSON { print("Rendered recorded.wav and imported.wav to \(renderURL.path)") }
    }
}

private func percent(_ part: SIDFitScore.Part) -> String {
    part.compared == 0 ? "   -" : String(format: "%3.0f%%", (part.share * 100).rounded(.down))
}

private func printSIDSoundImport(_ result: SIDSoundImport, recording: SIDTuneRecorder.Recording, title: String) {
    let header = recording.header
    print("\(title) by \(header.info.author), \(header.info.released)")
    print(
        "Tune \(recording.song) of \(header.songCount), \(result.frameCount) calls, "
            + "\(result.notes.count) notes, \(result.sounds.count) sounds"
    )
    print(
        "Calls the imported instruments repeat: \(percent(result.score.whole)) of \(result.score.whole.compared), "
            + "\(percent(result.score.voice)) leaving the filter aside"
    )
    print(
        "  control \(percent(result.score.control))  envelope \(percent(result.score.envelope))  "
            + "pitch \(percent(result.score.pitch))  pulse \(percent(result.score.pulseWidth))  "
            + "filter \(percent(result.score.filter))"
    )
    if let digi = result.digi {
        print("  Digi: \(digi.sounds.count) samples, \(digi.triggers.count) triggers on channel 4 (resampled, not bit-exact)")
    }
    for remark in result.remarks {
        switch remark {
            case let .tuning(cents):
                print("Note: the tune lies \(cents) cents off 440 Hz; the instruments are tuned to 440 Hz")
            case let .tablesDropped(sounds):
                print("Note: \(sounds) sounds lost a table, a song holds no more rows")
            case .volumeMoves:
                print("Note: the tune moves the master volume, which no instrument does")
            case let .sequencesTruncated(sounds):
                print("Note: \(sounds) sounds have truncated step sequences")
            case let .instrumentsDropped(sounds):
                print("Note: \(sounds) sounds were left out, a song holds no more instruments")
        }
    }
    print("")
    print("  #  uses note held  all voice ctrl  env pitch pulse filt  steps      tables")
    for (index, sound) in result.sounds.enumerated() {
        let instrument = sound.instrument
        var tables: [String] = []
        if let table = instrument.pulseTable {
            tables.append("pulse \(table.segments.count)\(table.continuesAcrossNotes ? " carry" : "")")
        }
        if let program = instrument.filterProgram {
            let carry = program.table?.continuesAcrossNotes == true ? " carry" : ""
            tables.append("filter \(program.table?.segments.count ?? 0)\(carry)")
        }
        if sound.hasFreeFilter { tables.append("filter free") }
        if instrument.vibrato != nil { tables.append("vibrato") }
        let held = sound.heldCalls.map { String(format: "%4d", $0) } ?? "gate"
        let steps = "\(instrument.sequence.steps.count)x\(instrument.sequence.callsPerStep)"
            + (instrument.sequence.loopStart == nil ? "" : " loop")
        print(String(
            format: "%3d %5d %4d %@ %@  %@ %@ %@  %@  %@ %@  %@ %@",
            index + 1, sound.occurrences, sound.note, held,
            percent(sound.score.whole), percent(sound.score.voice), percent(sound.score.control),
            percent(sound.score.envelope),
            percent(sound.score.pitch), percent(sound.score.pulseWidth), percent(sound.score.filter),
            steps.padding(toLength: 10, withPad: " ", startingAt: 0), tables.joined(separator: ", ")
        ))
    }
}

/// One sound call by call: what the tune wrote and what the instrument
/// played in the same place.
private func printSIDSound(_ sound: SIDSoundImport.Sound, in result: SIDSoundImport, capture: SIDRegisterCapture) {
    let example = sound.example
    let instrument = sound.instrument
    print("")
    print("\(instrument.name): voice \(example.voice + 1), call \(example.startFrame), held \(example.heldFrames) calls")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    if let data = try? encoder.encode(instrument) { print(String(decoding: data, as: UTF8.self)) }
    let played = result.playback()
    print("call  recorded: freq pulse ctrl ad sr cutoff     played: freq pulse ctrl ad sr cutoff")
    for (call, frame) in example.frames.enumerated() {
        let voice = frame.voice
        var line = String(
            format: "%4d            %04x  %03x   %02x %02x %02x  %4d%@",
            call, voice.frequency, voice.pulseWidth, voice.control, voice.attackDecay, voice.sustainRelease,
            frame.filter.cutoff, frame.isRouted ? "*" : " "
        )
        if let played, played.frames.indices.contains(example.startFrame + call) {
            let other = played.frames[example.startFrame + call]
            let voice = other.voice(example.voice)
            line += String(
                format: "           %04x  %03x   %02x %02x %02x  %4d%@",
                voice.frequency, voice.pulseWidth, voice.control, voice.attackDecay, voice.sustainRelease,
                other.filter.cutoff, other.isRouted(voice: example.voice) ? "*" : " "
            )
        }
        print(line)
    }
}

private struct SIDSoundImportSummary: Encodable {
    struct Sound: Encodable {
        var name: String
        var occurrences: Int
        var note: Int
        var score: SIDFitScore
        var performanceScore: SIDFitScore
        var hasFreeFilter: Bool
    }

    var title: String
    var author: String
    var released: String
    var song: Int
    var calls: Int
    var notes: Int
    var tuningCents: Int
    var score: SIDFitScore
    var performanceScore: SIDFitScore
    var pitchStudy: SIDPitchStudy
    var literalPitchScore: SIDFitScore
    var literalPitchSounds: Int
    var performanceSlideNotes: Int
    var masterVolume: Int
    var digiSounds: Int
    var digiTriggers: Int
    var performanceLegatoEvents: Int
    var truncatedSequences: Int
    var pitchGestures: SIDPitchGestureStudy
    var sounds: [Sound]
}

private func printSIDSoundImportJSON(_ result: SIDSoundImport, recording: SIDTuneRecorder.Recording) throws {
    let literal = SIDSoundImport(
        capture: recording.capture, chipModel: result.settings.chipModel, recognizesPerformanceSlides: false
    )
    let summary = SIDSoundImportSummary(
        title: recording.header.info.title,
        author: recording.header.info.author,
        released: recording.header.info.released,
        song: recording.song,
        calls: result.frameCount,
        notes: result.notes.count,
        tuningCents: result.tuningOffset * 100 / SIDFrequencyTable.unitsPerSemitone,
        score: result.score,
        performanceScore: result.performanceScore,
        pitchStudy: SIDPitchStudy(result: result, capture: recording.capture),
        literalPitchScore: literal.score,
        literalPitchSounds: literal.sounds.count,
        performanceSlideNotes: result.notes.filter { $0.pitchSlides != nil }.count,
        masterVolume: result.settings.masterVolume,
        digiSounds: result.digi?.sounds.count ?? 0,
        digiTriggers: result.digi?.triggers.count ?? 0,
        performanceLegatoEvents: result.notes.reduce(0) { $0 + ($1.legatoNotes?.count ?? 0) },
        truncatedSequences: result.sounds.filter(\.hasTruncatedSequence).count,
        pitchGestures: SIDPitchGestureStudy(capture: recording.capture),
        sounds: result.sounds.map {
            SIDSoundImportSummary.Sound(
                name: $0.instrument.name, occurrences: $0.occurrences, note: $0.note, score: $0.score,
                performanceScore: $0.performanceScore,
                hasFreeFilter: $0.hasFreeFilter
            )
        }
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    print(String(decoding: try encoder.encode(summary), as: UTF8.self))
}
