import Foundation
import PaulincheIO
import UniformTypeIdentifiers

extension UTType {
    static var amigaMOD: UTType {
        UTType(importedAs: "org.protracker.mod")
    }

    static var fastTrackerXM: UTType {
        UTType(importedAs: "org.fasttracker.xm")
    }

    static var screamTrackerS3M: UTType {
        UTType(importedAs: "org.screamtracker.s3m")
    }

    /// Jochen Hippel's Amiga modules: TFMX (`.hip`), COSO (`.hipc`) and
    /// seven-voice (`.hip7`).
    static var hippelModule: UTType {
        UTType(importedAs: "media.vanille.paulinche.hippel-module")
    }

    /// Chris Hülsbeck's TFMX songs: `mdat` files (with the `smpl` beside
    /// them), or TFHD files holding both.
    static var tfmxModule: UTType {
        UTType(importedAs: "media.vanille.paulinche.tfmx-module")
    }

    static var paulincheProject: UTType {
        UTType(exportedAs: "media.vanille.paulinche.project")
    }

    static var paulincheOCSPackage: UTType {
        UTType(exportedAs: "media.vanille.paulinche.ocs-package")
    }

    static var paulincheOCSTestProject: UTType {
        UTType(exportedAs: "media.vanille.paulinche.ocs-test")
    }

    static var paulincheC64TestProject: UTType {
        UTType(exportedAs: "media.vanille.paulinche.sid-test")
    }
}

enum SupportedSongFile: Equatable {
    case module(ModuleFormat)
    case project

    enum ModuleFormat: String, Equatable {
        case mod
        case xm
        case s3m
        case hippel
        case tfmx
    }

    static let readableContentTypes: [UTType] = [
        .paulincheProject, .amigaMOD, .fastTrackerXM, .screamTrackerS3M, .hippelModule, .tfmxModule,
    ]
    static let dropContentTypes: [UTType] = [.fileURL]

    // SID opens the Sound Lab before the user chooses what to import.
    // It isn't a project or a module for the recent-song list.
    static func opensSoundLab(_ url: URL) -> Bool {
        url.isFileURL && !url.hasDirectoryPath && url.pathExtension.lowercased() == "sid"
    }

    static func kind(for url: URL) -> SupportedSongFile? {
        switch url.pathExtension.lowercased() {
            case "paulinche":
                return .project
            case "mod":
                return .module(.mod)
            case "xm":
                return .module(.xm)
            case "s3m":
                return .module(.s3m)
            default:
                // Amiga collections name modules by prefix: `hip.Title`, `mdat.Title`.
                if HippelImporter.hasHippelFileName(url) { return .module(.hippel) }
                return TFMXImporter.hasTFMXFileName(url) ? .module(.tfmx) : nil
        }
    }

    var recentKind: RecentSongItem.Kind {
        switch self {
            case .project:
                .project
            case .module(.mod):
                .mod
            case .module(.xm):
                .xm
            case .module(.s3m):
                .s3m
            case .module(.hippel):
                .hippel
            case .module(.tfmx):
                .tfmx
        }
    }

    var actionName: String {
        switch self {
            case .project:
                "Open Project"
            case .module(.mod):
                "Import MOD"
            case .module(.xm):
                "Import XM"
            case .module(.s3m):
                "Import S3M"
            case .module(.hippel):
                "Import Hippel"
            case .module(.tfmx):
                "Import TFMX"
        }
    }

    var windowFormatLabel: String {
        switch self {
            case .project:
                ".PAULINCHE"
            case .module(.mod):
                ".MOD"
            case .module(.xm):
                ".XM"
            case .module(.s3m):
                ".S3M"
            case .module(.hippel):
                ".HIP"
            case .module(.tfmx):
                "TFMX"
        }
    }
}

enum SupportedAudioSampleFile {
    static let wavContentType = UTType(filenameExtension: "wav") ?? .audio
    static let dropContentTypes: [UTType] = [.fileURL, .url, .audio, .data]
    static let sliceEditorAutoOpenDurationThreshold: TimeInterval = 10
    /// Amiga chip RAM (512 KB–1 MB) and 8-bit mono OCS playback make anything
    /// this long impractical as an instrument sample outright — flagged in the
    /// Library browser so it's visible before import, not just after.
    static let ocsIncompatibleDurationThreshold: TimeInterval = 20

    private static let likelyExtensions: Set<String> = [
        "aac",
        "aif",
        "aifc",
        "aiff",
        "au",
        "caf",
        "flac",
        "m4a",
        "mp3",
        "snd",
        "wav",
        "wave",
    ]

    static func isLikelyAudioSample(_ url: URL) -> Bool {
        likelyExtensions.contains(url.pathExtension.lowercased())
    }

    static func isImportableAudioSample(_ url: URL) -> Bool {
        duration(of: url) != nil
    }

    static func duration(of url: URL) -> TimeInterval? {
        guard isLikelyAudioSample(url) else { return nil }
        return AudioFileProbe.duration(of: url)
    }

    static func shouldOpenSliceEditor(for url: URL) -> Bool {
        guard let duration = duration(of: url) else { return false }
        return duration >= sliceEditorAutoOpenDurationThreshold
    }
}
