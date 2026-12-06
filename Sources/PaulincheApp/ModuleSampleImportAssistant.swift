import AppKit
import AVFoundation
import Observation
import PaulincheCore
import PaulincheEngine
import PaulincheIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class ModuleSampleImportAssistantModel {
    enum Step: Int, CaseIterable {
        case chooseFile
        case reviewSamples
        case importSamples

        var title: String {
            switch self {
                case .chooseFile: "Choose Module"
                case .reviewSamples: "Review Samples"
                case .importSamples: "Import"
            }
        }
    }

    var step: Step = .chooseFile
    var sourceURL: URL?
    var candidates: [ModuleSampleCandidate] = []
    var selectedSampleIDs: Set<UUID> = []
    var statusMessage = "Choose a MOD or XM file to analyze its samples."
    var isAnalyzing = false
    var playingSampleID: UUID?
    var isPlayingLoopedPreview = false
    var previewPlayheadProgress: Double?
    var previewNoteText: String?

    @ObservationIgnored private let previewPlayer = ModuleSamplePreviewPlayer()
    @ObservationIgnored private var playheadTask: Task<Void, Never>?

    var selectedCandidates: [ModuleSampleCandidate] {
        candidates.filter { selectedSampleIDs.contains($0.id) }
    }

    var selectedInstruments: [Instrument] {
        selectedCandidates.map { .sample($0.sample) }
    }

    var canContinueToImport: Bool {
        !selectedSampleIDs.isEmpty
    }

    func setMasterGain(_ value: Double) {
        previewPlayer.setMasterGain(value)
    }

    var hasAnalyzedSource: Bool {
        sourceURL != nil && !candidates.isEmpty
    }

    func reset() {
        stopPreview()
        step = .chooseFile
        sourceURL = nil
        candidates = []
        selectedSampleIDs = []
        statusMessage = "Choose a MOD or XM file to analyze its samples."
        isAnalyzing = false
    }

    func chooseSourceWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Choose Module for Sample Import"
        panel.allowedContentTypes = [.amigaMOD, .fastTrackerXM, .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        analyze(url: url)
    }

    func analyze(url: URL) {
        stopPreview()
        sourceURL = url
        candidates = []
        selectedSampleIDs = []
        isAnalyzing = true
        statusMessage = "Analyzing \(url.lastPathComponent)..."

        do {
            guard let kind = SupportedSongFile.kind(for: url), case let .module(format) = kind else {
                throw ModuleSampleImportError.unsupportedFile
            }

            let song: PaulincheSong
            switch format {
                case .mod:
                    song = try MODImporter.importSong(from: url)
                case .xm:
                    song = try XMImporter.importSong(from: url)
                case .s3m:
                    song = try LibXMPModuleImporter.importSong(from: url)
                case .hippel:
                    song = try HippelImporter.importSong(from: url)
                case .tfmx:
                    song = try TFMXImporter.importSong(from: url)
            }

            let medianNotes = Self.medianPreviewNotesByInstrument(in: song)
            let importedCandidates = song.instruments.enumerated().compactMap { index, instrument -> ModuleSampleCandidate? in
                guard case let .sample(sample) = instrument else { return nil }
                return ModuleSampleCandidate(
                    displayIndex: index + 1,
                    format: format.rawValue.uppercased(),
                    songTitle: song.title,
                    previewNote: medianNotes[index] ?? Note(.c, octave: 4),
                    sample: sample
                )
            }

            candidates = importedCandidates
            selectedSampleIDs = Set(importedCandidates.map(\.id))
            step = .reviewSamples
            statusMessage = importedCandidates.isEmpty
                ? "No reusable samples were found in \(url.lastPathComponent)."
                : "Found \(AppUnitFormatter.integer(importedCandidates.count, unit: "samples")) in \(url.lastPathComponent)."
        } catch {
            step = .chooseFile
            statusMessage = "Sample analysis failed: \(error)"
        }

        isAnalyzing = false
    }

    func toggleSelection(for candidate: ModuleSampleCandidate) {
        if selectedSampleIDs.contains(candidate.id) {
            selectedSampleIDs.remove(candidate.id)
        } else {
            selectedSampleIDs.insert(candidate.id)
        }
    }

    func selectAll() {
        selectedSampleIDs = Set(candidates.map(\.id))
    }

    func deselectAll() {
        selectedSampleIDs = []
    }

    func togglePreview(for candidate: ModuleSampleCandidate, looped: Bool = false) {
        if playingSampleID == candidate.id, isPlayingLoopedPreview == looped {
            stopPreview()
            return
        }

        do {
            stopPreview()
            playingSampleID = candidate.id
            isPlayingLoopedPreview = looped
            previewPlayheadProgress = 0
            previewNoteText = candidate.previewNote.trackerName
            let timing = try previewPlayer.play(candidate.sample, note: candidate.previewNote, looped: looped) { [weak self] in
                guard self?.playingSampleID == candidate.id else { return }
                self?.stopPreview()
            }
            startPlayhead(for: candidate.id, timing: timing)
        } catch {
            stopPreview()
            statusMessage = "Preview failed: \(error)"
        }
    }

    func stopPreview() {
        playheadTask?.cancel()
        playheadTask = nil
        previewPlayer.stop()
        playingSampleID = nil
        isPlayingLoopedPreview = false
        previewPlayheadProgress = nil
        previewNoteText = nil
    }

    private func startPlayhead(for sampleID: UUID, timing: ModuleSamplePreviewTiming) {
        playheadTask?.cancel()
        let start = ContinuousClock.now
        playheadTask = WaveformPlayheadDriver.start(
            progress: {
                timing.playheadProgress(at: WaveformPlayheadDriver.elapsedSeconds(since: start))
            },
            publish: { [weak self] progress in
                guard self?.playingSampleID == sampleID else { return false }
                self?.previewPlayheadProgress = progress
                return timing.isLooped || progress < 1
            }
        )
    }

    private static func medianPreviewNotesByInstrument(in song: PaulincheSong) -> [Int: Note] {
        var notesByInstrument: [Int: [Int]] = [:]
        var currentInstrumentByChannel = Array<Int?>(repeating: nil, count: song.channelCount)

        for order in song.orders {
            guard let pattern = song.patterns.first(where: { $0.id == order.patternID }) else { continue }
            for row in pattern.rows {
                for channel in 0..<min(row.cells.count, currentInstrumentByChannel.count) {
                    let cell = row.cells[channel]
                    if let instrument = normalizedInstrumentIndex(cell.instrument, in: song) {
                        currentInstrumentByChannel[channel] = instrument
                    }
                    guard let note = cell.note,
                          let instrument = normalizedInstrumentIndex(cell.instrument, in: song) ?? currentInstrumentByChannel[channel]
                    else { continue }
                    notesByInstrument[instrument, default: []].append(note.midiNote)
                }
            }
        }

        return notesByInstrument.compactMapValues { midiNotes in
            guard !midiNotes.isEmpty else { return nil }
            let sorted = midiNotes.sorted()
            let median = sorted[sorted.count / 2]
            return Note(midiNote: median)
        }
    }

    private static func normalizedInstrumentIndex(_ reference: Int?, in song: PaulincheSong) -> Int? {
        guard let reference else { return nil }
        if song.instruments.indices.contains(reference) {
            return reference
        }
        let oneBased = reference - 1
        if song.instruments.indices.contains(oneBased) {
            return oneBased
        }
        return nil
    }
}

struct ModuleSampleCandidate: Identifiable, Equatable {
    var id: UUID { sample.id }
    var displayIndex: Int
    var format: String
    var songTitle: String
    var previewNote: Note
    var sample: SampleInstrument

    var name: String {
        sample.name
    }

    var duration: TimeInterval {
        guard sample.metadata.sampleRate > 0 else { return 0 }
        return Double(sample.metadata.frameCount) / sample.metadata.sampleRate
    }

    var frameCountText: String {
        NumberFormatter.localizedString(from: NSNumber(value: sample.metadata.frameCount), number: .decimal)
    }

    var detailText: String {
        let durationText = AppUnitFormatter.decimal(duration, fractionDigits: 2, unit: "s")
        let loopText = sample.loop == nil ? "no loop" : "loop"
        return "\(format) #\(displayIndex) · \(AppUnitFormatter.measured(frameCountText, unit: "frames")) · \(durationText) · preview \(previewNote.trackerName) · vol \(sample.defaultVolume) · \(loopText)"
    }
}

private enum ModuleSampleImportError: LocalizedError {
    case unsupportedFile

    var errorDescription: String? {
        switch self {
            case .unsupportedFile:
                "Unsupported module file. Choose a MOD or XM file."
        }
    }
}

@MainActor
private final class ModuleSamplePreviewPlayer {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let varispeed = AVAudioUnitVarispeed()
    private let masterGainNode = PreviewMasterGainNode()
    private var connectedSampleRate: Double?
    private var isPrepared = false
    private var scheduledBuffers: [AVAudioPCMBuffer] = []

    func setMasterGain(_ value: Double) {
        masterGainNode.setMasterGain(value)
    }

    func play(_ sample: SampleInstrument, note: Note, looped: Bool, onCompletion: @escaping @MainActor () -> Void) throws -> ModuleSamplePreviewTiming {
        stop()
        guard !sample.frames.isEmpty else { return ModuleSamplePreviewTiming.empty }

        let sampleRate = max(1, sample.metadata.sampleRate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return ModuleSamplePreviewTiming.empty
        }

        try prepareIfNeeded(format: format)
        let pitchRatio = Self.pitchRatio(for: sample, note: note)
        varispeed.rate = Float(min(4.0, max(0.25, pitchRatio)))
        let sourceFramesPerSecond = sampleRate * pitchRatio

        if looped, let loop = Self.normalizedLoop(sample.loop, frameCount: sample.frames.count) {
            if loop.startFrame > 0, let preLoopBuffer = Self.buffer(from: sample.frames, range: 0..<loop.startFrame, format: format) {
                scheduledBuffers.append(preLoopBuffer)
                player.scheduleBuffer(preLoopBuffer, at: nil, options: [])
            }
            if let loopBuffer = Self.buffer(from: sample.frames, range: loop.startFrame..<loop.endFrame, format: format) {
                scheduledBuffers.append(loopBuffer)
                player.scheduleBuffer(loopBuffer, at: nil, options: .loops)
            }
            player.play()
            return ModuleSamplePreviewTiming(
                frameCount: sample.frames.count,
                sourceFramesPerSecond: sourceFramesPerSecond,
                loop: loop,
                isLooped: true
            )
        }

        guard let buffer = Self.buffer(from: sample.frames, range: 0..<sample.frames.count, format: format) else {
            return ModuleSamplePreviewTiming.empty
        }
        scheduledBuffers.append(buffer)
        player.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { _ in
            Task { @MainActor in
                onCompletion()
            }
        }
        player.play()
        return ModuleSamplePreviewTiming(
            frameCount: sample.frames.count,
            sourceFramesPerSecond: sourceFramesPerSecond,
            loop: nil,
            isLooped: false
        )
    }

    func stop() {
        player.stop()
        scheduledBuffers = []
    }

    private func prepareIfNeeded(format: AVAudioFormat) throws {
        if !isPrepared {
            AudioOutputSelection.shared.register(engine, owner: self)
            engine.attach(player)
            engine.attach(varispeed)
            engine.attach(masterGainNode.audioNode)
        } else if connectedSampleRate == format.sampleRate {
            return
        } else {
            engine.disconnectNodeOutput(player)
            engine.disconnectNodeOutput(varispeed)
            engine.disconnectNodeOutput(masterGainNode.audioNode)
        }

        engine.connect(player, to: varispeed, format: format)
        engine.connect(varispeed, to: masterGainNode.audioNode, format: format)
        engine.connect(masterGainNode.audioNode, to: engine.mainMixerNode, format: format)
        if !engine.isRunning {
            try engine.start()
        }
        connectedSampleRate = format.sampleRate
        isPrepared = true
    }

    private static func pitchRatio(for sample: SampleInstrument, note: Note) -> Double {
        let tunedSemitones = Double(note.midiNote - sample.rootNote.midiNote)
            + (Double(sample.finetune) / 128.0)
            + (Double(sample.fineTuneCents) / 100.0)
        return pow(2.0, tunedSemitones / 12.0)
    }

    private static func buffer(from frames: [Float], range: Range<Int>, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let lowerBound = max(0, min(frames.count, range.lowerBound))
        let upperBound = max(lowerBound, min(frames.count, range.upperBound))
        let frameCount = upperBound - lowerBound
        guard frameCount > 0 else { return nil }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        let channel = buffer.floatChannelData?[0]
        frames[lowerBound..<upperBound].withUnsafeBufferPointer { source in
            if let baseAddress = source.baseAddress {
                channel?.update(from: baseAddress, count: source.count)
            }
        }
        return buffer
    }

    private static func normalizedLoop(_ loop: SampleLoop?, frameCount: Int) -> SampleLoop? {
        guard let loop, frameCount > 1 else { return nil }
        let start = min(max(0, loop.startFrame), frameCount - 1)
        let end = min(max(start + 1, loop.endFrame), frameCount)
        guard end > start + 1 else { return nil }
        return SampleLoop(startFrame: start, endFrame: end)
    }
}

private struct ModuleSamplePreviewTiming: Sendable {
    static let empty = ModuleSamplePreviewTiming(frameCount: 0, sourceFramesPerSecond: 1, loop: nil, isLooped: false)

    var frameCount: Int
    var sourceFramesPerSecond: Double
    var loop: SampleLoop?
    var isLooped: Bool

    func playheadProgress(at elapsedSeconds: TimeInterval) -> Double {
        guard frameCount > 1 else { return 0 }
        let playbackFrame = max(0, elapsedSeconds * max(1, sourceFramesPerSecond))
        let displayFrame: Double

        if isLooped, let loop {
            let start = Double(min(max(0, loop.startFrame), frameCount - 1))
            let end = Double(min(max(loop.endFrame, loop.startFrame + 1), frameCount))
            let length = max(1, end - start)
            if playbackFrame < start {
                displayFrame = playbackFrame
            } else {
                displayFrame = start + (playbackFrame - start).truncatingRemainder(dividingBy: length)
            }
        } else {
            displayFrame = min(Double(frameCount - 1), playbackFrame)
        }

        return min(1, max(0, displayFrame / Double(frameCount - 1)))
    }
}

struct ModuleSampleImportAssistantView: View {
    @Bindable var model: PaulincheAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var assistant = ModuleSampleImportAssistantModel()

    var body: some View {
        VStack(spacing: 0) {
            ModuleSampleImportHeader(step: assistant.step)

            Divider()

            Group {
                switch assistant.step {
                    case .chooseFile:
                        ModuleSampleChooseFileStep(assistant: assistant)
                    case .reviewSamples:
                        ModuleSampleReviewStep(assistant: assistant)
                    case .importSamples:
                        ModuleSampleCommitStep(assistant: assistant)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            ModuleSampleImportFooter(
                assistant: assistant,
                cancel: {
                    assistant.stopPreview()
                    dismiss()
                },
                back: moveBack,
                next: moveNext,
                commit: importSelectedSamples
            )
        }
        .frame(minWidth: 760, idealWidth: 860, minHeight: 560, idealHeight: 640)
        .onDisappear {
            assistant.stopPreview()
        }
        .onAppear {
            assistant.setMasterGain(model.masterGain)
        }
        .onChange(of: model.masterGain) { _, newValue in
            assistant.setMasterGain(newValue)
        }
    }

    private func moveBack() {
        switch assistant.step {
            case .chooseFile:
                break
            case .reviewSamples:
                assistant.step = .chooseFile
            case .importSamples:
                assistant.step = .reviewSamples
        }
    }

    private func moveNext() {
        switch assistant.step {
            case .chooseFile:
                if assistant.hasAnalyzedSource {
                    assistant.step = .reviewSamples
                } else {
                    assistant.chooseSourceWithPanel()
                }
            case .reviewSamples:
                guard assistant.canContinueToImport else { return }
                assistant.step = .importSamples
            case .importSamples:
                importSelectedSamples()
        }
    }

    private func importSelectedSamples() {
        let instruments = assistant.selectedInstruments
        guard !instruments.isEmpty else { return }
        model.importSampleInstruments(instruments)
        assistant.stopPreview()
        dismiss()
    }
}

private struct ModuleSampleImportHeader: View {
    var step: ModuleSampleImportAssistantModel.Step

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.md) {
            Text("Sample Import Assistant")
                .font(.title2.weight(.semibold))
            HStack(spacing: Design.Spacing.sm) {
                ForEach(ModuleSampleImportAssistantModel.Step.allCases, id: \.self) { item in
                    ModuleSampleStepPill(title: item.title, index: item.rawValue + 1, isActive: item == step, isComplete: item.rawValue < step.rawValue)
                }
            }
        }
        .padding(Design.Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ModuleSampleStepPill: View {
    var title: String
    var index: Int
    var isActive: Bool
    var isComplete: Bool

    var body: some View {
        HStack(spacing: Design.Spacing.sm) {
            Image(systemName: isComplete ? "checkmark.circle.fill" : "\(index).circle.fill")
                .foregroundStyle(isActive || isComplete ? Color.accentColor : .secondary)
            Text(title)
                .font(.callout.weight(isActive ? .semibold : .regular))
        }
        .padding(.vertical, Design.Spacing.sm)
        .padding(.horizontal, Design.Spacing.md)
        .background(isActive ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: Design.Radius.panel))
        .accessibilityElement(children: .combine)
    }
}

private struct ModuleSampleChooseFileStep: View {
    @Bindable var assistant: ModuleSampleImportAssistantModel

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.xl) {
            VStack(alignment: .leading, spacing: Design.Spacing.sm) {
                Text("Choose a source module")
                    .font(.headline)
                Text("Samples are extracted into the current song. Patterns, positions, tempo, and title remain unchanged.")
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: Design.Spacing.md) {
                Button {
                    assistant.chooseSourceWithPanel()
                } label: {
                    Label("Choose MOD or XM...", systemImage: "folder")
                }
                .controlSize(.large)

                if assistant.isAnalyzing {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let sourceURL = assistant.sourceURL {
                VStack(alignment: .leading, spacing: Design.Spacing.xs) {
                    Text(sourceURL.lastPathComponent)
                        .font(.system(.body, design: .monospaced))
                    Text(sourceURL.deletingLastPathComponent().path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(Design.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: Design.Radius.panel))
            }

            Text(assistant.statusMessage)
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(Design.Spacing.xxl)
    }
}

private struct ModuleSampleReviewStep: View {
    @Bindable var assistant: ModuleSampleImportAssistantModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: Design.Spacing.xs) {
                    Text("Select samples")
                        .font(.headline)
                    Text(assistant.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Select All") {
                    assistant.selectAll()
                }
                .disabled(assistant.candidates.isEmpty)

                Button("Select None") {
                    assistant.deselectAll()
                }
                .disabled(assistant.candidates.isEmpty)
            }
            .padding([.horizontal, .top], Design.Spacing.xl)
            .padding(.bottom, Design.Spacing.md)

            List {
                ForEach(assistant.candidates) { candidate in
                    ModuleSampleCandidateRow(
                        candidate: candidate,
                        isSelected: assistant.selectedSampleIDs.contains(candidate.id),
                        isPlaying: assistant.playingSampleID == candidate.id,
                        isPlayingLooped: assistant.playingSampleID == candidate.id && assistant.isPlayingLoopedPreview,
                        playheadProgress: assistant.playingSampleID == candidate.id ? assistant.previewPlayheadProgress : nil,
                        toggleSelection: { assistant.toggleSelection(for: candidate) },
                        togglePreview: { looped in assistant.togglePreview(for: candidate, looped: looped) }
                    )
                }
            }
            .listStyle(.plain)
        }
    }
}

private struct ModuleSampleCandidateRow: View {
    var candidate: ModuleSampleCandidate
    var isSelected: Bool
    var isPlaying: Bool
    var isPlayingLooped: Bool
    var playheadProgress: Double?
    var toggleSelection: () -> Void
    var togglePreview: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(
                get: { isSelected },
                set: { _ in toggleSelection() }
            )) {
                EmptyView()
            }
            .labelsHidden()

            VStack(alignment: .leading, spacing: 5) {
                Text(candidate.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(candidate.detailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 270, alignment: .leading)

            SampleWaveformView(summary: candidate.sample.waveformSummary, loop: candidate.sample.loop, playheadProgress: playheadProgress)
                .frame(minWidth: 180, idealWidth: 260, maxWidth: .infinity, minHeight: 42, maxHeight: 42)
                .accessibilityLabel("Waveform for \(candidate.name)")

            HStack(spacing: 6) {
                Button {
                    togglePreview(false)
                } label: {
                    Image(systemName: isPlaying && !isPlayingLooped ? "stop.fill" : "play.fill")
                        .frame(width: 18)
                }
                .help(isPlaying && !isPlayingLooped ? "Stop preview" : "Preview sample")
                .accessibilityLabel(isPlaying && !isPlayingLooped ? "Stop preview for \(candidate.name)" : "Preview \(candidate.name)")

                Button {
                    togglePreview(true)
                } label: {
                    Image(systemName: isPlayingLooped ? "stop.fill" : "repeat")
                        .frame(width: 18)
                }
                .disabled(candidate.sample.loop == nil)
                .help(candidate.sample.loop == nil ? "Sample has no loop" : (isPlayingLooped ? "Stop looped preview" : "Preview looped sample"))
                .accessibilityLabel(candidate.sample.loop == nil ? "Looped preview unavailable for \(candidate.name)" : (isPlayingLooped ? "Stop looped preview for \(candidate.name)" : "Preview \(candidate.name) looped"))
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }
}

private struct ModuleSampleCommitStep: View {
    @Bindable var assistant: ModuleSampleImportAssistantModel

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.xl) {
            VStack(alignment: .leading, spacing: Design.Spacing.sm) {
                Text("Import selected samples")
                    .font(.headline)
                Text("\(AppUnitFormatter.integer(assistant.selectedCandidates.count, unit: "samples")) will be appended as instruments in the current song.")
                    .foregroundStyle(.secondary)
            }

            List(assistant.selectedCandidates) { candidate in
                HStack {
                    Text(candidate.name)
                    Spacer()
                    Text(candidate.detailText)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 260)

            Spacer()
        }
        .padding(Design.Spacing.xxl)
    }
}

private struct ModuleSampleImportFooter: View {
    @Bindable var assistant: ModuleSampleImportAssistantModel
    var cancel: () -> Void
    var back: () -> Void
    var next: () -> Void
    var commit: () -> Void

    var body: some View {
        HStack {
            Text("\(assistant.selectedSampleIDs.count) selected")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button("Cancel", action: cancel)

            Button("Back", action: back)
                .disabled(assistant.step == .chooseFile)

            if assistant.step == .importSamples {
                Button("Import Samples", action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!assistant.canContinueToImport)
            } else {
                Button(assistant.step == .chooseFile ? "Choose..." : "Continue", action: next)
                    .keyboardShortcut(.defaultAction)
                    .disabled(assistant.step == .reviewSamples && !assistant.canContinueToImport)
            }
        }
        .padding(Design.Spacing.md)
    }
}
