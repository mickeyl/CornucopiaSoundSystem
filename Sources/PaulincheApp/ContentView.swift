import AppKit
import CoreTransferable
import PaulincheCore
import PaulincheControl
import PaulincheIO
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(\.openWindow) private var openWindow
    @Bindable var model: PaulincheAppModel
    @State private var isDropTargeted = false
    @State private var isInstrumentAudioDropTargeted = false

    var body: some View {
        PaulinchePerformanceDiagnostics.measure("ContentView.body") {
        ZStack {
            VStack(spacing: 0) {
                TransportBar(model: model)
                Divider()
                HSplitView {
                    if model.isLeftSidebarVisible {
                        SidebarView(model: model, isInstrumentAudioDropTargeted: $isInstrumentAudioDropTargeted)
                            .frame(minWidth: PaulincheLayoutDefaults.sidebarMinWidth, idealWidth: PaulincheLayoutDefaults.sidebarWidth)
                    }

                    PatternGridView(model: model)
                        .frame(minWidth: PaulincheLayoutDefaults.patternMinWidth)
                        .paulincheSplitPersistence(identifier: "main")

                    if model.isRightSidebarVisible {
                        InspectorView(model: model)
                            .frame(minWidth: PaulincheLayoutDefaults.inspectorMinWidth, idealWidth: PaulincheLayoutDefaults.inspectorWidth)
                    }
                }
                Divider()
                StatusBar(model: model)
            }

            if isDropTargeted && !isInstrumentAudioDropTargeted {
                DropOverlay()
            }
        }
        .disabled(model.isImportingModule)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDrop(of: SupportedSongFile.dropContentTypes, isTargeted: $isDropTargeted) { providers in
            guard !model.isImportingModule else { return false }
            return handleDrop(providers)
        }
        .onChange(of: model.sidSoundLabOpenRequestID) { _, requestID in
            guard requestID != nil else { return }
            openWindow(id: PaulincheWindowID.sidSoundLab)
        }
        .onChange(of: model.instrumentEditorOpenRequestID) { _, requestID in
            guard requestID != nil else { return }
            openWindow(id: PaulincheWindowID.instrumentEditor)
        }
        .confirmationDialog(
            "Replace Current Song?",
            isPresented: Binding(
                get: { model.isShowingReplaceSongConfirmation },
                set: { model.isShowingReplaceSongConfirmation = $0 }
            )
        ) {
            Button(model.pendingSongOpen?.actionName ?? "Open", role: .destructive) {
                model.confirmPendingSongOpen()
            }
            Button("Cancel", role: .cancel) {
                model.cancelPendingSongOpen()
            }
        } message: {
            Text("The current song has unsaved edits. Opening or importing another file will discard those changes.")
        }
        .sheet(isPresented: Binding(
            get: { model.isImportingModule },
            set: { if !$0 { model.cancelModuleImport() } }
        )) {
            ModuleImportProgressView(fileName: model.importingModuleFileName ?? "", cancel: model.cancelModuleImport)
                .disabled(false)
        }
        .sheet(isPresented: $model.isShowingWhatsNew) {
            WhatsNewView()
                .onAppear { WhatsNewHistory(defaults: .standard).markSeen(AppVersion.current) }
        }
        .task { presentUnseenReleaseIfPossible() }
        .onChange(of: model.isImportingModule) { _, busy in
            if !busy { presentUnseenReleaseIfPossible() }
        }
        .sheet(isPresented: Binding(
            get: { model.isShowingAbout },
            set: { model.isShowingAbout = $0 }
        )) {
            AboutView()
        }
        .sheet(isPresented: Binding(
            get: { model.isShowingSampleImportAssistant },
            set: { model.isShowingSampleImportAssistant = $0 }
        )) {
            ModuleSampleImportAssistantView(model: model)
        }
        .popover(isPresented: Binding(
            get: { model.isShowingTargetLabReport },
            set: { model.isShowingTargetLabReport = $0 }
        ), arrowEdge: .top) {
            if model.song.soundTarget == .commodoreSID {
                SIDTargetReportView(model: model)
            } else {
                TargetLabReportPopover(model: model)
            }
        }
        .toolbar { editorToolbar }
        }
    }

    @ToolbarContentBuilder
    private var editorToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            WindowToolbarToggle(
                title: "Library Sidebar",
                systemImage: "sidebar.leading",
                isOn: Binding(
                    get: { model.isLeftSidebarVisible },
                    set: { model.isLeftSidebarVisible = $0 }
                ),
                help: "Show or hide the library, arrangement, and instruments sidebar"
            )
        }

        ToolbarItemGroup(placement: .principal) {
            WindowToolbarButton(title: "Open Project", systemImage: "folder") {
                model.openProjectWithPanel()
            }

            WindowToolbarButton(title: "Save Project", systemImage: "square.and.arrow.down") {
                model.saveCurrentProject()
            }

            WindowToolbarButton(title: "Song Settings", systemImage: "slider.horizontal.3") {
                openWindow(id: PaulincheWindowID.songSettings)
            }

            Menu {
                Button("Import Module...") {
                    model.importModuleWithPanel()
                }

                Button("Import Samples From Module...") {
                    model.showSampleImportAssistant()
                }

                Button("Slice Audio Into Instruments...") {
                    openWindow(id: PaulincheWindowID.waveformSliceEditor)
                }

                Button("Import AU Instrument...") {
                    openWindow(id: PaulincheWindowID.auStudio)
                }
            } label: {
                Label("Import", systemImage: "tray.and.arrow.down")
                    .labelStyle(.iconOnly)
            }
            .help("Import modules, samples, or sliced audio")
            .accessibilityLabel("Import")
            .controlSize(.large)

            WindowToolbarButton(
                title: model.song.soundTarget == .commodoreSID ? SIDStrings.text("Check C64 Target") : "Check OCS Target",
                systemImage: "checkmark.seal"
            ) {
                model.runTargetLabCheck()
            }

            if model.song.soundTarget == .commodoreSID {
                WindowToolbarButton(title: SIDStrings.text("Play in C64 Emulator"), systemImage: "play.tv") {
                    model.playSongInC64Emulator()
                }
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            WindowToolbarButton(title: "Keyboard Shortcuts", systemImage: "keyboard") {
                openWindow(id: PaulincheWindowID.keyboardShortcuts)
            }

            WindowToolbarButton(title: "\(visibleApplicationShortName) Help", systemImage: "questionmark.circle") {
                openWindow(id: PaulincheWindowID.help)
            }

            WindowToolbarToggle(
                title: "Inspector",
                systemImage: "sidebar.trailing",
                isOn: Binding(
                    get: { model.isRightSidebarVisible },
                    set: { model.isRightSidebarVisible = $0 }
                ),
                help: "Show or hide the inspector sidebar"
            )
        }
    }

    private func presentUnseenReleaseIfPossible() {
        guard !model.isImportingModule,
              !model.isShowingAbout,
              !model.isShowingSampleImportAssistant,
              !model.isShowingReplaceSongConfirmation,
              !WhatsNewHistory(defaults: .standard).hasSeen(AppVersion.current)
        else { return }
        model.isShowingWhatsNew = true
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        loadDroppedFileURLs(from: providers) { urls in
            guard let url = urls.first else { return }
            model.openSupportedSongFile(url)
        }
    }
}

private struct WindowToolbarButton: View {
    var title: String
    var systemImage: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
        }
        .help(title)
        .accessibilityLabel(title)
        .controlSize(.large)
    }
}

private struct WindowToolbarToggle: View {
    var title: String
    var systemImage: String
    @Binding var isOn: Bool
    var help: String

    var body: some View {
        Toggle(isOn: $isOn) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
        }
        .toggleStyle(.button)
        .help(help)
        .accessibilityLabel("Toggle \(title)")
        .controlSize(.large)
    }
}

@discardableResult
private func loadDroppedFileURLs(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) -> Bool {
    let acceptedProviders = providers.filter { provider in
        provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            || provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
            || provider.audioRepresentationTypeIdentifier != nil
    }
    guard !acceptedProviders.isEmpty else { return false }

    let group = DispatchGroup()
    let collector = DroppedFileURLCollector()

    for provider in acceptedProviders {
        group.enter()
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                guard let url = droppedURL(from: item),
                      url.isFileURL
                else { return }
                collector.append(url)
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                defer { group.leave() }
                guard let url = droppedURL(from: item),
                      url.isFileURL
                else { return }
                collector.append(url)
            }
        } else if let audioTypeIdentifier = provider.audioRepresentationTypeIdentifier {
            loadDroppedAudioRepresentation(
                from: provider,
                typeIdentifier: audioTypeIdentifier,
                group: group,
                collector: collector
            )
        } else {
            group.leave()
        }
    }

    group.notify(queue: .main) {
        let urls = collector.snapshot()
        Task { @MainActor in
            completion(urls)
        }
    }

    return true
}

private func droppedURL(from item: NSSecureCoding?) -> URL? {
    if let itemURL = item as? URL {
        return itemURL
    }
    if let data = item as? Data {
        return URL(dataRepresentation: data, relativeTo: nil)
    }
    if let string = item as? String {
        return URL(string: string)
    }
    if let string = item as? NSString {
        return URL(string: string as String)
    }
    return nil
}

private func loadDroppedAudioRepresentation(
    from provider: NSItemProvider,
    typeIdentifier: String,
    group: DispatchGroup,
    collector: DroppedFileURLCollector
) {
    let providerBox = DroppedItemProvider(provider)
    providerBox.provider.loadInPlaceFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _, _ in
        if let url,
           let copiedURL = copyCoordinatedDroppedTemporaryFile(url, typeIdentifier: typeIdentifier),
           validateDroppedAudioFile(copiedURL) {
            collector.append(copiedURL)
            group.leave()
            return
        }

        providerBox.provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
            if let url,
               let copiedURL = copyDroppedTemporaryFile(url, typeIdentifier: typeIdentifier),
               validateDroppedAudioFile(copiedURL) {
                collector.append(copiedURL)
                group.leave()
                return
            }

            providerBox.provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                if let data,
                   let writtenURL = writeDroppedTemporaryData(data, typeIdentifier: typeIdentifier),
                   validateDroppedAudioFile(writtenURL) {
                    collector.append(writtenURL)
                    group.leave()
                    return
                }

                providerBox.provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                    defer { group.leave() }
                    if let url = droppedURL(from: item),
                       url.isFileURL,
                       let copiedURL = copyCoordinatedDroppedTemporaryFile(url, typeIdentifier: typeIdentifier),
                       validateDroppedAudioFile(copiedURL) {
                        collector.append(copiedURL)
                        return
                    }
                    if let data = item as? Data,
                       let writtenURL = writeDroppedTemporaryData(data, typeIdentifier: typeIdentifier),
                       validateDroppedAudioFile(writtenURL) {
                        collector.append(writtenURL)
                    }
                }
            }
        }
    }
}

private func copyCoordinatedDroppedTemporaryFile(_ url: URL, typeIdentifier: String) -> URL? {
    var copiedURL: URL?
    var coordinationError: NSError?
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readableURL in
        copiedURL = copyDroppedTemporaryFile(readableURL, typeIdentifier: typeIdentifier)
    }
    return coordinationError == nil ? copiedURL : nil
}

private func copyDroppedTemporaryFile(_ url: URL, typeIdentifier: String) -> URL? {
    let typeExtension = UTType(typeIdentifier)?.preferredFilenameExtension
    let pathExtension = url.pathExtension.isEmpty ? (typeExtension ?? "audio") : url.pathExtension
    let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("PaulincheDrop-\(UUID().uuidString)")
        .appendingPathExtension(pathExtension)
    do {
        try FileManager.default.copyItem(at: url, to: destination)
        return destination
    } catch {
        return nil
    }
}

private func writeDroppedTemporaryData(_ data: Data, typeIdentifier: String) -> URL? {
    let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("PaulincheDrop-\(UUID().uuidString)")
        .appendingPathExtension(preferredAudioExtension(for: typeIdentifier))
    do {
        try data.write(to: destination, options: .atomic)
        return destination
    } catch {
        return nil
    }
}

private func validateDroppedAudioFile(_ url: URL) -> Bool {
    guard SupportedAudioSampleFile.isImportableAudioSample(url) else {
        try? FileManager.default.removeItem(at: url)
        return false
    }
    return true
}

private func preferredAudioExtension(for typeIdentifier: String) -> String {
    if let preferred = UTType(typeIdentifier)?.preferredFilenameExtension {
        return preferred
    }

    let lowercasedIdentifier = typeIdentifier.lowercased()
    if lowercasedIdentifier.contains("wave") || lowercasedIdentifier.contains("wav") {
        return "wav"
    }
    if lowercasedIdentifier.contains("aiff") || lowercasedIdentifier.contains("aif") {
        return "aiff"
    }
    if lowercasedIdentifier.contains("mpeg") || lowercasedIdentifier.contains("mp3") {
        return "mp3"
    }
    if lowercasedIdentifier.contains("coreaudio") || lowercasedIdentifier.contains("caf") {
        return "caf"
    }
    return "audio"
}

private final class DroppedItemProvider: @unchecked Sendable {
    let provider: NSItemProvider

    init(_ provider: NSItemProvider) {
        self.provider = provider
    }
}

private extension NSItemProvider {
    var audioRepresentationTypeIdentifier: String? {
        registeredTypeIdentifiers.first { identifier in
            if UTType(identifier)?.conforms(to: .audio) == true {
                return true
            }

            let lowercasedIdentifier = identifier.lowercased()
            return lowercasedIdentifier.contains("wave")
                || lowercasedIdentifier.contains("wav")
                || lowercasedIdentifier.contains("aiff")
                || lowercasedIdentifier.contains("aif")
                || lowercasedIdentifier.contains("mpeg")
                || lowercasedIdentifier.contains("mp3")
                || lowercasedIdentifier.contains("coreaudio")
                || lowercasedIdentifier.contains("caf")
        }
    }
}

private final class DroppedFileURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    func snapshot() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }
}

private struct DropOverlay: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            }
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 34, weight: .semibold))
                    Text(SIDStrings.text("Drop MOD, XM, SID, or a \(visibleApplicationShortName) song"))
                        .font(.headline)
                }
                .foregroundStyle(Color.accentColor)
            }
            .padding(18)
            .allowsHitTesting(false)
    }
}

private struct TransportBar: View {
    @Bindable var model: PaulincheAppModel

    var body: some View {
        PaulinchePerformanceDiagnostics.measure("TransportBar.body") {
        HStack(spacing: 22) {
            HStack(spacing: 9) {
                TransportControlButton(
                    systemName: playButtonImage,
                    help: playButtonHelp,
                    isActive: model.playback.isPlaying || model.isStartingPlayback || model.isCountingIn,
                    activeTint: .green,
                    isEnabled: !model.isStartingPlayback && !model.isCountingIn
                ) {
                    model.performTransportCommand(.transportPlay)
                }

                TransportControlButton(
                    systemName: "stop.fill",
                    help: "Stop",
                    isActive: !model.playback.isTransportActive && !model.isStartingPlayback && !model.isCountingIn,
                    activeTint: .secondary,
                    usesSubtleActiveState: true
                ) {
                    model.performTransportCommand(.transportStop)
                }

                TransportControlButton(
                    systemName: "record.circle",
                    help: model.playback.isRecording ? "Disable Record" : "Record (Command-click for count-in)",
                    isActive: model.playback.isRecording,
                    activeTint: .red
                ) {
                    let modifierFlags = (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags)
                        .intersection(.deviceIndependentFlagsMask)
                    if modifierFlags.contains(.command) {
                        model.performTransportCommand(.transportRecordCountIn)
                    } else {
                        model.execute(.transportToggleRecord)
                    }
                }

                TransportControlButton(
                    systemName: "metronome",
                    help: model.playback.isMetronomeEnabled ? "Disable Metronome" : "Metronome",
                    isActive: model.playback.isMetronomeEnabled,
                    activeTint: Color.accentColor
                ) {
                    model.toggleMetronome()
                }

                TransportControlButton(
                    systemName: model.playback.loopMode == .pattern ? "repeat.1" : "repeat",
                    help: loopModeHelp(model.playback.loopMode),
                    isActive: model.playback.loopMode != .off,
                    activeTint: Color.accentColor,
                    animatesSymbolChange: false
                ) {
                    model.execute(.transportToggleLoop)
                }
            }

            Divider()

            SongPositionSummary(model: model)

            Spacer(minLength: 18)

            OscilloscopeView(model: model, phosphorPersistenceSeconds: model.phosphorPersistenceSeconds)
                .frame(width: 240, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                }
                .help("Live waveform oscilloscope (phosphor persistence)")

            TransportChannelMeter(model: model)
                .layoutPriority(1)

            Divider()

            MIDIActivityPanel(model: model)
        }
        .padding(.horizontal, 22)
        .frame(height: 112)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var playButtonImage: String {
        if model.isStartingPlayback {
            return "hourglass"
        }
        if model.isCountingIn {
            return "metronome"
        }
        return model.playback.isPlaying ? "pause.fill" : "play.fill"
    }

    private var playButtonHelp: String {
        if model.isStartingPlayback {
            return "Starting playback"
        }
        if model.isCountingIn {
            return "Recording count-in"
        }
        if model.playback.isPlaying {
            return "Pause"
        }
        return model.playback.isPaused ? "Resume" : "Play"
    }

    private func loopModeHelp(_ mode: LoopMode) -> String {
        switch mode {
            case .off: "Loop: Off"
            case .pattern: "Loop: Pattern"
            case .arrangement: "Loop: Arrangement"
        }
    }
}

private struct TransportControlButton: View {
    var systemName: String
    var help: String
    var isActive: Bool
    var activeTint: Color
    var usesSubtleActiveState = false
    var animatesSymbolChange = true
    var isEnabled = true
    var action: () -> Void

    var body: some View {
        Button {
            guard isEnabled else { return }
            action()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(backgroundColor)
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(borderColor, lineWidth: isActive ? 1.4 : 1)
                    }

                Image(systemName: systemName)
                    .font(.system(size: 18, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(iconColor)
                    .frame(width: 24, height: 24, alignment: .center)
                    .contentTransition(animatesSymbolChange ? .symbolEffect(.replace) : .identity)
            }
            .frame(width: 40, height: 34, alignment: .center)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.62)
        .help(help)
        .accessibilityLabel(help)
        .alignmentGuide(.firstTextBaseline) { dimensions in
            dimensions[VerticalAlignment.center]
        }
        .alignmentGuide(.lastTextBaseline) { dimensions in
            dimensions[VerticalAlignment.center]
        }
    }

    private var backgroundColor: Color {
        guard isActive else {
            return Color(nsColor: .controlBackgroundColor)
        }
        if usesSubtleActiveState {
            return activeTint.opacity(0.14)
        }
        return activeTint.opacity(0.28)
    }

    private var borderColor: Color {
        guard isActive else {
            return Color(nsColor: .separatorColor).opacity(0.72)
        }
        return activeTint.opacity(usesSubtleActiveState ? 0.42 : 0.86)
    }

    private var iconColor: Color {
        guard isActive else {
            return .primary
        }
        return usesSubtleActiveState ? .primary : activeTint
    }
}

/// Leaf view so the ~25 Hz meter-bin updates only re-evaluate this body and not
/// the whole transport bar with its symbol buttons.
private struct TransportChannelMeter: View {
    var model: PaulincheAppModel

    var body: some View {
        PaulinchePerformanceDiagnostics.measure("TransportChannelMeter.body") {
        ChannelLEDMeter(levelBins: model.channelLevelBins, peakBins: model.channelPeakBins, segmentCount: 12)
        }
    }
}

/// Flashes briefly on any MIDI-sourced input (key, pressure, CC, pitch bend, ribbon) — a
/// pure activity indicator, distinct from the tracker/instrument-editor MIDI routing.
/// The LED's tint follows `midiActivityFocus` so it already hints which part of the app
/// the input is going to; a future per-panel MIDI icon can key off the same property to
/// highlight itself when it, specifically, owns MIDI input focus.
private struct MIDIActivityPanel: View {
    var model: PaulincheAppModel
    @State private var isLit = false
    @State private var fadeTask: Task<Void, Never>?

    var body: some View {
        PaulinchePerformanceDiagnostics.measure("MIDIActivityPanel.body") {
        VStack(spacing: 7) {
            Image(systemName: "pianokeys")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(height: 18)

            Circle()
                .fill(isLit ? focusTint : Color.secondary.opacity(0.18))
                .frame(width: 10, height: 10)
                .overlay {
                    Circle().stroke(Color.secondary.opacity(0.35), lineWidth: 1)
                }
                .shadow(color: isLit ? focusTint.opacity(0.75) : .clear, radius: 4)

            Text("MIDI")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(width: 58)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .help(model.lastMIDIInputSummary)
        .onChange(of: model.midiActivityTick) {
            flash()
        }
        }
    }

    private var focusTint: Color {
        switch model.midiActivityFocus {
            case .tracker:
                .green
            case .instrumentEditor:
                .accentColor
        }
    }

    private func flash() {
        fadeTask?.cancel()
        withAnimation(.easeOut(duration: 0.04)) {
            isLit = true
        }
        fadeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) {
                isLit = false
            }
        }
    }
}

private struct SongPositionSummary: View {
    @Bindable var model: PaulincheAppModel

    var body: some View {
        PaulinchePerformanceDiagnostics.measure("SongPositionSummary.body") {
        Grid(horizontalSpacing: 24, verticalSpacing: 3) {
            GridRow {
                MetricLabel(title: "Pattern", value: "\(currentPatternID)")
                MetricLabel(title: "Row", value: String(format: "%02X", model.cursor.row))
                MetricLabel(title: "Channel", value: "\(model.cursor.channel + 1)")
                MetricLabel(title: "Field", value: model.cursor.field.shortLabel)
                if model.song.groove.isEmpty {
                    MetricLabel(title: "Tempo", value: "\(model.song.tempo)")
                    MetricLabel(title: "Speed", value: "\(model.song.speed)")
                } else {
                    MetricLabel(title: "Timing", value: effectiveGrooveTempo)
                    MetricLabel(title: "Groove", value: model.song.groove.map(String.init).joined(separator: "–"))
                }
            }
        }
        .fixedSize()
        }
    }

    private var currentPatternID: Int {
        guard model.song.orders.indices.contains(model.cursor.order) else {
            return 0
        }
        return model.song.orders[model.cursor.order].patternID
    }

    private var effectiveGrooveTempo: String {
        let bpm = PlaybackTiming.ocsBeatsPerMinute(
            baseSpeed: model.song.speed,
            groove: model.song.groove,
            frameRate: PlaybackTiming.playerFrameRate(soundTarget: model.song.soundTarget)
        )
        return "≈" + AppUnitFormatter.decimal(bpm, fractionDigits: 0, unit: "BPM")
    }
}

private struct MetricLabel: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .monospaced))
        }
        .frame(minWidth: 66, alignment: .leading)
    }
}

private struct ChannelLEDMeter: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme

    var levelBins: [UInt8]
    var peakBins: [UInt8]
    var segmentCount: Int

    func makeNSView(context: Context) -> ChannelLEDMeterView {
        let view = ChannelLEDMeterView()
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ nsView: ChannelLEDMeterView, context: Context) {
        PaulinchePerformanceDiagnostics.measure("ChannelLEDMeter.updateNSView") {
            nsView.update(levelBins: levelBins, peakBins: peakBins, segmentCount: segmentCount, isDark: colorScheme == .dark)
        }
    }
}

private final class ChannelLEDMeterView: NSView {
    private var levelBins: [UInt8] = []
    private var peakBins: [UInt8] = []
    private var segmentCount = 12
    private var isDark = false

    private let segmentColors: [NSColor] = [
        .systemGreen,
        .systemGreen,
        .systemGreen,
        .systemMint,
        .systemMint,
        .systemYellow,
        .systemYellow,
        .systemOrange,
        .systemOrange,
        .systemOrange,
        .systemRed,
        .systemRed,
    ]

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 88)
    }

    func update(levelBins: [UInt8], peakBins: [UInt8], segmentCount: Int, isDark: Bool) {
        let normalizedSegmentCount = max(1, segmentCount)
        guard self.levelBins != levelBins || self.peakBins != peakBins || self.segmentCount != normalizedSegmentCount || self.isDark != isDark else {
            return
        }
        self.levelBins = levelBins
        self.peakBins = peakBins
        self.segmentCount = normalizedSegmentCount
        self.isDark = isDark
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        PaulinchePerformanceDiagnostics.measure("ChannelLEDMeterView.draw") {
            super.draw(dirtyRect)

            NSColor.controlBackgroundColor.setFill()
            bounds.fill()

            guard !levelBins.isEmpty else { return }

            let horizontalPadding: CGFloat = 12
            let topPadding: CGFloat = 8
            let bottomPadding: CGFloat = 7
            let labelHeight: CGFloat = 13
            let channelCount = levelBins.count
            let spacing: CGFloat = channelCount > 24 ? 4 : (channelCount > 16 ? 6 : 12)
            let availableWidth = max(1, bounds.width - horizontalPadding * 2 - spacing * CGFloat(max(0, channelCount - 1)))
            let segmentWidth = max(5, min(24, floor(availableWidth / CGFloat(channelCount))))
            let segmentSpacing: CGFloat = segmentCount > 12 ? 1 : 2
            let meterHeight = max(1, bounds.height - topPadding - bottomPadding - labelHeight)
            let segmentHeight = max(2, min(4, floor((meterHeight - segmentSpacing * CGFloat(segmentCount - 1)) / CGFloat(segmentCount))))
            let meterUsedHeight = segmentHeight * CGFloat(segmentCount) + segmentSpacing * CGFloat(segmentCount - 1)
            let startX = horizontalPadding
            let startY = topPadding + max(0, (meterHeight - meterUsedHeight) * 0.5)
            let inactiveColor = NSColor.secondaryLabelColor.withAlphaComponent(isDark ? 0.24 : 0.16)
            let labelAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]

            for channel in 0..<channelCount {
                let x = startX + CGFloat(channel) * (segmentWidth + spacing)
                let litSegments = min(segmentCount, Int(levelBins[channel]))
                let peakSegment = peakBins.indices.contains(channel) ? min(segmentCount, Int(peakBins[channel])) : 0
                for segment in 0..<segmentCount {
                    let y = startY + CGFloat(segmentCount - 1 - segment) * (segmentHeight + segmentSpacing)
                    let rect = NSRect(x: x, y: y, width: segmentWidth, height: segmentHeight)
                    let isPeakSegment = peakSegment > litSegments && segment == peakSegment - 1
                    (segment < litSegments || isPeakSegment ? color(for: segment) : inactiveColor).setFill()
                    NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
                }

                let label = "\(channel + 1)" as NSString
                let labelSize = label.size(withAttributes: labelAttributes)
                let labelRect = NSRect(
                    x: x + (segmentWidth - labelSize.width) * 0.5,
                    y: bounds.height - bottomPadding - labelHeight + 1,
                    width: max(segmentWidth, labelSize.width),
                    height: labelHeight
                )
                label.draw(in: labelRect, withAttributes: labelAttributes)
            }
        }
    }

    private func color(for segment: Int) -> NSColor {
        guard segmentColors.indices.contains(segment) else { return .systemRed }
        return segmentColors[segment]
    }
}

private struct SidebarView: View {
    @Bindable var model: PaulincheAppModel
    @Binding var isInstrumentAudioDropTargeted: Bool

    var body: some View {
        PaulinchePerformanceDiagnostics.measure("SidebarView.body") {
        VStack(alignment: .leading, spacing: 10) {
            SidebarLibrarySection(model: model)
                .frame(
                    minHeight: PaulincheLayoutDefaults.sidebarLibraryPaneMinHeight,
                    idealHeight: PaulincheLayoutDefaults.sidebarLibraryPaneHeight,
                    maxHeight: PaulincheLayoutDefaults.sidebarLibraryPaneHeight
                )

            Divider()

            VSplitView {
                SidebarOrdersSection(model: model)
                    .frame(minHeight: PaulincheLayoutDefaults.sidebarOrdersPaneMinHeight)

                SidebarInstrumentsSection(model: model, isAudioDropTargeted: $isInstrumentAudioDropTargeted)
                    .frame(minHeight: PaulincheLayoutDefaults.sidebarInstrumentsPaneMinHeight)
                    .paulincheVerticalSplitPersistence(identifier: "sidebar-arrangement-instruments")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor))
        }
    }
}

private struct SidebarLibrarySection: View {
    @Bindable var model: PaulincheAppModel
    @State private var isDropTargeted = false
    @FocusState private var isSearchFieldFocused: Bool

    var body: some View {
        PaulinchePerformanceDiagnostics.measure("SidebarLibrarySection.body") {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                SidebarSectionHeader(title: "Library")
                Spacer()
                LibraryToolbarButton(systemImage: "folder.badge.plus", help: "Add library") {
                    model.chooseInstrumentLibraryRootWithPanel()
                }
                LibraryToolbarButton(systemImage: "arrow.clockwise", help: "Rescan libraries") {
                    model.rescanInstrumentLibrary()
                }
                .disabled(!model.hasInstrumentLibraryRoots || model.isScanningInstrumentLibrary)
                LibraryToolbarButton(systemImage: "plus", help: "Add selected item to instruments") {
                    model.importSelectedInstrumentLibraryEntry()
                }
                .disabled(model.instrumentLibraryViewMode != .content || model.selectedInstrumentLibraryEntryID == nil)
                LibraryToolbarButton(systemImage: "trash", help: "Remove selected library") {
                    model.removeSelectedInstrumentLibraryRoot()
                }
                .disabled(model.instrumentLibraryViewMode != .libraries || model.selectedInstrumentLibraryRootID == nil)
            }

            Picker("Library View", selection: Binding(
                get: { model.instrumentLibraryViewMode },
                set: { model.setInstrumentLibraryViewMode($0) }
            )) {
                ForEach(InstrumentLibraryViewMode.allCases) { mode in
                    Label(mode.label, systemImage: mode.systemImage)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            TextField(model.instrumentLibraryViewMode == .libraries ? "Search Libraries" : "Search Content", text: Binding(
                get: { model.instrumentLibrarySearchText },
                set: { model.setInstrumentLibrarySearchText($0) }
            ))
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .focused($isSearchFieldFocused)
            .onChange(of: isSearchFieldFocused) { _, isFocused in
                if isFocused {
                    model.focusTrackerArea(.library)
                }
            }
            .onChange(of: model.focusedTrackerArea) { _, focusedArea in
                if focusedArea != .library {
                    isSearchFieldFocused = false
                }
            }

            libraryContent
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            model.focusTrackerArea(.library)
        })
        .focusPaneRing(model.focusedTrackerArea == .library)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    }
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL, UTType.url], isTargeted: $isDropTargeted) { providers in
            loadDroppedFileURLs(from: providers) { urls in
                handleDroppedLibraryURLs(urls)
            }
        }
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        if !model.hasInstrumentLibraryRoots {
            LibraryEmptyState(systemImage: "folder", title: "No Libraries") {
                model.chooseInstrumentLibraryRootWithPanel()
            }
        } else if model.isScanningInstrumentLibrary {
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Libraries")
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.instrumentLibraryViewMode == .libraries {
            libraryRootsContent
        } else {
            libraryEntriesContent
        }
    }

    @ViewBuilder
    private var libraryEntriesContent: some View {
        if model.visibleInstrumentLibraryEntries.isEmpty {
            LibraryEmptyState(systemImage: "waveform", title: "No Items") {
                model.rescanInstrumentLibrary()
            }
        } else {
            ScrollViewReader { proxy in
                List {
                    ForEach(model.visibleInstrumentLibraryEntries) { entry in
                        InstrumentLibraryRow(
                            model: model,
                            entry: entry,
                            preview: {
                                model.toggleInstrumentLibraryPreview(for: entry, looped: false)
                            },
                            importToSong: {
                                model.importInstrumentLibraryEntry(entry)
                            },
                            select: {
                                model.selectInstrumentLibraryEntry(entry)
                            }
                        )
                        // No explicit .id() here: it would defeat List's lazy loading and
                        // instantiate every row in the library on each update. ForEach's
                        // implicit identity (Identifiable + Hashable) is what scrollTo uses.
                        .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .onDrag {
                            instrumentLibraryDragItemProvider(for: entry)
                        }
                    }
                }
                .listStyle(.plain)
                .onAppear {
                    scrollSelectedLibraryEntryIntoView(model.selectedInstrumentLibraryEntryID, proxy: proxy, animated: false)
                }
                .onChange(of: model.selectedInstrumentLibraryEntryID) { _, selectedID in
                    scrollSelectedLibraryEntryIntoView(selectedID, proxy: proxy, animated: false)
                }
            }
        }
    }

    @ViewBuilder
    private var libraryRootsContent: some View {
        if model.visibleInstrumentLibraryRoots.isEmpty {
            LibraryEmptyState(systemImage: "folder", title: "No Libraries") {
                model.rescanInstrumentLibrary()
            }
        } else {
            ScrollViewReader { proxy in
                List {
                    ForEach(model.visibleInstrumentLibraryRoots) { root in
                        InstrumentLibraryRootRow(
                            model: model,
                            root: root,
                            select: {
                                model.selectInstrumentLibraryRoot(root)
                            },
                            remove: {
                                model.removeInstrumentLibraryRoot(root)
                            }
                        )
                        .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .onAppear {
                    scrollSelectedLibraryRootIntoView(model.selectedInstrumentLibraryRootID, proxy: proxy, animated: false)
                }
                .onChange(of: model.selectedInstrumentLibraryRootID) { _, selectedID in
                    scrollSelectedLibraryRootIntoView(selectedID, proxy: proxy, animated: false)
                }
            }
        }
    }

    private func scrollSelectedLibraryEntryIntoView(_ selectedID: String?, proxy: ScrollViewProxy, animated: Bool) {
        guard let selectedID,
              model.visibleInstrumentLibraryEntries.contains(where: { $0.id == selectedID })
        else { return }

        // Scroll only enough to keep the selection visible (anchor: nil) rather than
        // re-centering on every move — re-centering on each held-arrow keypress made the
        // list lurch. Non-animated so rapid key-repeat scrolls smoothly.
        if animated {
            withAnimation(.easeOut(duration: 0.12)) {
                proxy.scrollTo(selectedID)
            }
        } else {
            proxy.scrollTo(selectedID)
        }
    }

    private func scrollSelectedLibraryRootIntoView(_ selectedID: String?, proxy: ScrollViewProxy, animated: Bool) {
        guard let selectedID,
              model.visibleInstrumentLibraryRoots.contains(where: { $0.id == selectedID })
        else { return }

        // Scroll only enough to keep the selection visible (anchor: nil) rather than
        // re-centering on every move — re-centering on each held-arrow keypress made the
        // list lurch. Non-animated so rapid key-repeat scrolls smoothly.
        if animated {
            withAnimation(.easeOut(duration: 0.12)) {
                proxy.scrollTo(selectedID)
            }
        } else {
            proxy.scrollTo(selectedID)
        }
    }

    private func handleDroppedLibraryURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if let directory = urls.first(where: { $0.isDirectoryURL }) {
            model.scanInstrumentLibraryRoot(directory)
            return
        }
        model.importLibraryFilesAsInstruments(urls)
    }
}

private struct LibraryToolbarButton: View {
    var systemImage: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 20)
                .contentShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct LibraryEmptyState: View {
    var systemImage: String
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 22, weight: .medium))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct InstrumentLibraryRow: View {
    @Environment(\.colorScheme) private var colorScheme

    var model: PaulincheAppModel
    var entry: InstrumentLibraryEntry
    var preview: () -> Void
    var importToSong: () -> Void
    var select: () -> Void

    // Read observable state in the row's own body, not in the List body: this way a
    // selection change or a preview-playhead tick (every 16ms) only re-renders the rows it
    // affects instead of invalidating (and re-diffing) the entire library list.
    private var isSelected: Bool {
        model.selectedInstrumentLibraryEntryID == entry.id
    }

    private var isPreviewing: Bool {
        model.isPreviewingInstrumentLibraryEntry(entry)
    }

    private var playheadProgress: Double? {
        model.instrumentLibraryPlayheadProgress(for: entry)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: entry.kind == .audioSample ? "waveform" : "pianokeys")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSelected ? selectedPrimaryText : .secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? selectedPrimaryText : .primary)
                    .lineLimit(1)
                Text(entry.subtitle)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? selectedSecondaryText : .secondary)
                    .lineLimit(1)
            }

            if entry.exceedsOCSDuration {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .help("Longer than 20 s — won't fit Amiga chip RAM as an OCS instrument sample. Still fine to preview or trim before import.")
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                InstrumentPreviewButton(
                    systemImage: isPreviewing ? "stop.fill" : "play.fill",
                    isSelected: isSelected,
                    isActive: isPreviewing,
                    isEnabled: true,
                    help: isPreviewing ? "Stop preview" : "Preview",
                    accessibilityLabel: isPreviewing ? "Stop preview for \(entry.name)" : "Preview \(entry.name)",
                    buttonSize: CGSize(width: 22, height: 20),
                    iconSize: 10,
                    progress: playheadProgress,
                    action: preview
                )
                InstrumentPreviewButton(
                    systemImage: "plus",
                    isSelected: isSelected,
                    isActive: false,
                    isEnabled: true,
                    help: "Add to instruments",
                    accessibilityLabel: "Add \(entry.name) to instruments",
                    buttonSize: CGSize(width: 22, height: 20),
                    iconSize: 10,
                    action: importToSong
                )
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        // See InstrumentListRow: keep the select/open gesture behind the row's controls so
        // the preview button prelistens without the cell swallowing the click (macOS 26).
        .background {
            RoundedRectangle(cornerRadius: Design.Radius.section)
                .fill(selectionBackground)
                .contentShape(Rectangle())
                // Instant selection: a simultaneous single-tap avoids the ~1s double-click
                // wait `.exclusively(before:)` imposes. Double-click still imports to the song.
                .gesture(TapGesture(count: 2).onEnded(importToSong))
                .simultaneousGesture(TapGesture().onEnded(select))
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: Design.Radius.section)
                    .stroke(Design.Selection.elementBorder(colorScheme: colorScheme), lineWidth: 1)
            }
        }
    }

    private var selectionBackground: Color {
        isSelected ? Design.Selection.elementBackground(colorScheme: colorScheme) : .clear
    }

    private var selectedPrimaryText: Color {
        Design.Selection.primaryText(colorScheme: colorScheme)
    }

    private var selectedSecondaryText: Color {
        Design.Selection.secondaryText(colorScheme: colorScheme)
    }
}

private struct InstrumentLibraryRootRow: View {
    @Environment(\.colorScheme) private var colorScheme

    var model: PaulincheAppModel
    var root: InstrumentLibraryRootEntry
    var select: () -> Void
    var remove: () -> Void

    // See InstrumentLibraryRow: read selection in the row body to keep list-wide
    // invalidation off the selection-change path.
    private var isSelected: Bool {
        model.selectedInstrumentLibraryRootID == root.id
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSelected ? selectedPrimaryText : Color.accentColor)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(root.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? selectedPrimaryText : .primary)
                    .lineLimit(1)
                Text(root.subtitle)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? selectedSecondaryText : .secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            InstrumentPreviewButton(
                systemImage: "trash",
                isSelected: isSelected,
                isActive: false,
                isEnabled: true,
                help: "Remove library",
                accessibilityLabel: "Remove \(root.name) from library",
                buttonSize: CGSize(width: 22, height: 20),
                iconSize: 10,
                action: remove
            )
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(selectionBackground, in: RoundedRectangle(cornerRadius: Design.Radius.section))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: Design.Radius.section)
                    .stroke(Design.Selection.elementBorder(colorScheme: colorScheme), lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
    }

    private var selectionBackground: Color {
        isSelected ? Design.Selection.elementBackground(colorScheme: colorScheme) : .clear
    }

    private var selectedPrimaryText: Color {
        Design.Selection.primaryText(colorScheme: colorScheme)
    }

    private var selectedSecondaryText: Color {
        Design.Selection.secondaryText(colorScheme: colorScheme)
    }
}

private func instrumentLibraryDragItemProvider(for entry: InstrumentLibraryEntry) -> NSItemProvider {
    NSItemProvider(contentsOf: entry.url) ?? NSItemProvider(object: entry.url as NSURL)
}

private extension URL {
    var isDirectoryURL: Bool {
        (try? resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
}

private struct SidebarOrdersSection: View {
    @Bindable var model: PaulincheAppModel
    @State private var draggingOrderIndex: Int?
    @State private var dropTargetIndex: Int?
    @State private var transposeTarget: TransposeTarget?
    @AppStorage("Paulinche.ArrangementPane.mode") private var paneModeRaw = ArrangementPaneMode.positions.rawValue

    private enum ArrangementPaneMode: String, CaseIterable {
        case positions
        case patterns
    }

    private var paneMode: ArrangementPaneMode {
        ArrangementPaneMode(rawValue: paneModeRaw) ?? .positions
    }

    /// Identifies the order whose transpose-duplicate sheet is open.
    private struct TransposeTarget: Identifiable {
        let index: Int
        var id: Int { index }
    }

    private let minimumTileWidth: CGFloat = 54
    private let minimumPatternTileWidth: CGFloat = 96
    private let columnSpacing: CGFloat = 8
    private let columns = [
        GridItem(.adaptive(minimum: 54, maximum: 72), spacing: 8)
    ]
    private let patternColumns = [
        GridItem(.adaptive(minimum: 96, maximum: 150), spacing: 8)
    ]

    var body: some View {
        PaulinchePerformanceDiagnostics.measure("SidebarOrdersSection.body") {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SidebarSectionHeader(title: "Arrangement")
                    Picker("", selection: $paneModeRaw) {
                        Text("Positions").tag(ArrangementPaneMode.positions.rawValue)
                        Text("Patterns").tag(ArrangementPaneMode.patterns.rawValue)
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                    Button {
                        model.focusTrackerArea(.arrangement)
                        if NSEvent.modifierFlags.contains(.command) {
                            transposeTarget = TransposeTarget(index: model.cursor.order)
                        } else {
                            model.appendPattern()
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("Append pattern (⌘-click: duplicate with transposition)")
                }

                if paneMode == .patterns {
                    patternManagerGrid
                } else {
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        ForEach(Array(model.song.orders.enumerated()), id: \.offset) { index, order in
                            OrderGridTile(
                                orderIndex: index,
                                patternID: order.patternID,
                                repeatCount: order.repeatCount,
                                isSelected: model.isOrderPositionSelected(index),
                                isDropTarget: dropTargetIndex == index,
                                isDragging: draggingOrderIndex == index,
                                select: {
                                    model.selectOrderPosition(index, extendingRange: NSEvent.modifierFlags.contains(.shift))
                                },
                                play: {
                                    model.startPlayback(atOrder: index)
                                }
                            )
                            .onDrag {
                                model.focusTrackerArea(.arrangement)
                                draggingOrderIndex = index
                                return NSItemProvider(object: "paulinche-order-\(index)" as NSString)
                            }
                            .onDrop(
                                of: [UTType.plainText],
                                isTargeted: Binding(
                                    get: { dropTargetIndex == index },
                                    set: { isTargeted in
                                        dropTargetIndex = isTargeted ? index : (dropTargetIndex == index ? nil : dropTargetIndex)
                                    }
                                )
                            ) { _ in
                                moveDraggedOrder(to: index)
                            }
                            .contextMenu {
                                orderContextMenu(for: index)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                }
            }
            .sheet(item: $transposeTarget) { target in
                PatternTransposeDuplicateSheet(model: model, orderIndex: target.index)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded {
                model.focusTrackerArea(.arrangement)
            })
            .focusPaneRing(model.focusedTrackerArea == .arrangement)
            .onAppear {
                model.arrangementPaneShowsPatterns = paneMode == .patterns
                model.updateArrangementKeyboardColumnCount(columnCount(for: proxy.size.width))
                model.updatePatternKeyboardColumnCount(patternColumnCount(for: proxy.size.width))
            }
            .onChange(of: proxy.size.width) { _, width in
                model.updateArrangementKeyboardColumnCount(columnCount(for: width))
                model.updatePatternKeyboardColumnCount(patternColumnCount(for: width))
            }
            .onChange(of: paneModeRaw) { _, _ in
                model.arrangementPaneShowsPatterns = paneMode == .patterns
                model.focusTrackerArea(.arrangement)
            }
        }
        }
    }

    /// The Patterns mode: every pattern in the song, including unreferenced
    /// ones — the management level the position grid cannot show.
    private var patternManagerGrid: some View {
        ScrollView {
            LazyVGrid(columns: patternColumns, alignment: .leading, spacing: 8) {
                ForEach(model.managedPatterns) { pattern in
                    PatternGridTile(
                        pattern: pattern,
                        usageCount: model.patternUsageCount(pattern.id),
                        isSelected: model.isManagedPatternSelected(pattern.id),
                        select: {
                            model.selectManagedPattern(pattern.id, extendingRange: NSEvent.modifierFlags.contains(.shift))
                        },
                        open: {
                            model.openPatternInTracker(pattern.id)
                        }
                    )
                    .contextMenu {
                        patternContextMenu(for: pattern)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func patternContextMenu(for pattern: PaulincheCore.Pattern) -> some View {
        // Right-click inside the active range targets the whole selection for
        // Duplicate/Delete, outside it just that tile — like the positions menu.
        let usage = model.patternUsageCount(pattern.id)
        let targetCount = model.managedPatternSelectionCount(containing: pattern.id)
        Button("Rename…") {
            model.renamePatternWithPrompt(pattern.id)
        }
        Button(targetCount > 1 ? "Duplicate \(targetCount) Patterns" : "Duplicate") {
            if targetCount > 1 {
                model.duplicateSelectedManagedPatterns()
            } else {
                model.duplicateManagedPattern(pattern.id)
            }
        }
        Button("Duplicate with Transposition…") {
            if let order = model.firstOrder(withPattern: pattern.id) {
                transposeTarget = TransposeTarget(index: order)
            }
        }
        .disabled(usage == 0)

        Divider()

        Button("Append Position") {
            model.appendPositionForPattern(pattern.id)
        }

        Divider()

        Button("Clear", role: .destructive) {
            model.confirmAndClearManagedPattern(pattern.id)
        }
        if targetCount > 1 {
            Button("Delete \(targetCount) Patterns", role: .destructive) {
                model.confirmAndDeleteSelectedManagedPatterns()
            }
        } else {
            Button(usage > 0 ? "Delete (removes \(usage) \(usage == 1 ? "position" : "positions"))" : "Delete", role: .destructive) {
                model.confirmAndDeleteManagedPattern(pattern.id)
            }
        }
    }

    @ViewBuilder
    private func orderContextMenu(for index: Int) -> some View {
        // Right-click inside the active range acts on the whole selection,
        // outside it on just that tile — standard macOS context semantics.
        // The range verbs duplicate *positions* (same patterns); the single
        // verb keeps its historical duplicate-the-pattern semantics.
        let targetCount = model.orderSelectionCount(containing: index)
        Button(targetCount > 1 ? "Duplicate \(targetCount) Positions" : "Duplicate") {
            if targetCount > 1 {
                model.duplicateSelectedOrders()
            } else {
                model.duplicatePattern(atOrder: index)
            }
        }
        Button("Duplicate with Transposition…") {
            transposeTarget = TransposeTarget(index: index)
        }

        Divider()

        Button("Insert Empty Pattern After") {
            model.insertEmptyPattern(afterOrder: index)
        }
        Button("Move Up") {
            model.moveOrderUp(atOrder: index)
        }
        .disabled(index == 0)
        Button("Move Down") {
            model.moveOrderDown(atOrder: index)
        }
        .disabled(index >= model.song.orders.count - 1)

        Divider()

        Button(targetCount > 1 ? "Delete \(targetCount) Positions" : "Delete", role: .destructive) {
            if targetCount > 1 {
                model.confirmAndDeleteSelectedOrders()
            } else {
                model.confirmAndDeleteOrder(atOrder: index)
            }
        }
        .disabled(model.song.orders.count <= 1)
    }

    private func columnCount(for width: CGFloat) -> Int {
        max(1, Int((width + columnSpacing) / (minimumTileWidth + columnSpacing)))
    }

    private func patternColumnCount(for width: CGFloat) -> Int {
        max(1, Int((width + columnSpacing) / (minimumPatternTileWidth + columnSpacing)))
    }

    private func moveDraggedOrder(to destination: Int) -> Bool {
        defer {
            draggingOrderIndex = nil
            dropTargetIndex = nil
        }
        guard let source = draggingOrderIndex,
              source != destination,
              model.song.orders.indices.contains(source),
              model.song.orders.indices.contains(destination)
        else { return false }
        model.execute(.moveOrder, payload: .orderMove(MoveOrderPayload(source: source, destination: destination)))
        return true
    }
}

private struct OrderGridTile: View {
    @Environment(\.colorScheme) private var colorScheme

    var orderIndex: Int
    var patternID: Int
    var repeatCount: Int
    var isSelected: Bool
    var isDropTarget: Bool
    var isDragging: Bool
    var select: () -> Void
    var play: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            Text("\(patternID)")
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .center)

            Text(String(format: "%02d", orderIndex))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(positionForeground)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 48)
        .contentShape(RoundedRectangle(cornerRadius: 6))
        .foregroundStyle(isSelected ? Design.Selection.primaryText(colorScheme: colorScheme) : .primary)
        .background(tileBackground)
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(borderColor, lineWidth: isSelected || isDropTarget ? 1.5 : 1)
        }
        .overlay(alignment: .topTrailing) {
            if repeatCount > 1 {
                OrderRepeatBadge(repeatCount: repeatCount, isSelected: isSelected)
                    .padding(3)
            }
        }
        .compositingGroup()
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .opacity(isDragging ? 0.58 : 1)
        .scaleEffect(isDropTarget ? 1.04 : 1)
        .animation(.easeOut(duration: 0.12), value: isDropTarget)
        // See InstrumentLibraryRow: select fires instantly as a simultaneous gesture
        // instead of waiting out the double-click window; a double-click still plays.
        .gesture(TapGesture(count: 2).onEnded(play))
        .simultaneousGesture(TapGesture().onEnded(select))
        .accessibilityLabel(accessibilitySummary)
    }

    private var tileBackground: Color {
        if isSelected {
            return Design.Selection.elementBackground(colorScheme: colorScheme)
        }
        if isDropTarget {
            return Color.accentColor.opacity(0.18)
        }
        return Color(nsColor: .controlBackgroundColor)
    }

    private var borderColor: Color {
        if isSelected {
            return Design.Selection.elementBorder(colorScheme: colorScheme)
        }
        if isDropTarget {
            return Color.accentColor
        }
        return Color(nsColor: .separatorColor).opacity(0.8)
    }

    private var positionForeground: Color {
        isSelected ? Design.Selection.secondaryText(colorScheme: colorScheme) : .secondary
    }

    private var accessibilitySummary: String {
        let position = "Position \(orderIndex), pattern \(patternID)"
        guard repeatCount > 1 else { return position }
        return "\(position), plays \(repeatCount) times"
    }
}

private struct PatternGridTile: View {
    @Environment(\.colorScheme) private var colorScheme

    var pattern: PaulincheCore.Pattern
    var usageCount: Int
    var isSelected: Bool
    var select: () -> Void
    var open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("P\(pattern.id)")
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                Spacer(minLength: 0)
                usageBadge
            }
            Text(pattern.name)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
            Text(AppUnitFormatter.integer(pattern.rows.count, unit: "rows"))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(metaForeground)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 64)
        .contentShape(RoundedRectangle(cornerRadius: 6))
        .foregroundStyle(isSelected ? Design.Selection.primaryText(colorScheme: colorScheme) : .primary)
        .background(tileBackground)
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(borderColor, lineWidth: isSelected ? 1.5 : 1)
        }
        .compositingGroup()
        .clipShape(RoundedRectangle(cornerRadius: 6))
        // Same gesture split as OrderGridTile: select fires instantly, a
        // double-click additionally opens the pattern in the tracker.
        .gesture(TapGesture(count: 2).onEnded(open))
        .simultaneousGesture(TapGesture().onEnded(select))
        .accessibilityLabel(accessibilitySummary)
    }

    @ViewBuilder
    private var usageBadge: some View {
        if usageCount == 0 {
            Text("unused")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.orange)
        } else {
            Text("×\(usageCount)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(metaForeground)
        }
    }

    private var tileBackground: Color {
        isSelected
            ? Design.Selection.elementBackground(colorScheme: colorScheme)
            : Color(nsColor: .controlBackgroundColor)
    }

    private var borderColor: Color {
        isSelected
            ? Design.Selection.elementBorder(colorScheme: colorScheme)
            : Color(nsColor: .separatorColor).opacity(0.8)
    }

    private var metaForeground: Color {
        isSelected ? Design.Selection.secondaryText(colorScheme: colorScheme) : .secondary
    }

    private var accessibilitySummary: String {
        let usage = usageCount == 0
            ? "not used in the arrangement"
            : "used by \(usageCount) \(usageCount == 1 ? "position" : "positions")"
        return "Pattern \(pattern.id), \(pattern.name), \(AppUnitFormatter.integer(pattern.rows.count, unit: "rows")), \(usage)"
    }
}

private struct OrderRepeatBadge: View {
    @Environment(\.colorScheme) private var colorScheme

    var repeatCount: Int
    var isSelected: Bool

    var body: some View {
        Text("×\(repeatCount)")
            .font(.caption2.monospacedDigit().weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, Design.Spacing.xs)
            .padding(.vertical, 1)
            .background(background, in: Capsule())
            .overlay {
                Capsule().stroke(border, lineWidth: 0.75)
            }
            .accessibilityHidden(true)
    }

    private var foreground: Color {
        isSelected ? Design.Selection.primaryText(colorScheme: colorScheme) : Design.Accent.loop
    }

    private var background: Color {
        foreground.opacity(isSelected ? 0.14 : 0.12)
    }

    private var border: Color {
        foreground.opacity(isSelected ? 0.28 : 0.32)
    }
}

private struct SidebarInstrumentsSection: View {
    @Bindable var model: PaulincheAppModel
    @Binding var isAudioDropTargeted: Bool
    @Environment(\.openWindow) private var openWindow
    @State private var isShowingInstrumentCreator = false
    @State private var mixDropTargetIndex: Int?

    var body: some View {
        PaulinchePerformanceDiagnostics.measure("SidebarInstrumentsSection.body") {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SidebarSectionHeader(title: "Instruments")
                Spacer()
                if model.song.soundTarget == .commodoreSID {
                    SIDFactoryInstrumentMenu(add: model.addSIDFactoryInstrument) {
                        Image(systemName: "books.vertical")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(SIDStrings.text("Add a factory SID instrument"))
                }
                Button {
                    model.focusTrackerArea(.instruments)
                    isShowingInstrumentCreator.toggle()
                } label: {
                    Image(systemName: "plus")
                }
                .help("New instrument")
                .popover(isPresented: $isShowingInstrumentCreator, arrowEdge: .bottom) {
                    NewInstrumentPopover(
                        synthTitle: model.song.soundTarget == .commodoreSID ? SIDStrings.text("SID") : "Synth",
                        createSample: {
                            isShowingInstrumentCreator = false
                            model.createSampleInstrument()
                        },
                        createSynth: {
                            isShowingInstrumentCreator = false
                            model.createSynthInstrument()
                        },
                        createFromAU: {
                            isShowingInstrumentCreator = false
                            openWindow(id: PaulincheWindowID.auStudio)
                        }
                    )
                }
            }

            ScrollViewReader { proxy in
                List {
                    ForEach(visibleInstruments, id: \.instrument.id) { item in
                        let dragItemProvider: (() -> NSItemProvider)? = item.instrument.exportableSampleInstrument.map { sample in
                            {
                                // Record the source at drag-start; the drop reads it back.
                                model.draggingInstrumentID = sample.id
                                return sampleInstrumentDragItemProvider(for: sample)
                            }
                        }
                        InstrumentListRow(
                            index: item.index,
                            instrument: item.instrument,
                            sidPreviews: model.sidInstrumentPreviews,
                            sidSettings: model.song.sidSettings,
                            isSelected: model.selectedInstrument == item.index,
                            isPreviewing: model.instrumentPreviewState.isPreviewing(item.instrument.id),
                            isPreviewingLooped: model.instrumentPreviewState.isLooping(item.instrument.id),
                            playheadProgress: model.instrumentPreviewState.playheadProgress(for: item.instrument.id),
                            preview: { looped in
                                model.toggleInstrumentPreview(at: item.index, looped: looped)
                            },
                            select: {
                                model.focusTrackerArea(.instruments)
                                model.execute(.selectInstrument, payload: .integer(item.index))
                            },
                            openEditor: {
                                model.openInstrumentEditor(at: item.index)
                                openWindow(id: PaulincheWindowID.instrumentEditor)
                            },
                            dragItemProvider: dragItemProvider
                        )
                            .id(item.index)
                            .tag(item.index)
                            .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .overlay {
                                if mixDropTargetIndex == item.index {
                                    RoundedRectangle(cornerRadius: Design.Radius.section)
                                        .stroke(Color.accentColor, lineWidth: 2)
                                        .allowsHitTesting(false)
                                }
                            }
                            .dropDestination(for: DraggableInstrument.self) { _, _ in
                                guard let sourceID = model.draggingInstrumentID else { return false }
                                model.draggingInstrumentID = nil
                                model.beginInstrumentMix(sourceInstrumentID: sourceID, ontoInstrumentAt: item.index)
                                return true
                            } isTargeted: { targeted in
                                if targeted {
                                    mixDropTargetIndex = item.index
                                } else if mixDropTargetIndex == item.index {
                                    mixDropTargetIndex = nil
                                }
                            }
                            .contextMenu {
                                Button("Duplicate") { model.duplicateInstrument(at: item.index) }
                                if model.instrumentIsSample(at: item.index) {
                                    Button("Create Scan Wavetable") { model.createScanWavetable(fromSampleAt: item.index) }
                                }
                                Button("Open in Editor") {
                                    model.openInstrumentEditor(at: item.index)
                                    openWindow(id: PaulincheWindowID.instrumentEditor)
                                }
                                Divider()
                                Button("Delete", role: .destructive) {
                                    model.confirmAndDeleteInstrument(at: item.index)
                                }
                            }
                    }
                }
                .listStyle(.plain)
                .onAppear {
                    scrollSelectedInstrumentIntoView(model.selectedInstrument, proxy: proxy, animated: false)
                }
                .onChange(of: model.selectedInstrument) { _, selectedInstrument in
                    scrollSelectedInstrumentIntoView(selectedInstrument, proxy: proxy, animated: true)
                }
                .onChange(of: model.song.instruments.map(\.id)) { _, instrumentIDs in
                    model.sidInstrumentPreviews.keep(only: Set(instrumentIDs))
                }
            }
        }
        .overlay {
            if isAudioDropTargeted {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    }
                    .overlay(alignment: .bottom) {
                        HStack(spacing: 6) {
                            Image(systemName: "waveform.badge.plus")
                            Text("Drop audio to add sample")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 10)
                    }
                    .allowsHitTesting(false)
            }
        }
        .onDrop(
            of: SupportedAudioSampleFile.dropContentTypes,
            isTargeted: $isAudioDropTargeted
        ) { providers in
            // Ignore our own instrument drags (they carry the ref) — dropping an
            // instrument onto empty pane area is a no-op; mixing happens on a row.
            guard !providers.contains(where: {
                $0.hasItemConformingToTypeIdentifier(UTType.paulincheInstrumentRef.identifier)
            }) else { return false }
            return loadDroppedFileURLs(from: providers) { urls in
                guard !urls.isEmpty else {
                    model.statusMessage = "Audio drop failed: file is empty or unreadable"
                    return
                }
                let audioURLs = urls.filter(SupportedAudioSampleFile.isLikelyAudioSample)
                if !audioURLs.isEmpty {
                    routeDroppedAudioFiles(audioURLs)
                } else if let songURL = urls.first(where: { SupportedSongFile.opensSoundLab($0) || SupportedSongFile.kind(for: $0) != nil }) {
                    model.openSupportedSongFile(songURL)
                } else {
                    model.importLibraryFilesAsInstruments(urls)
                }
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            model.focusTrackerArea(.instruments)
        })
        .focusPaneRing(model.focusedTrackerArea == .instruments)
        .sheet(item: $model.pendingInstrumentMix) { mix in
            MixInstrumentPopover(
                target: mix.target,
                source: mix.source,
                previewState: model.instrumentPreviewState,
                prelisten: { instrument, looped in model.prelistenInstrument(instrument, looped: looped) },
                stopPreview: { model.stopInstrumentPreview() },
                create: { model.commitMixedInstrument($0) },
                cancel: { model.cancelInstrumentMix() }
            )
        }
        }
    }

    private var visibleInstruments: [(index: Int, instrument: Instrument)] {
        Array(model.song.instruments.enumerated()).compactMap { index, instrument in
            instrument.isVisibleInInstrumentList ? (index, instrument) : nil
        }
    }

    private func routeDroppedAudioFiles(_ urls: [URL]) {
        let readableAudioURLs = urls.filter(SupportedAudioSampleFile.isImportableAudioSample)
        guard !readableAudioURLs.isEmpty else {
            let filename = urls.first?.lastPathComponent ?? "audio file"
            model.statusMessage = "Audio drop failed: \(filename) is empty or unreadable"
            return
        }

        let longAudioURLs = readableAudioURLs.filter(SupportedAudioSampleFile.shouldOpenSliceEditor)
        let directImportURLs = readableAudioURLs.filter { !longAudioURLs.contains($0) }

        if !longAudioURLs.isEmpty {
            model.queueAudioFilesForSliceEditor(longAudioURLs)
            openWindow(id: PaulincheWindowID.waveformSliceEditor)
        }

        if !directImportURLs.isEmpty {
            model.importAudioFilesAsSampleInstruments(directImportURLs)
        }
    }

    private func scrollSelectedInstrumentIntoView(_ selectedInstrument: Int?, proxy: ScrollViewProxy, animated: Bool) {
        guard let selectedInstrument,
              visibleInstruments.contains(where: { $0.index == selectedInstrument })
        else { return }

        if animated {
            withAnimation(.easeOut(duration: 0.12)) {
                proxy.scrollTo(selectedInstrument, anchor: .center)
            }
        } else {
            proxy.scrollTo(selectedInstrument, anchor: .center)
        }
    }
}

private struct InstrumentListRow: View {
    @Environment(\.colorScheme) private var colorScheme

    var index: Int
    var instrument: Instrument
    var sidPreviews: SIDInstrumentPreviewStore
    var sidSettings: SIDSongSettings
    var isSelected: Bool
    var isPreviewing: Bool
    var isPreviewingLooped: Bool
    var playheadProgress: Double?
    var preview: (Bool) -> Void
    var select: () -> Void
    var openEditor: () -> Void
    var dragItemProvider: (() -> NSItemProvider)?

    var body: some View {
        HStack(spacing: Design.Spacing.xs) {
            RoundedRectangle(cornerRadius: 2)
                .fill(instrument.resolvedColor(at: index).swiftUIVerticalGradient)
                .frame(width: 5)
                .padding(.vertical, 4)
                .allowsHitTesting(false)

            AuditionableWaveformView(
                name: instrument.name,
                title: instrument.name,
                subtitle: String(format: "%02d  %@", index + 1, instrument.previewKindLabel),
                summary: waveformSummary,
                loop: instrument.previewLoop,
                playheadProgress: playheadProgress,
                isSelected: isSelected,
                isPreviewing: isPreviewing,
                isPreviewingLooped: isPreviewingLooped,
                supportsOneShot: instrument.supportsOneShotPreview,
                supportsLooped: instrument.supportsLoopedPreview,
                preview: preview
            )
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            // Selection/open taps live on a background layer behind the row's controls so the
            // preview buttons keep receiving their own clicks. On macOS 26 a parent `.gesture`
            // over the whole content shape swallows child Button taps (every click became a
            // row select); a background gesture only catches clicks that miss the controls.
            .background {
                RoundedRectangle(cornerRadius: Design.Radius.section)
                    .fill(selectionBackground)
                    .contentShape(Rectangle())
                    // Select fires immediately as a simultaneous gesture — `.exclusively(before:)`
                    // would hold selection until the system double-click interval elapsed (~1s).
                    // Double-click still opens the editor.
                    .gesture(TapGesture(count: 2).onEnded(openEditor))
                    .simultaneousGesture(TapGesture().onEnded(select))
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Design.Radius.section)
                        .stroke(Design.Selection.elementBorder(colorScheme: colorScheme), lineWidth: 1)
                }
            }
        }
        .modifier(OptionalDragModifier(itemProvider: dragItemProvider))
        .task(id: sidPreviewRequest) {
            guard let sidPreviewRequest else { return }
            await sidPreviews.update(sidPreviewRequest)
        }
    }

    private var selectionBackground: Color {
        isSelected ? Design.Selection.elementBackground(colorScheme: colorScheme) : .clear
    }

    private var sidPreviewRequest: SIDInstrumentPreviewStore.Request? {
        guard case let .sid(sid) = instrument else { return nil }
        return SIDInstrumentPreviewStore.Request(instrument: sid, settings: sidSettings)
    }

    private var waveformSummary: WaveformSummary {
        guard case let .sid(sid) = instrument else { return instrument.previewWaveformSummary }
        return sidPreviews.summary(forInstrument: sid.id) ?? instrument.previewWaveformSummary
    }
}

private struct OptionalDragModifier: ViewModifier {
    var itemProvider: (() -> NSItemProvider)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let itemProvider {
            content.onDrag(itemProvider)
        } else {
            content
        }
    }
}

private struct NewInstrumentPopover: View {
    var synthTitle: String
    var createSample: () -> Void
    var createSynth: () -> Void
    var createFromAU: () -> Void

    var body: some View {
        return HStack(spacing: 10) {
            NewInstrumentButton(
                title: "Sample",
                systemImage: "waveform",
                action: createSample
            )
            NewInstrumentButton(
                title: synthTitle,
                systemImage: "slider.horizontal.3",
                action: createSynth
            )
            NewInstrumentButton(
                title: "AU",
                systemImage: "pianokeys",
                action: createFromAU
            )
        }
        .padding(12)
        .frame(width: 330)
    }
}

private struct NewInstrumentButton: View {
    var title: String
    var systemImage: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 30, height: 26)
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }
}

struct InstrumentPreviewButton: View {
    @Environment(\.colorScheme) private var colorScheme

    var systemImage: String
    var isSelected: Bool
    var isActive: Bool
    var isEnabled: Bool
    var help: String
    var accessibilityLabel: String
    var buttonSize = CGSize(width: 24, height: 20)
    var iconSize: CGFloat = 11
    var progress: Double? = nil
    var action: () -> Void

    var body: some View {
        Button {
            guard isEnabled else { return }
            action()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(backgroundColor)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(borderColor, lineWidth: 1)
                    )

                if let clampedProgress {
                    Circle()
                        .stroke(progressTrackColor, lineWidth: 1)
                        .frame(width: 16, height: 16)
                    Circle()
                        .trim(from: 0, to: clampedProgress)
                        .stroke(progressColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 16, height: 16)
                }

                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .frame(width: max(16, iconSize + 5), height: max(16, iconSize + 5))
            }
            .frame(width: buttonSize.width, height: buttonSize.height)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(accessibilityLabel)
    }

    private var clampedProgress: Double? {
        guard let progress, progress.isFinite else { return nil }
        return min(1, max(0, progress))
    }

    private var progressColor: Color {
        if isSelected {
            return selectedIconColor.opacity(colorScheme == .dark ? 0.92 : 0.82)
        }
        return Color.accentColor.opacity(0.88)
    }

    private var progressTrackColor: Color {
        if isSelected {
            return selectedIconColor.opacity(colorScheme == .dark ? 0.22 : 0.18)
        }
        return Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.14)
    }

    private var iconColor: Color {
        if !isEnabled {
            return isSelected ? selectedIconColor.opacity(0.48) : .secondary.opacity(0.58)
        }
        if isActive {
            return isSelected ? selectedIconColor : .accentColor
        }
        return isSelected ? selectedIconColor.opacity(colorScheme == .dark ? 0.92 : 0.86) : .primary
    }

    private var backgroundColor: Color {
        if !isEnabled {
            return isSelected ? selectedControlFill.opacity(0.36) : Color(nsColor: .controlBackgroundColor).opacity(0.75)
        }
        if isActive {
            return isSelected ? selectedControlFill.opacity(0.54) : Color.accentColor.opacity(0.16)
        }
        return isSelected ? selectedControlFill.opacity(0.32) : Color(nsColor: .controlBackgroundColor)
    }

    private var borderColor: Color {
        if !isEnabled {
            return isSelected ? selectedControlBorder.opacity(0.35) : Color(nsColor: .separatorColor).opacity(0.55)
        }
        if isActive {
            return isSelected ? selectedControlBorder.opacity(0.78) : Color.accentColor.opacity(0.68)
        }
        return isSelected ? selectedControlBorder.opacity(0.46) : Color(nsColor: .separatorColor).opacity(0.75)
    }

    private var selectedIconColor: Color {
        colorScheme == .dark ? .white : .accentColor
    }

    private var selectedControlFill: Color {
        colorScheme == .dark ? .white : .accentColor
    }

    private var selectedControlBorder: Color {
        colorScheme == .dark ? .white : .accentColor
    }
}

extension UTType {
    /// In-process drag payload identifying which instrument is being dragged, so a
    /// drop onto another instrument row can open the mix sheet.
    static let paulincheInstrumentRef = UTType(exportedAs: "media.vanille.paulinche.instrument-ref")
}

/// Drop-side decoder for the instrument mix drop. `.dropDestination(for:)` is used
/// (instead of `.onDrop`, which a `List` swallows) to read which instrument was dragged.
/// The matching drag payload is registered by `sampleInstrumentDragItemProvider`.
struct DraggableInstrument: Transferable {
    var id: UUID

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: .paulincheInstrumentRef) { value in
            Data(value.id.uuidString.utf8)
        } importing: { data in
            DraggableInstrument(id: UUID(uuidString: String(decoding: data, as: UTF8.self)) ?? UUID())
        }
    }
}

private func sampleInstrumentDragItemProvider(for sample: SampleInstrument) -> NSItemProvider {
    let provider = NSItemProvider()
    provider.suggestedName = sample.exportSuggestedName
    provider.registerFileRepresentation(
        forTypeIdentifier: SupportedAudioSampleFile.wavContentType.identifier,
        fileOptions: [],
        visibility: .all
    ) { completion in
        let progress = Progress(totalUnitCount: 1)
        do {
            let exportURL = try temporaryInstrumentExportURL(filename: sample.exportFilename)
            try WAVExporter.writeSampleInstrumentWAV(sample, to: exportURL)
            progress.completedUnitCount = 1
            completion(exportURL, false, nil)
        } catch {
            progress.cancel()
            completion(nil, false, error)
        }
        return progress
    }
    // Own-process id for the mix drop; the WAV representation above still serves
    // drags to Finder / other apps.
    provider.registerDataRepresentation(
        forTypeIdentifier: UTType.paulincheInstrumentRef.identifier,
        visibility: .ownProcess
    ) { completion in
        completion(Data(sample.id.uuidString.utf8), nil)
        return nil
    }
    return provider
}

private func temporaryInstrumentExportURL(filename: String) throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("PaulincheInstrumentExport-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory.appendingPathComponent(filename)
}

private extension Instrument {
    var exportableSampleInstrument: SampleInstrument? {
        switch self {
            case let .sample(sample) where !sample.frames.isEmpty:
                sample
            case .sample, .wavetable, .sid:
                nil
        }
    }

    var previewKindLabel: String {
        switch self {
            case let .sample(sample):
                sample.frames.isEmpty ? "empty sample" : AppUnitFormatter.integer(sample.metadata.frameCount, unit: "frames")
            case let .wavetable(wavetable):
                "\(wavetable.frameCount)x\(wavetable.frameSize) wavetable"
            case let .sid(sid):
                SIDInstrumentSummary.label(for: sid)
        }
    }

    var previewFrames: [Float] {
        switch self {
            case let .sample(sample):
                sample.frames
            case let .wavetable(wavetable):
                wavetable.frames
            case .sid:
                []
        }
    }

    var previewWaveformSummary: WaveformSummary {
        switch self {
            case let .sample(sample):
                sample.waveformSummary
            case let .wavetable(wavetable):
                WaveformSummary(frames: wavetable.frames)
            case .sid:
                WaveformSummary(frames: [])
        }
    }

    var previewLoop: SampleLoop? {
        switch self {
            case let .sample(sample):
                sample.loop
            case .wavetable, .sid:
                nil
        }
    }

    var supportsLoopedPreview: Bool {
        switch self {
            case let .sample(sample):
                sample.loop != nil
            case .wavetable:
                true
            case .sid:
                false
        }
    }

    var supportsOneShotPreview: Bool {
        switch self {
            case let .sample(sample):
                !sample.frames.isEmpty
            case .wavetable:
                true
            case let .sid(sid):
                // A voice that never opens the gate makes no sound of its own.
                sid.sequence.opensGate
        }
    }
}

private extension SampleInstrument {
    var exportSuggestedName: String {
        let filename = exportFilename
        guard filename.lowercased().hasSuffix(".wav") else { return filename }
        return String(filename.dropLast(4))
    }

    var exportFilename: String {
        let cleaned = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let baseName = cleaned.isEmpty ? "Instrument" : cleaned
        if baseName.lowercased().hasSuffix(".wav") {
            return baseName
        }
        return "\(baseName).wav"
    }
}

private struct SidebarSectionHeader: View {
    var title: String

    var body: some View {
        Text(title.uppercased())
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 2)
    }
}

private struct InspectorView: View {
    @Bindable var model: PaulincheAppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Spacing.xl) {
                InspectorSection(title: "Project") {
                    LabeledContent("Title") {
                        TextField("Untitled", text: Binding(
                            get: { model.song.title },
                            set: { model.renameSong(to: $0) }
                        ))
                        .textFieldStyle(.roundedBorder)
                    }
                }

                Divider()

                // Row/Channel/Field/Tempo/Speed already live in the transport bar's
                // SongPositionSummary — only the non-duplicated context lands here.
                InspectorSection(title: "Selection") {
                    InspectorRow(title: "Position", value: "\(model.cursor.order)")
                    InspectorRow(title: "Instrument", value: selectedInstrumentName)
                }

                Divider()

                InspectorSection(title: "Arrangement") {
                    OrderInspectorSection(model: model)
                }

                Divider()

                InspectorSection(title: "Pattern") {
                    PatternInspectorSection(model: model)
                }

                Divider()

                InspectorSection(title: "Editing") {
                    InspectorRow(title: "Step", value: "\(model.stepSize)")
                    InspectorRow(title: "Mode", value: model.playback.isRecording ? "Record" : "Edit")
                }
            }
            .padding(Design.Spacing.lg)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var selectedInstrumentName: String {
        guard let selected = model.selectedInstrument,
              model.song.instruments.indices.contains(selected)
        else { return "--" }
        return model.song.instruments[selected].name
    }
}

private struct InspectorSection<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.sm) {
            Text(title.uppercased())
                .font(.caption)
                .foregroundStyle(.secondary)
            content
        }
    }
}

private struct InspectorRow: View {
    var title: String
    var value: String

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
        }
    }
}

private struct TargetLabReportPopover: View {
    @Bindable var model: PaulincheAppModel

    private var report: TargetLabReport? {
        model.targetLabReport
    }

    private var package: CompiledOCSPackage? {
        model.targetLabPackage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.lg) {
            TargetLabAssistantHeader(model: model)

            Divider()

            switch model.targetLabAssistantPage {
                case .check:
                    TargetLabCheckPage(model: model)
                case .findings:
                    TargetLabFindingsPage(model: model, report: report)
                case .compile:
                    TargetLabCompilePage(model: model, report: report, package: package)
                case .export:
                    TargetLabExportPage(model: model, package: package)
            }
        }
        .frame(width: 460, alignment: .leading)
        .padding(Design.Spacing.lg)
    }
}

private struct TargetLabAssistantHeader: View {
    @Bindable var model: PaulincheAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.md) {
            HStack {
                Text("OCS Target Assistant")
                    .font(.headline)
                Spacer()
                Text("\(currentIndex + 1) / \(TargetLabAssistantPage.allCases.count)")
                    .font(Design.Typography.valueCompact)
                    .foregroundStyle(.secondary)
            }

            Text("Prepare a copy of this song for an OCS Amiga target. Checks, auto-fixes, and exports never rewrite the original project.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TargetLabStepRail(model: model)
        }
    }

    private var currentIndex: Int {
        TargetLabAssistantPage.allCases.firstIndex(of: model.targetLabAssistantPage) ?? 0
    }
}

private struct TargetLabStepRail: View {
    @Bindable var model: PaulincheAppModel

    var body: some View {
        HStack(spacing: Design.Spacing.xs) {
            ForEach(Array(TargetLabAssistantPage.allCases.enumerated()), id: \.element) { index, page in
                Button {
                    model.targetLabAssistantPage = page
                } label: {
                    HStack(spacing: Design.Spacing.xs) {
                        Text("\(index + 1)")
                            .font(Design.Typography.valueCompact)
                        Text(page.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Design.Spacing.sm)
                    .padding(.horizontal, Design.Spacing.xs)
                    .foregroundStyle(foreground(for: page))
                    .background(background(for: page), in: RoundedRectangle(cornerRadius: Design.Radius.section))
                    .overlay {
                        RoundedRectangle(cornerRadius: Design.Radius.section)
                            .stroke(border(for: page), lineWidth: 1)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!isAvailable(page))
                .help(help(for: page))
            }
        }
    }

    private func isAvailable(_ page: TargetLabAssistantPage) -> Bool {
        switch page {
            case .check:
                true
            case .findings:
                model.targetLabReport?.profile.id == model.selectedTargetLabProfile.id
            case .compile:
                model.canCompileOCSPackage
            case .export:
                model.targetLabPackage?.profile.id == model.selectedTargetLabProfile.id
        }
    }

    private func foreground(for page: TargetLabAssistantPage) -> Color {
        if model.targetLabAssistantPage == page {
            return .white
        }
        return isAvailable(page) ? .primary : .secondary.opacity(0.55)
    }

    private func background(for page: TargetLabAssistantPage) -> Color {
        if model.targetLabAssistantPage == page {
            return .accentColor
        }
        return isAvailable(page) ? Color(nsColor: .controlBackgroundColor) : Color(nsColor: .controlBackgroundColor).opacity(0.45)
    }

    private func border(for page: TargetLabAssistantPage) -> Color {
        model.targetLabAssistantPage == page ? .accentColor : Color(nsColor: .separatorColor).opacity(0.65)
    }

    private func help(for page: TargetLabAssistantPage) -> String {
        if isAvailable(page) {
            return page.title
        }
        switch page {
            case .check:
                return page.title
            case .findings:
                return "Run a target check first."
            case .compile:
                return "Run a target check first."
            case .export:
                return "Compile an OCS package first."
        }
    }
}

private struct TargetLabCheckPage: View {
    @Bindable var model: PaulincheAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.md) {
            TargetLabPageIntro(
                title: "Check Target Fit",
                text: "Analyze the current song against a concrete Amiga profile. This step estimates Chip RAM, player budget, sample playback rates, and synth modes."
            )

            Picker("Profile", selection: Binding(
                get: { model.targetLabProfileID },
                set: { model.setTargetLabProfile(id: $0) }
            )) {
                ForEach(TargetProfile.standardProfiles) { profile in
                    Text(profile.title)
                        .tag(profile.id)
                }
            }
            .pickerStyle(.menu)

            Button {
                model.runTargetLabCheck()
            } label: {
                Label("Run Target Check", systemImage: "checkmark.seal")
            }
            .buttonStyle(.borderedProminent)

            if let report = model.targetLabReport {
                HStack(spacing: 10) {
                    TargetLabStatusBadge(status: report.status)
                    Text(report.profile.title)
                        .font(Design.Typography.valueCompact)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Run a target check before compiling or exporting.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct TargetLabFindingsPage: View {
    @Bindable var model: PaulincheAppModel
    var report: TargetLabReport?

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.md) {
            if let report {
                TargetLabPageIntro(
                    title: "Review Findings",
                    text: "Warnings are still exportable; hard failures need either auto-fix support or a manual change before an OCS package can be used."
                )

                TargetLabReportMetrics(report: report)

                Divider()

                if report.findings.isEmpty {
                    Text("No target findings.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(report.findings.prefix(8).enumerated()), id: \.offset) { _, finding in
                        TargetLabFindingRow(finding: finding)
                    }
                }

                Button {
                    model.targetLabAssistantPage = .compile
                } label: {
                    Label("Continue to Compile", systemImage: "arrow.right")
                }
                .buttonStyle(.borderedProminent)
            } else {
                Text("No target check has run yet.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct TargetLabCompilePage: View {
    @Bindable var model: PaulincheAppModel
    var report: TargetLabReport?
    var package: CompiledOCSPackage?

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.md) {
            if let report {
                TargetLabPageIntro(
                    title: "Build Target Copy",
                    text: "Compile uses a temporary target copy. Safe auto-fixes such as resampling are applied only to exported assets, not to the editor project."
                )

                TargetLabReportMetrics(report: report)

                Button {
                    model.compileOCSPackage()
                } label: {
                    Label(package == nil ? "Auto-Fix & Compile OCS Package" : "Rebuild OCS Package", systemImage: "shippingbox")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canCompileOCSPackage)

                if !model.canCompileOCSPackage {
                    Text(compileHint(for: report))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !model.targetLabAutoFixes.isEmpty {
                    TargetLabAutoFixSummary(fixes: model.targetLabAutoFixes)
                }

                if package == nil, !model.targetLabAutoFixes.isEmpty {
                    Text("Auto-fix ran, but hard target findings remain.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Run a target check before compiling.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func compileHint(for report: TargetLabReport) -> String {
        if report.profile.id != model.selectedTargetLabProfile.id {
            return "Run the target check again for the selected profile before compiling."
        }
        return "Run the target check before compiling."
    }
}

private struct TargetLabExportPage: View {
    @Bindable var model: PaulincheAppModel
    var package: CompiledOCSPackage?

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.md) {
            if let package {
                TargetLabPageIntro(
                    title: "Export Test Project",
                    text: "Write a complete OCS test project with compiled data, 68000 player scaffold, build files, and an emulator launch script."
                )
                TargetLabPackageSummary(package: package)
                VStack(alignment: .leading, spacing: Design.Spacing.xs) {
                    Picker("Display", selection: $model.targetLabDisplayMode) {
                        ForEach(OCSDisplayMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("OCS test project display")
                    Text(model.targetLabDisplayMode.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    model.exportOCSTestProjectWithPanel()
                } label: {
                    Label("Export OCS Test Project...", systemImage: "desktopcomputer")
                }
                .buttonStyle(.borderedProminent)
                HStack(spacing: Design.Spacing.sm) {
                    Button {
                        model.exportOCSTestProjectWithPanel(opensEmulator: true)
                    } label: {
                        Label("Export & Open in FS-UAE...", systemImage: "play.display")
                    }
                    .buttonStyle(.bordered)
                    Button {
                        model.openLastOCSTestProjectInEmulator()
                    } label: {
                        Label("Open Last Export", systemImage: "play")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.lastOCSTestProjectURL == nil)
                }
                Button {
                    model.exportOCSPackageWithPanel()
                } label: {
                    Label("Export Package Only...", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
            } else {
                Text("Compile an OCS package before exporting.")
                    .foregroundStyle(.secondary)
                Button {
                    model.targetLabAssistantPage = .compile
                } label: {
                    Label("Back to Compile", systemImage: "arrow.left")
                }
            }
        }
    }
}

private struct TargetLabPageIntro: View {
    var title: String
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.xs) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct TargetLabReportMetrics: View {
    var report: TargetLabReport

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.md) {
            HStack(spacing: Design.Spacing.sm) {
                TargetLabStatusBadge(status: report.status)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last Check")
                        .font(.subheadline.weight(.semibold))
                    Text(report.profile.title)
                        .font(Design.Typography.valueCompact)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    Text("CPU")
                        .foregroundStyle(.secondary)
                    Text("\(AppUnitFormatter.decimal(report.cpu.worstRasterLines, fractionDigits: 1, unit: "raster lines")) / \(AppUnitFormatter.decimal(report.cpu.budgetRasterLines, fractionDigits: 1, unit: "raster lines"))")
                        .font(Design.Typography.value)
                }
                GridRow {
                    Text("Chip RAM")
                        .foregroundStyle(.secondary)
                    Text("\(formatBytes(report.memory.usedBytes)) / \(formatBytes(report.memory.availableBytes))")
                        .font(Design.Typography.value)
                }
                GridRow {
                    Text("Samples")
                        .foregroundStyle(.secondary)
                    Text(formatBytes(report.memory.sampleBytes))
                        .font(Design.Typography.value)
                }
                GridRow {
                    Text("Findings")
                        .foregroundStyle(.secondary)
                    Text("\(report.findings.count)")
                        .font(Design.Typography.value)
                }
            }
        }
        .padding(Design.Spacing.md)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: Design.Radius.panel))
    }

    private func formatBytes(_ bytes: Int) -> String {
        if bytes >= 1_024 * 1_024 {
            return AppUnitFormatter.decimal(Double(bytes) / Double(1_024 * 1_024), fractionDigits: 1, unit: "MB")
        }
        return AppUnitFormatter.decimal(Double(bytes) / 1_024.0, fractionDigits: 0, unit: "KB")
    }
}

private struct TargetLabFindingRow: View {
    var finding: TargetFinding

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(finding.severity.rawValue.uppercased())
                    .font(.caption.monospaced())
                    .foregroundStyle(finding.severity.color)
                    .frame(width: 58, alignment: .leading)
                Text(localized(shortSubject))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(localized(finding.subject))
                Spacer()
            }
            Text(localized(displayMessage))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let suggestion = finding.suggestion {
                Text(localized(suggestion))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var shortSubject: String {
        shortenedTargetLabName(finding.subject)
    }

    private var displayMessage: String {
        compactTargetFindingMessage(finding.message)
    }

    private func localized(_ text: String) -> String {
        NSLocalizedString(text, tableName: "Target", bundle: .module, comment: "")
    }
}

private struct TargetLabAutoFixSummary: View {
    var fixes: [CompiledOCSAutoFix]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Auto-Fix")
                .font(.subheadline.weight(.semibold))

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                ForEach(Array(fixes.prefix(4).enumerated()), id: \.offset) { _, fix in
                    GridRow {
                        Text("\(fix.sourceInstrumentIndex + 1)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text(shortenedTargetLabName(fix.name))
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(fix.name)
                        Text("\(formatHertz(fix.sourceSampleRate)) -> \(formatHertz(fix.targetSampleRate))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text(frameCountLabel(fix))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if fixes.count > 4 {
                Text("+\(fixes.count - 4) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }

    private func formatHertz(_ hertz: Double) -> String {
        AppUnitFormatter.decimal(hertz / 1_000.0, fractionDigits: 1, unit: "kHz")
    }

    private func frameCountLabel(_ fix: CompiledOCSAutoFix) -> String {
        switch fix.kind {
            case .resampledSample:
                "\(fix.sourceFrameCount) → \(AppUnitFormatter.integer(fix.targetFrameCount, unit: "frames"))"
            case .reducedWavetableFrameSize:
                "\(fix.sourceFrameCount) → \(AppUnitFormatter.integer(fix.targetFrameCount, unit: "samples/cycle"))"
        }
    }
}

private func shortenedTargetLabName(_ name: String) -> String {
    let dropPrefix = "PaulincheDrop-"
    var shortened = name
    if let firstSpace = shortened.firstIndex(of: " ") {
        let prefix = shortened[..<firstSpace]
        let suffix = shortened[shortened.index(after: firstSpace)...]
        if Int(prefix) != nil {
            shortened = String(suffix)
        }
    }
    if shortened.hasPrefix(dropPrefix) {
        shortened.removeFirst(dropPrefix.count)
    }
    if shortened.count <= 34 {
        return shortened
    }
    let head = shortened.prefix(15)
    let tail = shortened.suffix(13)
    return "\(head)...\(tail)"
}

private func compactTargetFindingMessage(_ message: String) -> String {
    guard let reachesRange = message.range(of: " reaches ") else {
        return message
    }
    let detail = message[reachesRange.upperBound...]
    return "Peak \(detail)"
}

private struct TargetLabPackageSummary: View {
    var package: CompiledOCSPackage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Compiled Package")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(package.profile.title)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                GridRow {
                    Text("Instruments").foregroundStyle(.secondary)
                    Text("\(package.instruments.count)")
                        .font(.system(.body, design: .monospaced))
                }
                GridRow {
                    Text("Sample assets").foregroundStyle(.secondary)
                    Text("\(package.sampleAssets.count)")
                        .font(.system(.body, design: .monospaced))
                }
                GridRow {
                    Text("Rows").foregroundStyle(.secondary)
                    Text("\(package.eventStats.rowCount)")
                        .font(.system(.body, design: .monospaced))
                }
                GridRow {
                    Text("Notes").foregroundStyle(.secondary)
                    Text("\(package.eventStats.noteTriggerCount)")
                        .font(.system(.body, design: .monospaced))
                }
                GridRow {
                    Text("Effects").foregroundStyle(.secondary)
                    Text("\(package.eventStats.effectCommandCount)")
                        .font(.system(.body, design: .monospaced))
                }
                GridRow {
                    Text("Bake slots").foregroundStyle(.secondary)
                    Text("\(package.eventStats.bakeRequiredInstrumentCount + package.eventStats.hostBakedOnlyInstrumentCount)")
                        .font(.system(.body, design: .monospaced))
                }
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct TargetLabStatusBadge: View {
    var status: TargetStatus

    var body: some View {
        Text(label)
            .font(.caption.monospaced())
            .foregroundStyle(status.color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(status.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
    }

    private var label: String {
        switch status {
            case .ok: "OCS OK"
            case .warning: "OCS WARN"
            case .fail: "OCS FAIL"
        }
    }
}

private struct InspectorTimedInputRow: View {
    var title: String
    var summary: String

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(parts.action)
                .frame(minWidth: 0, alignment: .leading)
                .truncationMode(.tail)
            Text(parts.timestamp)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
        }
        .font(.system(.body, design: .monospaced))
        .lineLimit(1)
    }

    private var parts: (timestamp: String, action: String) {
        guard let separator = summary.firstIndex(of: " ") else {
            return ("", summary)
        }
        return (
            String(summary[..<separator]),
            String(summary[summary.index(after: separator)...])
        )
    }
}

private struct StatusBar: View {
    @Bindable var model: PaulincheAppModel

    var body: some View {
        HStack {
            Text(model.statusMessage)
            if model.isStartingPlayback {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 24)
            }
            Spacer()
            CompleteControlConnectionBadge(
                state: model.controlSurfaceConnectionState,
                fleet: model.controlSurfaceFleet
            )
            Text("Oct \(model.editOctave)")
                .monospacedDigit()
            Text(playbackStatus)
            Text(model.playback.isRecording ? "Recording" : "Edit")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var playbackStatus: String {
        if model.isCountingIn { return "Count-in" }
        if model.playback.isPlaying { return "Playing" }
        if model.playback.isPaused { return "Paused" }
        return "Stopped"
    }
}

private extension TargetStatus {
    var color: Color {
        switch self {
            case .ok: .green
            case .warning: .orange
            case .fail: .red
        }
    }
}

private extension TargetFindingSeverity {
    var color: Color {
        switch self {
            case .info: .secondary
            case .warning: .orange
            case .error: .red
        }
    }
}

private struct CompleteControlConnectionBadge: View {
    var state: ControlSurfaceConnectionState
    /// Non-nil in dual-surface operation: one dot per device plus a fleet
    /// count, because a single capability-merged device line would misstate
    /// what is actually connected.
    var fleet: CompositeControlSurfacePort.FleetState?

    var body: some View {
        if let fleet, fleet.entries.count > 1 {
            HStack(spacing: 5) {
                ForEach(fleet.entries, id: \.id) { entry in
                    Circle()
                        .fill(Self.color(for: entry.state))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
                Text(fleetLabel(fleet))
            }
            .help(fleetDetail(fleet))
            .accessibilityLabel(fleetDetail(fleet))
        } else {
            HStack(spacing: 5) {
                Circle()
                    .fill(Self.color(for: state))
                    .frame(width: 7, height: 7)
                Text(label)
            }
            .help(state.detail)
            .accessibilityLabel(state.title)
        }
    }

    private func fleetLabel(_ fleet: CompositeControlSurfacePort.FleetState) -> String {
        let connected = fleet.connectedCount
        if connected == fleet.entries.count {
            return "\(connected) surfaces online"
        }
        return "\(connected) of \(fleet.entries.count) surfaces online"
    }

    private func fleetDetail(_ fleet: CompositeControlSurfacePort.FleetState) -> String {
        fleet.entries
            .map { "\($0.id.rawValue.uppercased()): \($0.state.detail)" }
            .joined(separator: "\n")
    }

    private var label: String {
        switch state {
            case .stopped:
                "CompleteControl off"
            case .connecting:
                "CompleteControl connecting"
            case let .connected(device):
                "\(device.name) online"
            case .hardwareOffline:
                "CompleteControl hardware off"
            case .retrying:
                "CompleteControl retrying"
        }
    }

    private static func color(for state: ControlSurfaceConnectionState) -> Color {
        switch state {
            case .stopped:
                .secondary
            case .connecting:
                .yellow
            case .connected:
                .green
            case .hardwareOffline:
                .blue
            case .retrying:
                .orange
        }
    }
}
