import Foundation

public enum TargetVideoStandard: String, Codable, CaseIterable, Sendable {
    case pal
    case ntsc

    public var paulaClock: Double {
        switch self {
            case .pal:
                3_546_895
            case .ntsc:
                3_579_545
        }
    }
}

public struct TargetProfile: Codable, Equatable, Identifiable, Sendable {
    public static let maximumOCSChannels = 4
    public static let preferredPlayerRasterLines: Double = 20
    public static let hardMaximumPlayerRasterLines: Double = 30

    public var id: String
    public var title: String
    public var videoStandard: TargetVideoStandard
    public var chipRAMBytes: Int
    public var playerRasterLineBudget: Double {
        didSet {
            playerRasterLineBudget = Self.clampedPlayerRasterLineBudget(playerRasterLineBudget)
        }
    }
    public var safeMaxSampleRate: Double
    public var warningSampleRate: Double

    public init(
        id: String,
        title: String,
        videoStandard: TargetVideoStandard,
        chipRAMBytes: Int,
        playerRasterLineBudget: Double,
        safeMaxSampleRate: Double,
        warningSampleRate: Double
    ) {
        self.id = id
        self.title = title
        self.videoStandard = videoStandard
        self.chipRAMBytes = max(0, chipRAMBytes)
        self.playerRasterLineBudget = Self.clampedPlayerRasterLineBudget(playerRasterLineBudget)
        self.safeMaxSampleRate = max(1, safeMaxSampleRate)
        self.warningSampleRate = min(self.safeMaxSampleRate, max(1, warningSampleRate))
    }

    public static let amiga500OCSPAL512K = TargetProfile(
        id: "a500-ocs-pal-512k",
        title: "A500 OCS PAL 512K",
        videoStandard: .pal,
        chipRAMBytes: 512 * 1_024,
        playerRasterLineBudget: preferredPlayerRasterLines,
        safeMaxSampleRate: 31_389,
        warningSampleRate: 22_000
    )

    public static let amiga500OCSPAL1MB = TargetProfile(
        id: "a500-ocs-pal-1mb",
        title: "A500 OCS PAL 1MB",
        videoStandard: .pal,
        chipRAMBytes: 1_024 * 1_024,
        playerRasterLineBudget: preferredPlayerRasterLines,
        safeMaxSampleRate: 31_389,
        warningSampleRate: 22_000
    )

    public static let standardProfiles: [TargetProfile] = [
        .amiga500OCSPAL512K,
        .amiga500OCSPAL1MB,
    ]

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case videoStandard
        case chipRAMBytes
        case playerRasterLineBudget
        case safeMaxSampleRate
        case warningSampleRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            title: try container.decode(String.self, forKey: .title),
            videoStandard: try container.decode(TargetVideoStandard.self, forKey: .videoStandard),
            chipRAMBytes: try container.decode(Int.self, forKey: .chipRAMBytes),
            playerRasterLineBudget: try container.decode(Double.self, forKey: .playerRasterLineBudget),
            safeMaxSampleRate: try container.decode(Double.self, forKey: .safeMaxSampleRate),
            warningSampleRate: try container.decode(Double.self, forKey: .warningSampleRate)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(videoStandard, forKey: .videoStandard)
        try container.encode(chipRAMBytes, forKey: .chipRAMBytes)
        try container.encode(playerRasterLineBudget, forKey: .playerRasterLineBudget)
        try container.encode(safeMaxSampleRate, forKey: .safeMaxSampleRate)
        try container.encode(warningSampleRate, forKey: .warningSampleRate)
    }

    private static func clampedPlayerRasterLineBudget(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(hardMaximumPlayerRasterLines, max(0, value))
    }
}

public enum TargetStatus: String, Codable, Comparable, Sendable {
    case ok
    case warning
    case fail

    public static func < (lhs: TargetStatus, rhs: TargetStatus) -> Bool {
        lhs.rank < rhs.rank
    }

    private var rank: Int {
        switch self {
            case .ok: 0
            case .warning: 1
            case .fail: 2
        }
    }
}

public enum TargetFindingSeverity: String, Codable, Comparable, Sendable {
    case info
    case warning
    case error

    public static func < (lhs: TargetFindingSeverity, rhs: TargetFindingSeverity) -> Bool {
        lhs.rank < rhs.rank
    }

    var status: TargetStatus {
        switch self {
            case .info: .ok
            case .warning: .warning
            case .error: .fail
        }
    }

    private var rank: Int {
        switch self {
            case .info: 0
            case .warning: 1
            case .error: 2
        }
    }
}

public struct TargetFinding: Codable, Equatable, Sendable {
    public var severity: TargetFindingSeverity
    public var subject: String
    public var message: String
    public var suggestion: String?

    public init(severity: TargetFindingSeverity, subject: String, message: String, suggestion: String? = nil) {
        self.severity = severity
        self.subject = subject
        self.message = message
        self.suggestion = suggestion
    }
}

public enum TargetInstrumentPlaybackMode: String, Codable, Sendable {
    case unused
    case liveSample
    case liveMacro
    case quantizedLiveMacro
    case bakeRecommended
    case hostBakedOnly

    public var title: String {
        switch self {
            case .unused: "Unused"
            case .liveSample: "Live sample"
            case .liveMacro: "Live macro"
            case .quantizedLiveMacro: "Quantized live"
            case .bakeRecommended: "Bake recommended"
            case .hostBakedOnly: "Host-baked only"
        }
    }
}

public struct TargetInstrumentReport: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var index: Int
    public var name: String
    public var mode: TargetInstrumentPlaybackMode
    public var usedNoteCount: Int
    public var maxEffectiveSampleRate: Double?
    public var chipRAMBytes: Int
    public var findings: [TargetFinding]

    public init(
        id: UUID,
        index: Int,
        name: String,
        mode: TargetInstrumentPlaybackMode,
        usedNoteCount: Int,
        maxEffectiveSampleRate: Double?,
        chipRAMBytes: Int,
        findings: [TargetFinding]
    ) {
        self.id = id
        self.index = index
        self.name = name
        self.mode = mode
        self.usedNoteCount = usedNoteCount
        self.maxEffectiveSampleRate = maxEffectiveSampleRate
        self.chipRAMBytes = max(0, chipRAMBytes)
        self.findings = findings
    }
}

public struct TargetMemoryEstimate: Codable, Equatable, Sendable {
    public var usedBytes: Int
    public var availableBytes: Int
    public var sampleBytes: Int
    public var songDataBytes: Int
    public var playerReservedBytes: Int

    public var usageRatio: Double {
        guard availableBytes > 0 else { return 1 }
        return Double(usedBytes) / Double(availableBytes)
    }
}

public struct TargetCPUEstimate: Codable, Equatable, Sendable {
    public var worstRasterLines: Double
    public var budgetRasterLines: Double
    public var confidence: String

    public var usageRatio: Double {
        guard budgetRasterLines > 0 else { return 1 }
        return worstRasterLines / budgetRasterLines
    }
}

public struct TargetLabReport: Codable, Equatable, Sendable {
    public var profile: TargetProfile
    public var status: TargetStatus
    public var memory: TargetMemoryEstimate
    public var cpu: TargetCPUEstimate
    public var instruments: [TargetInstrumentReport]
    public var findings: [TargetFinding]
}

public struct CompiledOCSPackage: Codable, Equatable, Sendable {
    public var profile: TargetProfile
    public var songTitle: String
    public var channelCount: Int
    public var instruments: [CompiledOCSInstrumentSlot]
    public var sampleAssets: [CompiledOCSSampleAsset]
    public var eventStats: CompiledOCSEventStats
    public var memory: TargetMemoryEstimate
    public var autoFixes: [CompiledOCSAutoFix]

    public init(
        profile: TargetProfile,
        songTitle: String,
        channelCount: Int,
        instruments: [CompiledOCSInstrumentSlot],
        sampleAssets: [CompiledOCSSampleAsset],
        eventStats: CompiledOCSEventStats,
        memory: TargetMemoryEstimate,
        autoFixes: [CompiledOCSAutoFix] = []
    ) {
        self.profile = profile
        self.songTitle = songTitle
        self.channelCount = channelCount
        self.instruments = instruments
        self.sampleAssets = sampleAssets
        self.eventStats = eventStats
        self.memory = memory
        self.autoFixes = autoFixes
    }
}

public struct CompiledOCSInstrumentSlot: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var sourceIndex: Int
    public var name: String
    public var mode: TargetInstrumentPlaybackMode
    public var sampleAssetID: UUID?
    public var usedNoteCount: Int

    public init(
        id: UUID,
        sourceIndex: Int,
        name: String,
        mode: TargetInstrumentPlaybackMode,
        sampleAssetID: UUID?,
        usedNoteCount: Int
    ) {
        self.id = id
        self.sourceIndex = sourceIndex
        self.name = name
        self.mode = mode
        self.sampleAssetID = sampleAssetID
        self.usedNoteCount = usedNoteCount
    }
}

public enum CompiledOCSSampleAssetRole: String, Codable, Sendable {
    case liveSample
    case wavetableFrames
    case bakedPlaceholder
}

public struct CompiledOCSSampleAsset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var sourceInstrumentIndex: Int
    public var name: String
    public var role: CompiledOCSSampleAssetRole
    public var byteCount: Int
    public var sourceSampleRate: Double?
    /// Target-only single-cycle geometry for a wavetable frame bank. Nil for
    /// ordinary samples and older packages.
    public var wavetableLayout: OCSWavetableExportLayout?

    public init(
        id: UUID,
        sourceInstrumentIndex: Int,
        name: String,
        role: CompiledOCSSampleAssetRole,
        byteCount: Int,
        sourceSampleRate: Double?,
        wavetableLayout: OCSWavetableExportLayout? = nil
    ) {
        self.id = id
        self.sourceInstrumentIndex = sourceInstrumentIndex
        self.name = name
        self.role = role
        self.byteCount = max(0, byteCount)
        self.sourceSampleRate = sourceSampleRate
        self.wavetableLayout = wavetableLayout
    }
}

public struct CompiledOCSEventStats: Codable, Equatable, Sendable {
    public var rowCount: Int
    public var noteTriggerCount: Int
    public var effectCommandCount: Int
    public var maxEventsInRow: Int
    public var liveMacroInstrumentCount: Int
    public var quantizedLiveMacroInstrumentCount: Int
    public var bakeRequiredInstrumentCount: Int
    public var hostBakedOnlyInstrumentCount: Int

    public init(
        rowCount: Int,
        noteTriggerCount: Int,
        effectCommandCount: Int,
        maxEventsInRow: Int,
        liveMacroInstrumentCount: Int,
        quantizedLiveMacroInstrumentCount: Int,
        bakeRequiredInstrumentCount: Int,
        hostBakedOnlyInstrumentCount: Int
    ) {
        self.rowCount = max(0, rowCount)
        self.noteTriggerCount = max(0, noteTriggerCount)
        self.effectCommandCount = max(0, effectCommandCount)
        self.maxEventsInRow = max(0, maxEventsInRow)
        self.liveMacroInstrumentCount = max(0, liveMacroInstrumentCount)
        self.quantizedLiveMacroInstrumentCount = max(0, quantizedLiveMacroInstrumentCount)
        self.bakeRequiredInstrumentCount = max(0, bakeRequiredInstrumentCount)
        self.hostBakedOnlyInstrumentCount = max(0, hostBakedOnlyInstrumentCount)
    }
}

public struct CompiledOCSAutoFix: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case resampledSample
        case reducedWavetableFrameSize
    }

    public var kind: Kind
    public var sourceInstrumentIndex: Int
    public var name: String
    public var sourceSampleRate: Double
    public var targetSampleRate: Double
    public var sourceFrameCount: Int
    public var targetFrameCount: Int

    public init(
        kind: Kind,
        sourceInstrumentIndex: Int,
        name: String,
        sourceSampleRate: Double,
        targetSampleRate: Double,
        sourceFrameCount: Int,
        targetFrameCount: Int
    ) {
        self.kind = kind
        self.sourceInstrumentIndex = sourceInstrumentIndex
        self.name = name
        self.sourceSampleRate = max(1, sourceSampleRate)
        self.targetSampleRate = max(1, targetSampleRate)
        self.sourceFrameCount = max(0, sourceFrameCount)
        self.targetFrameCount = max(0, targetFrameCount)
    }
}

public struct TargetLabAutoFixResult: Equatable, Sendable {
    public var song: PaulincheSong
    public var fixes: [CompiledOCSAutoFix]

    public init(song: PaulincheSong, fixes: [CompiledOCSAutoFix]) {
        self.song = song
        self.fixes = fixes
    }
}

public struct TargetLabCompilationResult: Equatable, Sendable {
    public var report: TargetLabReport
    public var package: CompiledOCSPackage?
    public var autoFixes: [CompiledOCSAutoFix]
    public var preparedSong: PaulincheSong

    public init(report: TargetLabReport, package: CompiledOCSPackage?, autoFixes: [CompiledOCSAutoFix], preparedSong: PaulincheSong) {
        self.report = report
        self.package = package
        self.autoFixes = autoFixes
        self.preparedSong = preparedSong
    }
}

public enum TargetLabAutoFixer {
    public static func resampleSamplesForTarget(song: PaulincheSong, profile: TargetProfile) -> TargetLabAutoFixResult {
        let uses = TargetLabAnalyzer.instrumentUses(in: song)
        var fixedSong = song
        var fixes: [CompiledOCSAutoFix] = []

        for index in fixedSong.instruments.indices {
            guard case var .sample(sample) = fixedSong.instruments[index],
                  sample.source?.kind != .importedMOD,
                  !sample.frames.isEmpty,
                  let use = uses[index],
                  !use.entries.isEmpty
            else { continue }

            let peakPitchRatio = use.entries
                .map { pitchRatio(sample: sample, use: $0) }
                .max() ?? 1
            guard peakPitchRatio > 0 else { continue }
            let targetSampleRate = floor(profile.safeMaxSampleRate / peakPitchRatio)
            guard targetSampleRate >= 1,
                  sample.metadata.sampleRate > targetSampleRate.rounded(.down)
            else { continue }

            let originalSampleRate = sample.metadata.sampleRate
            let originalFrameCount = sample.frames.count
            let ratio = targetSampleRate / originalSampleRate
            sample.replaceFrames(resampleLinear(sample.frames, ratio: ratio))
            sample.metadata = SampleMetadata(
                frameCount: sample.frames.count,
                sampleRate: targetSampleRate,
                channelCount: sample.metadata.channelCount
            )
            sample.startOffsetFrame = scaledFrame(sample.startOffsetFrame, ratio: ratio, upperBound: max(0, sample.frames.count - 1))
            sample.variance = InstrumentVariance(
                pitchCents: sample.variance.pitchCents,
                startOffsetFrames: scaledFrame(sample.variance.startOffsetFrames, ratio: ratio, upperBound: max(0, sample.frames.count - 1)),
                volumePercent: sample.variance.volumePercent
            )
            if let loop = sample.loop {
                sample.loop = SampleLoop(
                    startFrame: scaledFrame(loop.startFrame, ratio: ratio, upperBound: sample.frames.count),
                    endFrame: scaledFrame(loop.endFrame, ratio: ratio, upperBound: sample.frames.count)
                )
            }
            fixedSong.instruments[index] = .sample(sample)
            fixes.append(CompiledOCSAutoFix(
                kind: .resampledSample,
                sourceInstrumentIndex: index,
                name: sample.name,
                sourceSampleRate: originalSampleRate,
                targetSampleRate: targetSampleRate,
                sourceFrameCount: originalFrameCount,
                targetFrameCount: sample.frames.count
            ))
        }

        let wavetableUses = TargetLabAnalyzer.instrumentUses(in: fixedSong)
        for index in fixedSong.instruments.indices {
            guard case let .wavetable(wavetable) = fixedSong.instruments[index],
                  let use = wavetableUses[index],
                  !use.entries.isEmpty
            else { continue }
            let maximumRate = TargetLabAnalyzer.wavetableMaximumEffectiveSampleRate(
                wavetable,
                uses: use,
                profile: profile
            )
            let layout = OCSWavetableAdapter.layout(
                for: wavetable,
                maximumEffectiveSampleRate: maximumRate,
                profile: profile
            )
            guard layout.targetFrameSize < layout.sourceFrameSize,
                  let maximumRate,
                  let targetRate = OCSWavetableAdapter.adaptedMaximumEffectiveSampleRate(
                    maximumRate,
                    layout: layout
                  ),
                  targetRate <= profile.safeMaxSampleRate
            else { continue }
            fixes.append(CompiledOCSAutoFix(
                kind: .reducedWavetableFrameSize,
                sourceInstrumentIndex: index,
                name: wavetable.name,
                sourceSampleRate: maximumRate,
                targetSampleRate: targetRate,
                sourceFrameCount: layout.sourceFrameSize,
                targetFrameCount: layout.targetFrameSize
            ))
        }

        return TargetLabAutoFixResult(song: fixedSong, fixes: fixes)
    }

    private static func pitchRatio(sample: SampleInstrument, use: InstrumentUseEntry) -> Double {
        let semitones = Double(use.note.midiNote - sample.rootNote.midiNote + use.extraSemitonePeak)
            + (Double(sample.finetune) / 128.0)
            + (Double(sample.fineTuneCents) / 100.0)
            + (Double(sample.variance.pitchCents) / 100.0)
        return pow(2.0, semitones / 12.0)
    }

    private static func resampleLinear(_ frames: [Float], ratio: Double) -> [Float] {
        guard !frames.isEmpty, ratio > 0 else { return frames }
        let targetCount = max(1, Int((Double(frames.count) * ratio).rounded()))
        guard targetCount != frames.count else { return frames }
        guard frames.count > 1 else { return Array(repeating: frames[0], count: targetCount) }

        let scale = Double(frames.count - 1) / Double(max(1, targetCount - 1))
        return (0..<targetCount).map { targetIndex in
            let sourcePosition = Double(targetIndex) * scale
            let lower = min(frames.count - 1, max(0, Int(sourcePosition.rounded(.down))))
            let upper = min(frames.count - 1, lower + 1)
            let fraction = Float(sourcePosition - Double(lower))
            return frames[lower] + ((frames[upper] - frames[lower]) * fraction)
        }
    }

    private static func scaledFrame(_ frame: Int, ratio: Double, upperBound: Int) -> Int {
        min(max(0, Int((Double(frame) * ratio).rounded())), max(0, upperBound))
    }
}

public enum TargetLabCompiler {
    public static func compile(song: PaulincheSong, profile: TargetProfile = .amiga500OCSPAL1MB) -> CompiledOCSPackage {
        compile(song: song, profile: profile, autoFixes: [])
    }

    public static func compileWithAutoFixes(song: PaulincheSong, profile: TargetProfile = .amiga500OCSPAL1MB) -> TargetLabCompilationResult {
        let fixed = TargetLabAutoFixer.resampleSamplesForTarget(song: song, profile: profile)
        let report = TargetLabAnalyzer.analyze(song: fixed.song, profile: profile)
        guard report.status != .fail else {
            return TargetLabCompilationResult(report: report, package: nil, autoFixes: fixed.fixes, preparedSong: fixed.song)
        }
        return TargetLabCompilationResult(
            report: report,
            package: compile(song: fixed.song, profile: profile, autoFixes: fixed.fixes),
            autoFixes: fixed.fixes,
            preparedSong: fixed.song
        )
    }

    private static func compile(song: PaulincheSong, profile: TargetProfile, autoFixes: [CompiledOCSAutoFix]) -> CompiledOCSPackage {
        let report = TargetLabAnalyzer.analyze(song: song, profile: profile)
        var sampleAssets: [CompiledOCSSampleAsset] = []
        let instrumentSlots = song.instruments.enumerated().map { index, instrument in
            let instrumentReport = report.instruments.first { $0.index == index }
            let mode = instrumentReport?.mode ?? .unused
            let asset = sampleAsset(
                for: instrument,
                index: index,
                mode: mode,
                maximumEffectiveSampleRate: instrumentReport?.maxEffectiveSampleRate,
                profile: profile
            )
            if let asset {
                sampleAssets.append(asset)
            }
            return CompiledOCSInstrumentSlot(
                id: instrument.id,
                sourceIndex: index,
                name: instrument.name,
                mode: mode,
                sampleAssetID: asset?.id,
                usedNoteCount: instrumentReport?.usedNoteCount ?? 0
            )
        }

        return CompiledOCSPackage(
            profile: profile,
            songTitle: song.title,
            channelCount: song.channelCount,
            instruments: instrumentSlots,
            sampleAssets: sampleAssets,
            eventStats: eventStats(song: song, instruments: instrumentSlots),
            memory: report.memory,
            autoFixes: autoFixes
        )
    }

    private static func sampleAsset(
        for instrument: Instrument,
        index: Int,
        mode: TargetInstrumentPlaybackMode,
        maximumEffectiveSampleRate: Double?,
        profile: TargetProfile
    ) -> CompiledOCSSampleAsset? {
        guard mode != .unused else { return nil }
        switch instrument {
            case let .sample(sample):
                guard !sample.frames.isEmpty else { return nil }
                return CompiledOCSSampleAsset(
                    id: sample.id,
                    sourceInstrumentIndex: index,
                    name: sample.name,
                    role: .liveSample,
                    byteCount: sample.frames.count,
                    sourceSampleRate: sample.metadata.sampleRate
                )
            case let .wavetable(wavetable):
                guard !wavetable.frames.isEmpty else { return nil }
                let role: CompiledOCSSampleAssetRole
                switch mode {
                    case .bakeRecommended, .hostBakedOnly:
                        role = .bakedPlaceholder
                    default:
                        role = .wavetableFrames
                }
                let layout = OCSWavetableAdapter.layout(
                    for: wavetable,
                    maximumEffectiveSampleRate: maximumEffectiveSampleRate,
                    profile: profile
                )
                let adapted = OCSWavetableAdapter.adapted(wavetable, layout: layout)
                return CompiledOCSSampleAsset(
                    id: wavetable.id,
                    sourceInstrumentIndex: index,
                    name: wavetable.name,
                    role: role,
                    byteCount: role == .wavetableFrames
                        ? WavetableHybridCompiler.compile(
                            adapted,
                            bank: OCSWavetableAdapter.bankFrames(wavetable, layout: layout)
                        ).frames.count
                        : wavetable.frames.count,
                    sourceSampleRate: nil,
                    wavetableLayout: layout
                )
            case .sid:
                return nil
        }
    }

    private static func eventStats(song: PaulincheSong, instruments: [CompiledOCSInstrumentSlot]) -> CompiledOCSEventStats {
        let patternsByID = Dictionary(uniqueKeysWithValues: song.patterns.map { ($0.id, $0) })
        var rowCount = 0
        var noteTriggerCount = 0
        var effectCommandCount = 0
        var maxEventsInRow = 0

        for order in song.orders {
            guard let pattern = patternsByID[order.patternID] else { continue }
            for row in pattern.rows {
                rowCount += 1
                var rowEvents = 0
                for cell in row.cells {
                    if cell.note != nil {
                        noteTriggerCount += 1
                        rowEvents += 1
                    }
                    if cell.effect != nil {
                        effectCommandCount += 1
                        rowEvents += 1
                    }
                    if cell.instrument != nil || cell.volume != nil || cell.amigaPeriod != nil {
                        rowEvents += 1
                    }
                }
                maxEventsInRow = max(maxEventsInRow, rowEvents)
            }
        }

        return CompiledOCSEventStats(
            rowCount: rowCount,
            noteTriggerCount: noteTriggerCount,
            effectCommandCount: effectCommandCount,
            maxEventsInRow: maxEventsInRow,
            liveMacroInstrumentCount: instruments.filter { $0.mode == .liveMacro }.count,
            quantizedLiveMacroInstrumentCount: instruments.filter { $0.mode == .quantizedLiveMacro }.count,
            bakeRequiredInstrumentCount: instruments.filter { $0.mode == .bakeRecommended }.count,
            hostBakedOnlyInstrumentCount: instruments.filter { $0.mode == .hostBakedOnly }.count
        )
    }
}

public enum TargetLabAnalyzer {
    private static let playerReservedBytes = 24 * 1_024
    private static let compactCellBytes = 4
    private static let perPatternBytes = 64
    private static let liveMacroRasterCost = 0.45
    private static let quantizedLiveRasterCost = 0.8

    public static func analyze(
        song: PaulincheSong,
        profile: TargetProfile = .amiga500OCSPAL1MB
    ) -> TargetLabReport {
        let uses = instrumentUses(in: song)
        let instruments = song.instruments.enumerated().map { index, original in
            var instrument = original
            if case let .wavetable(wave) = original, wave.synthProgram.stepSequence.isEnabled {
                instrument = .wavetable(wave.resolvingBeatSyncedRates(ticksPerBeat:
                    PlaybackTiming.ticksPerBeat(baseSpeed: song.speed, groove: song.groove)))
            }
            return instrumentReport(
                instrument: instrument,
                index: index,
                uses: uses[index] ?? InstrumentUse(),
                profile: profile
            )
        }

        let sampleBytes = instruments.reduce(0) { $0 + $1.chipRAMBytes }
        let songDataBytes = estimateSongDataBytes(song)
        let usedBytes = playerReservedBytes + songDataBytes + sampleBytes
        let memory = TargetMemoryEstimate(
            usedBytes: usedBytes,
            availableBytes: profile.chipRAMBytes,
            sampleBytes: sampleBytes,
            songDataBytes: songDataBytes,
            playerReservedBytes: playerReservedBytes
        )

        var findings = instruments.flatMap(\.findings) + WavetablePatternTimbre.findings(song: song)
            + SongBankModulationPlan.findings(song: song)
        if song.soundTarget != .amigaOCS {
            findings.append(TargetFinding(
                severity: .error,
                subject: "Sound target",
                message: "This song is written for another sound target and cannot be exported to OCS.",
                suggestion: "Export it with the exporter of its own target."
            ))
        }
        if song.channelCount > TargetProfile.maximumOCSChannels {
            findings.append(TargetFinding(
                severity: .error,
                subject: "OCS channel limit",
                message: "OCS export supports at most four channels.",
                suggestion: "Keep this song for macOS playback and editing."
            ))
        }
        if usedBytes > profile.chipRAMBytes {
            findings.append(TargetFinding(
                severity: .error,
                subject: "Chip RAM",
                message: "Estimated target package uses \(formatBytes(usedBytes)) of \(formatBytes(profile.chipRAMBytes)).",
                suggestion: "Bake fewer variants, shorten samples, lower sample rates, or target a larger Chip RAM profile."
            ))
        } else if memory.usageRatio > 0.85 {
            findings.append(TargetFinding(
                severity: .warning,
                subject: "Chip RAM",
                message: "Estimated target package uses \(formatBytes(usedBytes)) of \(formatBytes(profile.chipRAMBytes)).",
                suggestion: "Keep headroom for generated samples, player tables, and future effect data."
            ))
        }

        let cpu = estimateCPU(song: song, instruments: instruments, profile: profile)
        if cpu.worstRasterLines > TargetProfile.hardMaximumPlayerRasterLines {
            findings.append(TargetFinding(
                severity: .error,
                subject: "CPU",
                message: String(format: "Estimated worst frame is %.1f raster lines; the hard ceiling is %.1f.", cpu.worstRasterLines, TargetProfile.hardMaximumPlayerRasterLines),
                suggestion: "Bake dense live macros or reduce simultaneous quantized wavetable modulation."
            ))
        } else if cpu.usageRatio > 0.8 {
            findings.append(TargetFinding(
                severity: .warning,
                subject: "CPU",
                message: String(format: "Estimated worst frame is %.1f of %.1f raster lines.", cpu.worstRasterLines, profile.playerRasterLineBudget),
                suggestion: "Aim below the target budget and verify the actual 68k trace; occasional peaks up to 30 lines are allowed."
            ))
        }

        let status = findings.map { $0.severity.status }.max() ?? .ok
        return TargetLabReport(
            profile: profile,
            status: status,
            memory: memory,
            cpu: cpu,
            instruments: instruments,
            findings: findings
        )
    }

    private static func instrumentReport(
        instrument: Instrument,
        index: Int,
        uses: InstrumentUse,
        profile: TargetProfile
    ) -> TargetInstrumentReport {
        switch instrument {
            case let .sample(sample):
                return sampleReport(sample, index: index, uses: uses, profile: profile)
            case let .wavetable(wavetable):
                return wavetableReport(
                    wavetable,
                    index: index,
                    uses: uses,
                    profile: profile
                )
            case let .sid(sid):
                return TargetInstrumentReport(
                    id: sid.id,
                    index: index,
                    name: sid.name,
                    mode: .unused,
                    usedNoteCount: uses.entries.count,
                    maxEffectiveSampleRate: nil,
                    chipRAMBytes: 0,
                    findings: [TargetFinding(
                        severity: .error,
                        subject: sid.name,
                        message: "SID instruments have no OCS representation.",
                        suggestion: "Export this song with the C64 target."
                    )]
                )
        }
    }

    private static func sampleReport(
        _ sample: SampleInstrument,
        index: Int,
        uses: InstrumentUse,
        profile: TargetProfile
    ) -> TargetInstrumentReport {
        let maxRate = uses.entries.map { effectiveSampleRate(sample: sample, use: $0, profile: profile) }.max()
        var findings: [TargetFinding] = []
        if let maxRate {
            let subject = "\(index + 1) \(sample.name)"
            if maxRate > profile.safeMaxSampleRate {
                findings.append(TargetFinding(
                    severity: .error,
                    subject: subject,
                    message: "\(sample.name) reaches \(formatHertz(maxRate)); OCS PAL safe limit is \(formatHertz(profile.safeMaxSampleRate)).",
                    suggestion: "Resample lower, create a baked high-note variant, or restrict the note range."
                ))
            } else if sample.source?.kind != .importedMOD, maxRate > profile.warningSampleRate {
                findings.append(TargetFinding(
                    severity: .warning,
                    subject: subject,
                    message: "\(sample.name) reaches \(formatHertz(maxRate)); this is near Paula's practical OCS range.",
                    suggestion: "Prefer 16-22 kHz material unless the high-rate playback is intentional."
                ))
            }
        }

        return TargetInstrumentReport(
            id: sample.id,
            index: index,
            name: sample.name,
            mode: uses.entries.isEmpty ? .unused : .liveSample,
            usedNoteCount: uses.usedMIDINotes.count,
            maxEffectiveSampleRate: maxRate,
            chipRAMBytes: uses.entries.isEmpty ? 0 : sample.frames.count,
            findings: findings
        )
    }

    private static func wavetableReport(
        _ wavetable: WavetableInstrument,
        index: Int,
        uses: InstrumentUse,
        profile: TargetProfile
    ) -> TargetInstrumentReport {
        let mode = wavetableMode(wavetable)
        var findings: [TargetFinding] = []
        if uses.entries.isEmpty {
            return TargetInstrumentReport(
                id: wavetable.id,
                index: index,
                name: wavetable.name,
                mode: .unused,
                usedNoteCount: 0,
                maxEffectiveSampleRate: nil,
                chipRAMBytes: 0,
                findings: []
            )
        }
        let sequenceEntries = WavetableMacroCompiler.sequenceEntryCount(for: wavetable)
        if sequenceEntries > WavetableMacroCompiler.maxOCSSequenceEntries {
            findings.append(TargetFinding(severity: .error, subject: "\(index + 1) \(wavetable.name)",
                message: "The instrument sequence and modulation loops need \(sequenceEntries) entries; OCS supports at most 4096.",
                suggestion: "Use shorter loops or matching sequence and LFO periods."))
        }
        let maxRate = wavetableMaximumEffectiveSampleRate(
            wavetable,
            uses: uses,
            profile: profile
        )
        let layout = OCSWavetableAdapter.layout(
            for: wavetable,
            maximumEffectiveSampleRate: maxRate,
            profile: profile
        )
        let adaptedRate = OCSWavetableAdapter.adaptedMaximumEffectiveSampleRate(
            maxRate,
            layout: layout
        )
        let adaptedWavetable = OCSWavetableAdapter.adapted(wavetable, layout: layout)
        let compiledAsset = WavetableHybridCompiler.compile(
            adaptedWavetable,
            bank: OCSWavetableAdapter.bankFrames(wavetable, layout: layout)
        )

        if let maxRate, maxRate > profile.safeMaxSampleRate {
            let subject = "\(index + 1) \(wavetable.name)"
            if let adaptedRate,
               layout.targetFrameSize < layout.sourceFrameSize,
               adaptedRate <= profile.safeMaxSampleRate
            {
                findings.append(TargetFinding(
                    severity: .warning,
                    subject: subject,
                    message: "\(wavetable.name) reaches \(formatHertz(maxRate)) with \(layout.sourceFrameSize) samples/cycle; OCS export will use \(layout.targetFrameSize) and \(formatHertz(adaptedRate)) at the same oscillator pitch.",
                    suggestion: "The document stays unchanged; inspect the compiled OCS frame-bank if waveform detail is critical."
                ))
            } else {
                findings.append(TargetFinding(
                    severity: .error,
                    subject: subject,
                    message: "\(wavetable.name) reaches \(formatHertz(maxRate)); even a 16-sample cycle exceeds the OCS PAL safe limit.",
                    suggestion: "Restrict the note/modulation range or bake this instrument as a sample."
                ))
            }
        } else if let maxRate, maxRate > profile.warningSampleRate {
            findings.append(TargetFinding(
                severity: .warning,
                subject: "\(index + 1) \(wavetable.name)",
                message: "\(wavetable.name) reaches \(formatHertz(maxRate)); this is near Paula's practical OCS range.",
                suggestion: "Keep the high-rate playback only when the extra waveform detail is intentional."
            ))
        }

        // Beat-synced LFO periods need no finding anymore: since 2026-07-21
        // the exported row events carry the precomputed loop re-entry word and
        // the OCS player anchors the macro loop phase to the pattern grid,
        // matching the host renderers.
        if layout.maximumFrameByteOffset(frameCount: wavetable.frameCount) > OCSWavetableExportLayout.maximumFrameByteOffset {
            findings.append(TargetFinding(
                severity: .error,
                subject: "\(index + 1) \(wavetable.name)",
                message: "\(wavetable.name)'s frame bank spans more than the player's 64 KB frame-offset range.",
                suggestion: "Use fewer or shorter frames, or let the windows overlap so OCS export can share one source span."
            ))
        }
        if compiledAsset.bodyOffsetBytes > Int(UInt16.max) * 2 {
            findings.append(TargetFinding(
                severity: .error,
                subject: "\(index + 1) \(wavetable.name)",
                message: "\(wavetable.name)'s PCM attack exceeds Paula's one-shot length register.",
                suggestion: "Trim the hybrid attack or lower its source sample rate before OCS export."
            ))
        }
        switch mode {
            case .bakeRecommended:
                findings.append(TargetFinding(
                    severity: .warning,
                    subject: "\(index + 1) \(wavetable.name)",
                    message: "\(wavetable.name) uses synth features that should be rendered before OCS playback.",
                    suggestion: "Bake this instrument as a sample or drop the noise features for OCS playback."
                ))
            case .hostBakedOnly:
                findings.append(TargetFinding(
                    severity: .error,
                    subject: "\(index + 1) \(wavetable.name)",
                    message: "\(wavetable.name) needs host-baked audio for the OCS target.",
                    suggestion: "Render the instrument to shipped sample data before Amiga playback."
                ))
            default:
                break
        }

        return TargetInstrumentReport(
            id: wavetable.id,
            index: index,
            name: wavetable.name,
            mode: mode,
            usedNoteCount: uses.usedMIDINotes.count,
            maxEffectiveSampleRate: maxRate,
            chipRAMBytes: compiledAsset.frames.count,
            findings: findings
        )
    }

    fileprivate static func wavetableMaximumEffectiveSampleRate(
        _ wavetable: WavetableInstrument,
        uses: InstrumentUse,
        profile: TargetProfile
    ) -> Double? {
        guard !uses.entries.isEmpty else { return nil }
        let macro = WavetableMacroCompiler.compile(wavetable)
        let minimumPeriodScale = max(
            1,
            macro.entries.map(\.periodScale).min()
                ?? WavetableTickMacro.Entry.unityPeriodScale
        )
        return uses.entries.map { use in
            let tunedPeriod = Double(use.amigaPeriod ?? use.note.amigaPeriod)
                * pow(
                    2.0,
                    -(wavetable.tuningSemitones
                        + Double(use.extraSemitonePeak)
                        + (Double(wavetable.variance.pitchCents) / 100.0)) / 12.0
                )
            let effectivePeriod = tunedPeriod
                * Double(minimumPeriodScale)
                / Double(WavetableTickMacro.Entry.unityPeriodScale)
            return profile.videoStandard.paulaClock / max(1, effectivePeriod)
                * Double(wavetable.frameSize)
                / Double(OCSWavetableExportLayout.periodReferenceFrameSize)
        }.max()
    }

    private static func wavetableMode(_ wavetable: WavetableInstrument) -> TargetInstrumentPlaybackMode {
        // Since the host-only noise burst was removed (2026-07-20), every
        // wavetable program is expressible by the 50 Hz tick macro.
        guard WavetableMacroCompiler.hasChipModulation(wavetable) else {
            return .liveMacro
        }
        return .quantizedLiveMacro
    }

    private static func effectiveSampleRate(sample: SampleInstrument, use: InstrumentUseEntry, profile: TargetProfile) -> Double {
        if sample.source?.kind == .importedMOD, let amigaPeriod = use.amigaPeriod, amigaPeriod > 0 {
            return profile.videoStandard.paulaClock / Double(amigaPeriod)
        }

        let semitones = Double(use.note.midiNote - sample.rootNote.midiNote + use.extraSemitonePeak)
            + (Double(sample.finetune) / 128.0)
            + (Double(sample.fineTuneCents) / 100.0)
            + (Double(sample.variance.pitchCents) / 100.0)
        return sample.metadata.sampleRate * pow(2.0, semitones / 12.0)
    }

    fileprivate static func instrumentUses(in song: PaulincheSong) -> [Int: InstrumentUse] {
        var uses: [Int: InstrumentUse] = [:]
        var currentInstrumentByChannel = Array<Int?>(repeating: nil, count: max(1, song.channelCount))
        let patternsByID = Dictionary(uniqueKeysWithValues: song.patterns.map { ($0.id, $0) })

        for order in song.orders {
            guard let pattern = patternsByID[order.patternID] else { continue }
            for row in pattern.rows {
                for channel in 0..<min(row.cells.count, currentInstrumentByChannel.count) {
                    let cell = row.cells[channel]
                    if let instrument = cell.instrument, song.instruments.indices.contains(instrument) {
                        currentInstrumentByChannel[channel] = instrument
                    }
                    guard let note = cell.note,
                          let instrument = currentInstrumentByChannel[channel],
                          song.instruments.indices.contains(instrument)
                    else { continue }
                    uses[instrument, default: InstrumentUse()].insert(InstrumentUseEntry(
                        note: note,
                        amigaPeriod: cell.amigaPeriod,
                        extraSemitonePeak: arpeggioPeak(for: cell.effect)
                    ))
                }
            }
        }
        return uses
    }

    private static func arpeggioPeak(for effect: EffectCommand?) -> Int {
        guard let effect, effect.code.uppercased() == "0" else { return 0 }
        return max(Int(effect.argument >> 4), Int(effect.argument & 0x0f))
    }

    private static func estimateSongDataBytes(_ song: PaulincheSong) -> Int {
        let rowBytes = song.patterns.reduce(0) { total, pattern in
            total + pattern.rows.reduce(0) { rowTotal, row in
                rowTotal + (row.cells.count * compactCellBytes)
            }
        }
        return WavetablePatternTimbre.macroBytes(song: song)
            + song.instruments.reduce(0) { total, instrument in
                guard case let .wavetable(wave) = instrument,
                      wave.synthProgram.timbreClock == .note,
                      wave.synthProgram.stepSequence.isEnabled else { return total }
                let resolved = wave.resolvingBeatSyncedRates(ticksPerBeat: PlaybackTiming.ticksPerBeat(baseSpeed: song.speed, groove: song.groove))
                return total + 8 + WavetableMacroCompiler.sequenceEntryCount(for: resolved) * 6
            }
            + SongBankModulationPlan.exportBytes(song: song)
            + perPatternBytes * song.patterns.count
            + rowBytes
            + song.orders.count
            + song.instruments.count * 32
    }

    private static func estimateCPU(
        song: PaulincheSong,
        instruments: [TargetInstrumentReport],
        profile: TargetProfile
    ) -> TargetCPUEstimate {
        let modeByInstrument = Dictionary(uniqueKeysWithValues: instruments.map { ($0.index, $0.mode) })
        let patternsByID = Dictionary(uniqueKeysWithValues: song.patterns.map { ($0.id, $0) })
        let channelCount = max(1, song.channelCount)
        var selectedInstrumentByChannel = Array<Int?>(repeating: nil, count: channelCount)
        var activeModeByChannel = Array<TargetInstrumentPlaybackMode?>(repeating: nil, count: channelCount)
        var roughLines = 3.0

        for order in song.orders {
            guard let pattern = patternsByID[order.patternID] else { continue }
            for row in pattern.rows {
                for channel in 0..<min(channelCount, row.cells.count) {
                    let cell = row.cells[channel]
                    if let instrument = cell.instrument, song.instruments.indices.contains(instrument) {
                        selectedInstrumentByChannel[channel] = instrument
                    }
                    guard cell.note != nil,
                          let instrument = selectedInstrumentByChannel[channel]
                    else { continue }
                    activeModeByChannel[channel] = modeByInstrument[instrument]
                }

                let activeModes = activeModeByChannel.compactMap { $0 }.filter { $0 != .unused }
                let liveMacroCount = activeModes.filter { $0 == .liveMacro }.count
                let quantizedCount = activeModes.filter { $0 == .quantizedLiveMacro }.count
                let rowLines = 3.0
                    + min(4.0, Double(activeModes.count) * 0.35)
                    + Double(liveMacroCount) * liveMacroRasterCost
                    + Double(quantizedCount) * quantizedLiveRasterCost
                roughLines = max(roughLines, rowLines)
            }
        }
        return TargetCPUEstimate(
            worstRasterLines: min(99, roughLines),
            budgetRasterLines: profile.playerRasterLineBudget,
            confidence: "rough model"
        )
    }

    private static func formatBytes(_ bytes: Int) -> String {
        if bytes >= 1_024 * 1_024 {
            return String(format: "%.1f MB", Double(bytes) / Double(1_024 * 1_024))
        }
        return String(format: "%.0f KB", Double(bytes) / 1_024.0)
    }

    private static func formatHertz(_ hertz: Double) -> String {
        String(format: "%.1f kHz", hertz / 1_000.0)
    }
}

private struct InstrumentUse: Equatable {
    var entries: Set<InstrumentUseEntry> = []

    var usedMIDINotes: Set<Int> {
        Set(entries.map { $0.note.midiNote })
    }

    mutating func insert(_ entry: InstrumentUseEntry) {
        entries.insert(entry)
    }
}

private struct InstrumentUseEntry: Hashable {
    var note: Note
    var amigaPeriod: UInt16?
    var extraSemitonePeak: Int
}
