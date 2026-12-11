import AppKit
import PaulincheControl
import PaulincheCore
import PaulincheIO
import SwiftUI
#if HAS_COMPLETECONTROL
import PaulincheCompleteControlAdapter
#endif

@main
struct PaulincheApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @AppStorage("Paulinche.Appearance.theme") private var appearanceRawValue = AppAppearance.system.rawValue
    @State private var model = PaulincheAppModel()
#if HAS_COMPLETECONTROL
    @State private var completeControlAdapter: CompleteControlSurfaceAdapter?
    @State private var maschineControlAdapter: CompleteControlSurfaceAdapter?
    @State private var controlSurfacePort: PaulincheControlSurfacePort?
#endif
    @State private var launchAutomationStarted = false
    @State private var autoloadAttempted = false
    @State private var openedFileDuringLaunch = false
    @State private var trackerKeyboardMonitor: Any?

    var body: some Scene {
        Window(visibleApplicationName, id: "main") {
            ContentView(model: model)
                .frame(minWidth: 980, minHeight: 620)
                .navigationTitle(model.windowTitle)
                .paulincheWindowPersistence(
                    identifier: "main",
                    title: model.windowTitle,
                    isDocumentEdited: model.isDocumentEdited,
                    onWindowShouldClose: { model.closeProject() }
                )
                .task {
                    installOpenFileHandler()
                    autoloadLastSongIfNeeded()
                    startCompleteControlIfNeeded()
                    startLaunchAutomationIfNeeded()
                    installTrackerKeyboardMonitorIfNeeded()
                    model.installInstrumentEditorFocusTrackingIfNeeded()
                    model.startSurfaceProjectionBridgeIfNeeded()
                }
                .onDisappear {
                    removeTrackerKeyboardMonitor()
                }
                .preferredColorScheme(selectedAppearance.colorScheme)
        }
        .defaultSize(width: 1280, height: 820)
        .defaultPosition(.center)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.expanded)

        Window("Song Settings", id: PaulincheWindowID.songSettings) {
            SongSettingsView(model: model)
                .disabled(model.isImportingModule)
                .paulincheWindowPersistence(identifier: PaulincheWindowID.songSettings, title: "Song Settings")
                .preferredColorScheme(selectedAppearance.colorScheme)
        }
        .defaultSize(width: 560, height: 520)
        .defaultPosition(.center)
        .windowStyle(.titleBar)
        .windowResizability(.contentSize)

        Window("Instrument Editor", id: PaulincheWindowID.instrumentEditor) {
            InstrumentEditorView(model: model)
                .disabled(model.isImportingModule)
                .frame(minWidth: 760, minHeight: 620)
                .paulincheWindowPersistence(identifier: PaulincheWindowID.instrumentEditor, title: "Instrument Editor")
                .preferredColorScheme(selectedAppearance.colorScheme)
        }
        .defaultSize(width: 980, height: 740)
        .defaultPosition(.center)
        .windowStyle(.titleBar)

        Window("AU Studio", id: PaulincheWindowID.auStudio) {
            AUStudioView(model: model)
                .disabled(model.isImportingModule)
                .paulincheWindowPersistence(identifier: PaulincheWindowID.auStudio, title: "AU Studio")
                .preferredColorScheme(selectedAppearance.colorScheme)
        }
        .defaultSize(width: 880, height: 620)
        .defaultPosition(.center)
        .windowStyle(.titleBar)

        Window("Audio Slice Editor", id: PaulincheWindowID.waveformSliceEditor) {
            WaveformSliceEditorView(model: model)
                .disabled(model.isImportingModule)
                .frame(minWidth: 980, minHeight: 680)
                .paulincheWindowPersistence(identifier: PaulincheWindowID.waveformSliceEditor, title: "Audio Slice Editor")
                .preferredColorScheme(selectedAppearance.colorScheme)
        }
        .defaultSize(width: 1180, height: 760)
        .defaultPosition(.center)
        .windowStyle(.titleBar)

        Window(VideoStrings.text("Reference Video"), id: PaulincheWindowID.referenceVideo) {
            ReferenceVideoView(model: model)
                .disabled(model.isImportingModule)
                .paulincheWindowPersistence(identifier: PaulincheWindowID.referenceVideo, title: VideoStrings.text("Reference Video"))
                .preferredColorScheme(selectedAppearance.colorScheme)
        }
        .defaultSize(width: 800, height: 760)
        .defaultPosition(.center)
        .windowStyle(.titleBar)

        Window(SIDStrings.text("SID Sound Lab"), id: PaulincheWindowID.sidSoundLab) {
            SIDSoundLabView(model: model)
                .frame(minWidth: 780, minHeight: 520)
                .paulincheWindowPersistence(identifier: PaulincheWindowID.sidSoundLab, title: SIDStrings.text("SID Sound Lab"))
                .preferredColorScheme(selectedAppearance.colorScheme)
        }
        .defaultSize(width: 920, height: 760)
        .defaultPosition(.center)
        .windowStyle(.titleBar)

        Window("Keyboard Shortcuts", id: PaulincheWindowID.keyboardShortcuts) {
            KeyboardShortcutsView()
                .paulincheWindowPersistence(identifier: PaulincheWindowID.keyboardShortcuts, title: "Keyboard Shortcuts")
                .preferredColorScheme(selectedAppearance.colorScheme)
        }
        .defaultSize(width: 920, height: 680)
        .defaultPosition(.center)
        .windowStyle(.titleBar)

        Window("\(visibleApplicationShortName) Help", id: PaulincheWindowID.help) {
            HelpView()
                .preferredColorScheme(selectedAppearance.colorScheme)
        }
        .defaultSize(width: 880, height: 620)
        .defaultPosition(.center)
        .windowStyle(.titleBar)

        .commands {
            // CommandsBuilder takes at most ten top-level children, so the
            // standard-menu replacements share one transparent Group.
            Group {
                CommandGroup(replacing: .help) {
                    Button(String(localized: "What's New", table: "WhatsNew", bundle: .module)) {
                        presentMainWindow()
                        model.isShowingWhatsNew = true
                    }
                    .disabled(model.isImportingModule)
                    Divider()

                    Button("Keyboard Shortcuts") {
                        openWindow(id: PaulincheWindowID.keyboardShortcuts)
                    }
                    .keyboardShortcut("/", modifiers: .command)

                    Button("\(visibleApplicationShortName) Help") {
                        openWindow(id: PaulincheWindowID.help)
                    }
                    .keyboardShortcut("?", modifiers: .command)
                }

                CommandGroup(replacing: .appInfo) {
                    Button("About \(visibleApplicationName)") {
                        model.isShowingAbout = true
                    }
                }

                CommandGroup(replacing: .newItem) {
                    Button(FileMenuStrings.text("New AMIGA Song")) {
                        presentMainWindow()
                        model.newProject()
                    }
                    .keyboardShortcut("n", modifiers: .command)

                    Button(SIDStrings.text("New C64 Song")) {
                        presentMainWindow()
                        model.newSIDProject()
                    }
                    .keyboardShortcut("n", modifiers: [.command, .shift])

                    DemoSongMenu { demo in
                        presentMainWindow()
                        model.openDemoProject(demo)
                    }

                    Button("Generate Synth Engine Demo Song") {
                        model.generateSynthDemoSong()
                    }

                    Button("Generate Percussive Chip Demo Song") {
                        model.generatePercussiveChipDemoSong()
                    }

                    Button("Generate Hybrid Wavetable Demo Song") {
                        model.generateHybridWavetableDemoSong()
                    }

                    Divider()

                    Button("Import Module...") {
                        presentMainWindow()
                        model.importModuleWithPanel()
                    }
                    .keyboardShortcut("i", modifiers: [.command, .shift])

                    Button(SIDStrings.text("Import Sounds from SID File…")) {
                        presentMainWindow()
                        model.importSIDSoundsWithPanel()
                    }
                    .disabled(model.isImportingSIDSounds)

                    Button(FileMenuStrings.text("Open Song…")) {
                        presentMainWindow()
                        model.openProjectWithPanel()
                    }
                    .keyboardShortcut("o", modifiers: .command)

                    Menu("Open Recent") {
                        if model.recentSongs.isEmpty {
                            Text("No Recent Songs")
                        } else {
                            ForEach(model.recentSongs) { item in
                                Button(item.title) {
                                    presentMainWindow()
                                    model.openRecentSong(item)
                                }
                                .help(item.subtitle)
                            }

                            Divider()

                            Button("Clear Recent Songs") {
                                model.clearRecentSongs()
                            }
                        }
                    }

                    Divider()

                    Button(FileMenuStrings.text("Close Song")) {
                        model.closeProject()
                    }
                    .keyboardShortcut("w", modifiers: .command)
                }

                CommandGroup(replacing: .saveItem) {
                    Button(FileMenuStrings.text("Save Song")) {
                        model.saveCurrentProject()
                    }
                    .keyboardShortcut("s", modifiers: .command)

                    Button(FileMenuStrings.text("Save Song As…")) {
                        model.saveProjectWithPanel()
                    }
                    .keyboardShortcut("s", modifiers: [.command, .shift])

                    Divider()

                    Button("Song Settings...") {
                        openWindow(id: PaulincheWindowID.songSettings)
                    }
                    .keyboardShortcut(",", modifiers: [.command, .shift])
                }

                CommandGroup(replacing: .undoRedo) {
                    Button("Undo") {
                        model.undo()
                    }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!model.canUndo)

                    Button("Redo") {
                        model.redo()
                    }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!model.canRedo)
                }

                CommandGroup(replacing: .pasteboard) {
                    Button(model.menuProjection.editCutTitle) {
                        model.editCut()
                    }
                    .keyboardShortcut("x", modifiers: .command)
                    .disabled(!model.menuProjection.canEditCut)

                    Button(model.menuProjection.editCopyTitle) {
                        model.editCopy()
                    }
                    .keyboardShortcut("c", modifiers: .command)
                    .disabled(!model.menuProjection.canEditCopy)

                    Button(model.menuProjection.editPasteTitle) {
                        model.editPaste()
                    }
                    .keyboardShortcut("v", modifiers: .command)
                    .disabled(!model.menuProjection.canEditPaste)

                    Divider()

                    Button(model.menuProjection.editDeleteTitle) {
                        model.editDelete()
                    }
                    .keyboardShortcut(.delete, modifiers: [])
                    .disabled(!model.menuProjection.canEditDelete)

                    Button(model.menuProjection.editDuplicateTitle) {
                        model.editDuplicate()
                    }
                    .keyboardShortcut("d", modifiers: .command)
                    .disabled(!model.menuProjection.canEditDuplicate)

                    Divider()

                    Button("Select All") {
                        model.editSelectAll()
                    }
                    .keyboardShortcut("a", modifiers: .command)
                    .disabled(!model.menuProjection.canEditSelectAll)
                }
            }

            CommandGroup(after: .windowArrangement) {
                Button("Keyboard Shortcuts") {
                    toggleWindow(id: PaulincheWindowID.keyboardShortcuts)
                }
                Button(SIDStrings.text("SID Sound Lab")) {
                    openWindow(id: PaulincheWindowID.sidSoundLab)
                }
            }

            CommandGroup(after: .toolbar) {
                Button(VideoStrings.text("Reference Video…")) {
                    openWindow(id: PaulincheWindowID.referenceVideo)
                }
                .keyboardShortcut("v", modifiers: [.command, .option])
                Button(VideoStrings.text("Choose Video Start…")) {
                    openWindow(id: PaulincheWindowID.referenceVideo)
                    model.chooseReferenceVideoStart()
                }
                .keyboardShortcut("0", modifiers: [.command, .option])
                .disabled(!model.referenceVideo.canChooseStart)
                Divider()

                Menu("Appearance") {
                    Picker("Theme", selection: appearanceSelection) {
                        ForEach(AppAppearance.allCases) { appearance in
                            Text(appearance.title)
                                .tag(appearance.rawValue)
                        }
                    }
                    .pickerStyle(.inline)
                }

                Menu("Channel Separation") {
                    Picker("Channel Separation", selection: patternChannelSeparationSelection) {
                        ForEach(PatternChannelSeparationStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.inline)
                }

                Menu("Pattern Overlays") {
                    Toggle("Ghost Flags", isOn: showPatternGhostFlags)
                    Picker("Waveform Lanes", selection: patternWaveformLaneDisplayModeSelection) {
                        ForEach(PatternWaveformLaneDisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                }
            }

            CommandMenu("Tracker") {
                Button("Play Pattern/Pause") {
                    model.performTransportCommand(.transportPlay)
                }

                Button("Play from Cursor") {
                    model.performTransportCommand(.transportRestartPosition)
                }
                .keyboardShortcut(.space, modifiers: [.shift])

                Button("Run From Start") {
                    model.performTransportCommand(.transportRunFromStart)
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button("Stop") {
                    model.performTransportCommand(.transportStop)
                }
                .keyboardShortcut(".", modifiers: [])

                Button("Toggle Record Edit") {
                    model.execute(.transportToggleRecord)
                }
                .keyboardShortcut("r", modifiers: [])

                Button("Record with Count-in") {
                    model.performTransportCommand(.transportRecordCountIn)
                }

                Button("Cycle Loop Mode") {
                    model.execute(.transportToggleLoop)
                }
                .keyboardShortcut("l", modifiers: [])

                Picker("Key Mode", selection: Binding(
                    get: { model.auditionVoiceMode },
                    set: { model.setAuditionVoiceMode($0) }
                )) {
                    ForEach(AuditionVoiceMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Divider()

                Button("Next Focus Area") {
                    model.advanceTrackerFocus()
                }
                .keyboardShortcut(.tab, modifiers: [])

                Button("Previous Focus Area") {
                    model.advanceTrackerFocus(reverse: true)
                }
                .keyboardShortcut(.tab, modifiers: [.shift])
            }

            CommandMenu("Target") {
                Button(model.song.soundTarget == .commodoreSID ? SIDStrings.text("Check C64 Target…") : "Check OCS Target...") {
                    model.runTargetLabCheck()
                }
                if model.song.soundTarget == .commodoreSID {
                    C64TargetCommands(model: model)
                }
                Divider()
                AudioOutputMenu(model: model)
            }

            CommandMenu("Arrangement") {
                Button("Append Pattern") {
                    model.appendPattern()
                }

                Button("Duplicate Current Pattern") {
                    model.execute(.duplicateCurrentPattern)
                }

                Divider()

                Button("Move Position Up") {
                    model.execute(.moveOrderUp)
                }

                Button("Move Position Down") {
                    model.execute(.moveOrderDown)
                }

                Divider()

                Button("Delete Current Position") {
                    model.confirmAndDeleteCurrentOrder()
                }

                Button("Clear Arrangement...") {
                    model.confirmAndClearArrangement()
                }
            }

            CommandMenu("Pattern") {
                Button("Play Focused Element") {
                    model.playFocusedElement(looped: false)
                }
                .keyboardShortcut(.return, modifiers: [])

                Button("Loop Focused Element") {
                    model.playFocusedElement(looped: true)
                }
                .keyboardShortcut(.return, modifiers: [.shift])

                Divider()

                Button("Clear Current Pattern...") {
                    model.confirmAndClearCurrentPattern()
                }

                Button("Clear Channel Contents") {
                    model.clearEntirePatternChannel()
                }
                .disabled(model.focusedTrackerArea != .pattern)

                Divider()

                Button("Continue") {
                    model.continuePattern()
                }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(model.focusedTrackerArea != .pattern)

                Divider()

                Button("Row Up") {
                    model.moveFocusedTrackerCursor(.up)
                }
                .keyboardShortcut(.upArrow, modifiers: [])

                Button("Row Down") {
                    model.moveFocusedTrackerCursor(.down)
                }
                .keyboardShortcut(.downArrow, modifiers: [])

                Button("Select Rows to Pattern Start") {
                    model.execute(.selectPatternRowsToBoundary, payload: .integer(-1))
                }
                .keyboardShortcut(.upArrow, modifiers: [.command, .shift])
                .disabled(model.focusedTrackerArea != .pattern)

                Button("Select Rows to Pattern End") {
                    model.execute(.selectPatternRowsToBoundary, payload: .integer(1))
                }
                .keyboardShortcut(.downArrow, modifiers: [.command, .shift])
                .disabled(model.focusedTrackerArea != .pattern)

                Button("Select Entire Channel") {
                    model.selectEntirePatternChannel()
                }
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(model.focusedTrackerArea != .pattern)

                Button("Channel Left") {
                    model.moveFocusedTrackerCursor(.left)
                }
                .keyboardShortcut(.leftArrow, modifiers: [])

                Button("Channel Right") {
                    model.moveFocusedTrackerCursor(.right)
                }
                .keyboardShortcut(.rightArrow, modifiers: [])

                Divider()

                Button("Field Left") {
                    model.execute(.cursorFieldLeft)
                }
                .keyboardShortcut("[", modifiers: [])

                Button("Field Right") {
                    model.execute(.cursorFieldRight)
                }
                .keyboardShortcut("]", modifiers: [])

                Button("Focus Note") {
                    model.execute(.selectField, payload: .integer(TrackerField.note.rawValue))
                }
                .keyboardShortcut("1", modifiers: [.command])

                Button("Focus Instrument") {
                    model.execute(.selectField, payload: .integer(TrackerField.instrument.rawValue))
                }
                .keyboardShortcut("2", modifiers: [.command])

                Button("Focus Volume") {
                    model.execute(.selectField, payload: .integer(TrackerField.volume.rawValue))
                }
                .keyboardShortcut("3", modifiers: [.command])

                Button("Focus Effect") {
                    model.execute(.selectField, payload: .integer(TrackerField.effectCommand.rawValue))
                }
                .keyboardShortcut("4", modifiers: [.command])

                Button("Focus Effect Argument") {
                    model.execute(.selectField, payload: .integer(TrackerField.effectArgument.rawValue))
                }
                .keyboardShortcut("5", modifiers: [.command])

                Divider()

                Button("Focused Field Down") {
                    model.execute(.adjustFocusedField, payload: .integer(-1))
                }
                .keyboardShortcut(",", modifiers: [])

                Button("Focused Field Up") {
                    model.execute(.adjustFocusedField, payload: .integer(1))
                }
                .keyboardShortcut("/", modifiers: [])

                Divider()

                Button("Move Selection or Cell Up") {
                    model.execute(.nudgeCellRows, payload: .integer(-1))
                }

                Button("Move Selection or Cell Down") {
                    model.execute(.nudgeCellRows, payload: .integer(1))
                }

                Button("Move Selection or Cell Left") {
                    model.moveFocusedPatternCell(channelDelta: -1)
                }

                Button("Move Selection or Cell Right") {
                    model.moveFocusedPatternCell(channelDelta: 1)
                }

                Button("Nudge Note Column -") {
                    model.execute(.nudgeNoteColumnRows, payload: .integer(-1))
                }

                Button("Nudge Note Column +") {
                    model.execute(.nudgeNoteColumnRows, payload: .integer(1))
                }

                Divider()

                Button("Transpose Notes Up One Semitone") {
                    model.transposeFocusedPatternNotes(by: 1)
                }
                .keyboardShortcut(.upArrow, modifiers: [.option])
                .disabled(!model.menuProjection.canTransposeFocusedPatternNotes)

                Button("Transpose Notes Down One Semitone") {
                    model.transposeFocusedPatternNotes(by: -1)
                }
                .keyboardShortcut(.downArrow, modifiers: [.option])
                .disabled(!model.menuProjection.canTransposeFocusedPatternNotes)

                Button("Transpose Notes Up One Octave") {
                    model.transposeFocusedPatternNotes(by: 12)
                }
                .keyboardShortcut(.upArrow, modifiers: [.option, .shift])
                .disabled(!model.menuProjection.canTransposeFocusedPatternNotes)

                Button("Transpose Notes Down One Octave") {
                    model.transposeFocusedPatternNotes(by: -12)
                }
                .keyboardShortcut(.downArrow, modifiers: [.option, .shift])
                .disabled(!model.menuProjection.canTransposeFocusedPatternNotes)

                Button("Step Smaller") {
                    model.execute(.decreaseStepSize)
                }
                .keyboardShortcut("-", modifiers: [])

                Button("Step Larger") {
                    model.execute(.increaseStepSize)
                }
                .keyboardShortcut("=", modifiers: [])
            }

            CommandMenu("Instruments") {
                Button("New Sample Instrument") {
                    model.createSampleInstrument()
                }

                Button(model.song.soundTarget == .commodoreSID ? SIDStrings.text("New SID Instrument") : "New Synth Instrument") {
                    model.createSynthInstrument()
                }

                if model.song.soundTarget == .commodoreSID {
                    SIDFactoryInstrumentMenu(add: model.addSIDFactoryInstrument) {
                        Text(SIDStrings.text("Add Factory SID Instrument"))
                    }
                }

                Button("Import Samples From Module...") {
                    model.showSampleImportAssistant()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])

                Button("Slice Audio Into Instruments...") {
                    openWindow(id: PaulincheWindowID.waveformSliceEditor)
                }
                .keyboardShortcut("i", modifiers: [.command, .control])

                Divider()

                Button("Edit Selected Instrument...") {
                    if let index = model.selectedInstrument {
                        model.openInstrumentEditor(at: index)
                        openWindow(id: PaulincheWindowID.instrumentEditor)
                    }
                }
                .keyboardShortcut("e", modifiers: [.command])
                .disabled(model.selectedInstrument == nil)

                Button("Duplicate Instrument") {
                    if let index = model.selectedInstrument {
                        model.duplicateInstrument(at: index)
                    }
                }
                .disabled(model.selectedInstrument == nil)

                Button("Create Scan Wavetable from Sample") {
                    if let index = model.selectedInstrument {
                        model.createScanWavetable(fromSampleAt: index)
                    }
                }
                .disabled(!model.selectedInstrumentIsSample)

                Button("Delete Selected Instrument") {
                    model.confirmAndDeleteSelectedInstrument()
                }
            }
        }

        Settings {
            SettingsView(model: model)
                .preferredColorScheme(selectedAppearance.colorScheme)
        }
        .windowResizability(.contentMinSize)
    }

    private var selectedAppearance: AppAppearance {
        AppAppearance(rawValue: appearanceRawValue) ?? .system
    }

    private var appearanceSelection: Binding<String> {
        Binding {
            AppAppearance.normalizedRawValue(appearanceRawValue)
        } set: { newValue in
            appearanceRawValue = AppAppearance.normalizedRawValue(newValue)
        }
    }

    private var patternChannelSeparationSelection: Binding<PatternChannelSeparationStyle> {
        Binding {
            model.patternChannelSeparationStyle
        } set: { newValue in
            model.patternChannelSeparationStyle = newValue
        }
    }

    private var showPatternGhostFlags: Binding<Bool> {
        Binding {
            model.showPatternGhostFlags
        } set: { newValue in
            model.showPatternGhostFlags = newValue
        }
    }

    private var patternWaveformLaneDisplayModeSelection: Binding<PatternWaveformLaneDisplayMode> {
        Binding {
            model.patternWaveformLaneDisplayMode
        } set: { newValue in
            model.patternWaveformLaneDisplayMode = newValue
        }
    }

    private func toggleWindow(id: String) {
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == id }),
           window.isVisible || window.isMiniaturized {
            window.performClose(nil)
            return
        }

        openWindow(id: id)
    }

    private func installOpenFileHandler() {
        let openedPendingFile = appDelegate.setOpenFileHandler { url in
            openedFileDuringLaunch = true
            presentMainWindow()
            model.openSupportedSongFile(url)
        }
        openedFileDuringLaunch = openedFileDuringLaunch || openedPendingFile
        appDelegate.setQuitHandler {
            model.resolveUnsavedChangesBeforeQuit()
        }
    }

    private func presentMainWindow() {
        NSApp.activate()
        openWindow(id: "main")
    }

    // The hardware greets with the splash while the app finishes warming up; the
    // live projection replaces it once attached. Transport bindings are installed
    // with the splash, so buttons already reach the app during that window.
    private static let splashHandoverDelay: TimeInterval = 3
    private static var controlSurfaceIdentityCredits: ControlSurfaceIdentityCredits {
        ControlSurfaceIdentityCredits(
            copyrightLine: "© Dr. Michael 'Mickey' Lauer aka Lord Performer Artworx",
            versionLine: AppVersion.surfaceDisplayString
        )
    }

    private func startCompleteControlIfNeeded() {
#if HAS_COMPLETECONTROL
        guard completeControlAdapter == nil else { return }
        let kontrolAdapter = CompleteControlSurfaceAdapter(
            daemonSocketPath: CompleteControlEndpoints.kontrolSocket(),
            identityCredits: Self.controlSurfaceIdentityCredits
        ) { event in
            model.handle(event, from: .kontrol)
        }
        completeControlAdapter = kontrolAdapter
        var adapters = [kontrolAdapter]
        var members: [CompositeControlSurfacePort.Member] = [.init(id: .kontrol, port: kontrolAdapter)]
        if let maschineSocket = CompleteControlEndpoints.maschineSocket() {
            let adapter = CompleteControlSurfaceAdapter(
                daemonSocketPath: maschineSocket,
                identityCredits: Self.controlSurfaceIdentityCredits
            ) { event in
                model.handle(event, from: .maschine)
            }
            maschineControlAdapter = adapter
            adapters.append(adapter)
            members.append(.init(id: .maschine, port: adapter))
        }
        // A composite port only enters the picture when a second surface is
        // actually configured; single-surface operation keeps the adapter as
        // the port so nothing changes for the common setup.
        let port: PaulincheControlSurfacePort = members.count > 1
            ? CompositeControlSurfacePort(members: members)
            : kontrolAdapter
        controlSurfacePort = port
        let appSplashData = Bundle.module.url(forResource: "splash-app", withExtension: "png").flatMap { try? Data(contentsOf: $0) }
        let hardwareSplashData = Bundle.module.url(forResource: "splash-hardware", withExtension: "png").flatMap { try? Data(contentsOf: $0) }
        for adapter in adapters {
            adapter.start()
            adapter.showSplash(artwork: hardwareSplashData)
        }
        // Mirror the hardware greeting on screen: a borderless splash overlay over
        // the dimmed app window for the same warm-up window.
        SplashOverlayWindow.present(imageData: appSplashData, duration: Self.splashHandoverDelay)
        // A distinct name: a local `model` would shadow the property for the
        // adapter event closures above, which must capture `self.model`.
        let appModel = model
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.splashHandoverDelay) {
            appModel.attachControlSurface(port)
        }
#endif
    }

    private func installTrackerKeyboardMonitorIfNeeded() {
        guard trackerKeyboardMonitor == nil else { return }
        trackerKeyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            model.handleTrackerKeyboardEvent(event) ? nil : event
        }
    }

    private func removeTrackerKeyboardMonitor() {
        guard let trackerKeyboardMonitor else { return }
        NSEvent.removeMonitor(trackerKeyboardMonitor)
        self.trackerKeyboardMonitor = nil
    }

    private func startLaunchAutomationIfNeeded() {
        guard !launchAutomationStarted else { return }
        let automation = PaulincheLaunchAutomation.current()
        PaulinchePerformanceDiagnostics.diagnosticLine(
            "automation candidate open=\(automation.openURL?.path ?? "nil") play=\(automation.shouldPlay) nav=\(automation.navigationSteps)"
        )
        guard automation.openURL != nil || automation.shouldPlay || automation.enablesMetronome || automation.navigationSteps > 0 else { return }
        launchAutomationStarted = true
        Task { @MainActor in
            await runLaunchAutomation(automation)
        }
    }

    private func autoloadLastSongIfNeeded() {
        guard !autoloadAttempted else { return }
        autoloadAttempted = true
        let automation = PaulincheLaunchAutomation.current()
        guard automation.openURL == nil else { return }
        guard !openedFileDuringLaunch else { return }
        model.autoloadLastSongIfEnabled()
    }

    @MainActor
    private func runLaunchAutomation(_ automation: PaulincheLaunchAutomation) async {
        PaulinchePerformanceDiagnostics.diagnosticLine("automation started")
        PaulinchePerformanceDiagnostics.measure("LaunchAutomation") {
            if let openURL = automation.openURL {
                model.openSupportedSongFile(openURL)
            }
        }
        try? await Task.sleep(for: .milliseconds(500))
        if automation.enablesMetronome, !model.playback.isMetronomeEnabled {
            model.toggleMetronome()
        }
        if automation.shouldPlay {
            PaulinchePerformanceDiagnostics.diagnosticLine("automation play")
            model.play()
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard automation.navigationSteps > 0 else { return }
        PaulinchePerformanceDiagnostics.diagnosticLine("automation nav start")
        for _ in 0..<automation.navigationSteps where !Task.isCancelled {
            PaulinchePerformanceDiagnostics.measure("AutomatedCursorDown") {
                model.execute(.cursorDown)
            }
            try? await Task.sleep(nanoseconds: automation.navigationDelayNanoseconds)
        }
        PaulinchePerformanceDiagnostics.diagnosticLine("automation nav done")
        if PaulinchePerformanceDiagnostics.isStandardErrorReportingEnabled {
            try? await Task.sleep(for: .seconds(1))
            PaulinchePerformanceDiagnostics.dumpSummary(reason: "launch automation")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var openFileHandler: ((URL) -> Void)?
    private var quitHandler: (() -> Bool)?
    private var pendingOpenURLs: [URL] = []

    func setOpenFileHandler(_ handler: @escaping (URL) -> Void) -> Bool {
        openFileHandler = handler
        let pendingOpenURLs = self.pendingOpenURLs
        self.pendingOpenURLs.removeAll()
        pendingOpenURLs.forEach(handler)
        return !pendingOpenURLs.isEmpty
    }

    func setQuitHandler(_ handler: @escaping () -> Bool) {
        quitHandler = handler
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        applyVisibleApplicationTitle()
        if let icon = NSImage(named: "AppIcon")
            ?? Bundle.module.url(forResource: "AppIcon", withExtension: "png").flatMap(NSImage.init(contentsOf:)) {
            NSApp.applicationIconImage = icon
        }
        NSApp.activate()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        applyVisibleApplicationTitle()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard quitHandler?() != false else { return .terminateCancel }
        PaulinchePerformanceDiagnostics.dumpSummary(reason: "app quit")
        return .terminateNow
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        openFiles(urls.compactMap(Self.fileURLForOpenEvent))
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        openFiles([URL(fileURLWithPath: filename)])
        return true
    }

    private func applyVisibleApplicationTitle() {
        setVisibleApplicationTitle()
        removeSingleItemViewMenu()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            self.setVisibleApplicationTitle()
            self.removeSingleItemViewMenu()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.setVisibleApplicationTitle()
            self.removeSingleItemViewMenu()
        }
    }

    private func setVisibleApplicationTitle() {
        let appMenuItem = NSApp.mainMenu?.items.first
        appMenuItem?.title = visibleApplicationName
        appMenuItem?.submenu?.title = visibleApplicationName
    }

    private func removeSingleItemViewMenu() {
        guard let mainMenu = NSApp.mainMenu,
              let index = mainMenu.items.firstIndex(where: { item in
                  item.title == "View" || item.title == "Ansicht"
              }),
              let submenu = mainMenu.items[index].submenu,
              submenu.items.count <= 1
        else { return }
        mainMenu.removeItem(at: index)
    }

    private func openFiles(_ urls: [URL]) {
        guard let openFileHandler else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        urls.forEach(openFileHandler)
    }

    private static func fileURLForOpenEvent(_ url: URL) -> URL? {
        if url.isFileURL {
            return url
        }
        guard url.scheme?.lowercased() == "paulinche",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == "open" || components.path == "/open" else {
            return nil
        }
        let queryItems = components.queryItems ?? []
        if let fileURLString = queryItems.first(where: { $0.name == "url" })?.value,
           let fileURL = URL(string: fileURLString),
           fileURL.isFileURL {
            return fileURL
        }
        if let path = queryItems.first(where: { $0.name == "path" })?.value {
            return URL(fileURLWithPath: path)
        }
        return nil
    }
}
