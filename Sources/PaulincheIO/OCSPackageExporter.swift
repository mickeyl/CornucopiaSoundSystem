import Foundation
import PaulincheCore

public enum OCSPackageExporter {
    public enum ExportError: Error, CustomStringConvertible {
        case missingPackage
        case missingInstrument(Int)
        case unsupportedInstrument(Int)
        case unsupportedChannelCount(Int)
        case unsupportedSoundTarget(SoundTarget)

        public var description: String {
            switch self {
                case .missingPackage:
                    "missing compiled OCS package"
                case let .missingInstrument(index):
                    "missing source instrument \(index + 1)"
                case let .unsupportedInstrument(index):
                    "unsupported source instrument \(index + 1)"
                case let .unsupportedSoundTarget(target):
                    "OCS export cannot write a song for the \(target.rawValue) sound target"
                case let .unsupportedChannelCount(count):
                    "OCS export supports at most \(TargetProfile.maximumOCSChannels) channels; this song has \(count). It can still be played and edited on macOS."
            }
        }
    }

    public static func export(_ result: TargetLabCompilationResult, to outputURL: URL) throws -> OCSPackageManifest {
        try validateSoundTarget(result)
        try validateChannelCount(result)
        guard let package = result.package else { throw ExportError.missingPackage }

        let fileManager = FileManager.default
        let stagingURL = outputURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(outputURL.lastPathComponent).tmp-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: stagingURL) }

        try fileManager.createDirectory(at: stagingURL, withIntermediateDirectories: true)
        let samplesURL = stagingURL.appendingPathComponent("samples", isDirectory: true)
        try fileManager.createDirectory(at: samplesURL, withIntermediateDirectories: true)

        let sampleFiles = try package.sampleAssets.map { asset in
            try writeSampleAsset(asset, from: result.preparedSong, samplesURL: samplesURL)
        }

        let eventStream = OCSEventStream(song: result.preparedSong)
        let eventPath = "events.json"
        try writeJSON(eventStream, to: stagingURL.appendingPathComponent(eventPath))

        let manifest = OCSPackageManifest(
            formatVersion: 1,
            package: package,
            sampleFiles: sampleFiles,
            eventFile: eventPath
        )
        try writeJSON(manifest, to: stagingURL.appendingPathComponent("manifest.json"))

        if fileManager.fileExists(atPath: outputURL.path) {
            try fileManager.removeItem(at: outputURL)
        }
        try fileManager.moveItem(at: stagingURL, to: outputURL)
        return manifest
    }

    static func validateSoundTarget(_ result: TargetLabCompilationResult) throws {
        guard result.preparedSong.soundTarget == .amigaOCS else {
            throw ExportError.unsupportedSoundTarget(result.preparedSong.soundTarget)
        }
    }

    /// Validate both sources, including manually assembled compilation results.
    static func validateChannelCount(_ result: TargetLabCompilationResult) throws {
        let count = max(result.preparedSong.channelCount, result.package?.channelCount ?? 0)
        guard count <= TargetProfile.maximumOCSChannels else {
            throw ExportError.unsupportedChannelCount(count)
        }
    }

    private static func writeSampleAsset(
        _ asset: CompiledOCSSampleAsset,
        from song: PaulincheSong,
        samplesURL: URL
    ) throws -> OCSPackageSampleFile {
        guard song.instruments.indices.contains(asset.sourceInstrumentIndex) else {
            throw ExportError.missingInstrument(asset.sourceInstrumentIndex)
        }

        let frames: [Float]
        let loop: OCSPackageSampleLoop?
        let wavetableBodyOffsetBytes: Int?
        let wavetableFrameSize: Int?
        let wavetablePeriodScale: Double?
        var wavetableFrameOffsets: [Int]?
        switch song.instruments[asset.sourceInstrumentIndex] {
            case .sid:
                throw ExportError.unsupportedInstrument(asset.sourceInstrumentIndex)
            case let .sample(sample):
                frames = sample.frames
                wavetableBodyOffsetBytes = nil
                wavetableFrameSize = nil
                wavetablePeriodScale = nil
                loop = sample.loop.map { sampleLoop in
                    OCSPackageSampleLoop(
                        startFrame: sampleLoop.startFrame,
                        lengthFrames: max(0, sampleLoop.endFrame - sampleLoop.startFrame)
                    )
                }
            case let .wavetable(wavetable):
                guard asset.role == .wavetableFrames else {
                    return OCSPackageSampleFile(
                        assetID: asset.id,
                        path: "",
                        role: asset.role,
                        byteCount: 0,
                        sourceSampleRate: asset.sourceSampleRate,
                        loop: nil,
                        wavetableBodyOffsetBytes: nil,
                        wavetableFrameSize: nil,
                        wavetablePeriodScale: nil
                    )
                }
                let layout = asset.wavetableLayout ?? OCSWavetableExportLayout(
                    sourceFrameSize: wavetable.frameSize,
                    targetFrameSize: wavetable.frameSize
                )
                let adapted = OCSWavetableAdapter.adapted(wavetable, layout: layout)
                let compiled = WavetableHybridCompiler.compile(
                    adapted,
                    bank: OCSWavetableAdapter.bankFrames(wavetable, layout: layout)
                )
                frames = compiled.frames
                loop = nil
                wavetableBodyOffsetBytes = compiled.bodyOffsetBytes > 0 ? compiled.bodyOffsetBytes : nil
                wavetableFrameSize = layout.targetFrameSize
                wavetablePeriodScale = layout.periodScale
                wavetableFrameOffsets = layout.frameOffsets
        }

        let fileName = "\(String(format: "%02d", asset.sourceInstrumentIndex + 1))-\(sanitizedFileStem(asset.name)).s8"
        let path = "samples/\(fileName)"
        let data = Data(frames.map(pcm8Byte))
        try data.write(to: samplesURL.appendingPathComponent(fileName), options: [.atomic])
        return OCSPackageSampleFile(
            assetID: asset.id,
            path: path,
            role: asset.role,
            byteCount: data.count,
            sourceSampleRate: asset.sourceSampleRate,
            loop: loop,
            wavetableBodyOffsetBytes: wavetableBodyOffsetBytes,
            wavetableFrameSize: wavetableFrameSize,
            wavetablePeriodScale: wavetablePeriodScale,
            wavetableFrameOffsets: wavetableFrameOffsets
        )
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: [.atomic])
    }

    private static func pcm8Byte(_ value: Float) -> UInt8 {
        let clamped = min(1, max(-1, value))
        let signed = Int8(max(-128, min(127, Int((clamped * 127).rounded()))))
        return UInt8(bitPattern: signed)
    }

    private static func sanitizedFileStem(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scalars = name.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? Character(scalar) : "-"
        }
        let stem = String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return stem.isEmpty ? "asset" : String(stem.prefix(80))
    }
}

public struct OCSPackageManifest: Codable, Equatable, Sendable {
    public var formatVersion: Int
    public var package: CompiledOCSPackage
    public var sampleFiles: [OCSPackageSampleFile]
    public var eventFile: String

    public init(
        formatVersion: Int,
        package: CompiledOCSPackage,
        sampleFiles: [OCSPackageSampleFile],
        eventFile: String
    ) {
        self.formatVersion = formatVersion
        self.package = package
        self.sampleFiles = sampleFiles
        self.eventFile = eventFile
    }
}

public struct OCSPackageSampleFile: Codable, Equatable, Sendable {
    public var assetID: UUID
    public var path: String
    public var role: CompiledOCSSampleAssetRole
    public var byteCount: Int
    public var sourceSampleRate: Double?
    public var loop: OCSPackageSampleLoop?
    /// Byte offset of frame zero in a combined hybrid PCM-prelude + frame-bank
    /// asset. Nil for ordinary samples and pure wavetables.
    public var wavetableBodyOffsetBytes: Int?
    /// Number of PCM bytes in the target's compiled single-cycle frame.
    public var wavetableFrameSize: Int?
    /// Period multiplier compensating a target frame smaller than the source
    /// frame, so the emitted waveform keeps the document oscillator pitch.
    public var wavetablePeriodScale: Double?
    /// Byte offset of every frame inside the bank when the bank is one
    /// shared window source; nil for contiguous frame copies.
    public var wavetableFrameOffsets: [Int]?

    public init(
        assetID: UUID,
        path: String,
        role: CompiledOCSSampleAssetRole,
        byteCount: Int,
        sourceSampleRate: Double?,
        loop: OCSPackageSampleLoop?,
        wavetableBodyOffsetBytes: Int? = nil,
        wavetableFrameSize: Int? = nil,
        wavetablePeriodScale: Double? = nil,
        wavetableFrameOffsets: [Int]? = nil
    ) {
        self.assetID = assetID
        self.path = path
        self.role = role
        self.byteCount = max(0, byteCount)
        self.sourceSampleRate = sourceSampleRate
        self.loop = loop
        self.wavetableBodyOffsetBytes = wavetableBodyOffsetBytes.map { max(0, $0) }
        self.wavetableFrameSize = wavetableFrameSize.map { max(2, $0) & ~1 }
        self.wavetablePeriodScale = wavetablePeriodScale.map { max(0.000_001, $0) }
        self.wavetableFrameOffsets = wavetableFrameOffsets
    }
}

public struct OCSPackageSampleLoop: Codable, Equatable, Sendable {
    public var startFrame: Int
    public var lengthFrames: Int

    public init(startFrame: Int, lengthFrames: Int) {
        self.startFrame = max(0, startFrame)
        self.lengthFrames = max(0, lengthFrames)
    }
}

public struct OCSEventStream: Codable, Equatable, Sendable {
    public var channelCount: Int
    public var orders: [Int]
    public var patterns: [OCSPatternEvents]

    public init(song: PaulincheSong) {
        self.channelCount = song.channelCount
        self.orders = song.orders.map(\.patternID)
        self.patterns = song.patterns
            .sorted { $0.id < $1.id }
            .map(OCSPatternEvents.init(pattern:))
    }
}

public struct OCSPatternEvents: Codable, Equatable, Sendable {
    public var id: Int
    public var rows: [OCSRowEvents]

    public init(pattern: Pattern) {
        self.id = pattern.id
        self.rows = pattern.rows.map(OCSRowEvents.init(row:))
    }
}

public struct OCSRowEvents: Codable, Equatable, Sendable {
    public var cells: [OCSCellEvent]

    public init(row: PatternRow) {
        self.cells = row.cells.map(OCSCellEvent.init(cell:))
    }
}

public struct OCSCellEvent: Codable, Equatable, Sendable {
    public var noteMIDINote: Int?
    public var instrument: Int?
    public var amigaPeriod: UInt16?
    public var volume: UInt8?
    public var effectCode: String?
    public var effectArgument: UInt8?
    public var exactTonePortamentoRate: Double?

    public init(cell: PatternCell) {
        self.noteMIDINote = cell.note?.midiNote
        self.instrument = cell.instrument
        self.amigaPeriod = cell.amigaPeriod
        self.volume = cell.volume
        self.effectCode = cell.effect?.code
        self.effectArgument = cell.effect?.argument
        self.exactTonePortamentoRate = cell.effect?.exactTonePortamentoRate
    }
}
