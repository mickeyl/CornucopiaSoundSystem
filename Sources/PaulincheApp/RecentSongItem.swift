import Foundation

struct RecentSongItem: Codable, Equatable, Hashable, Identifiable {
    enum Kind: String, Codable {
        case mod
        case xm
        case s3m
        case hippel
        case tfmx
        case project
    }

    var url: URL
    var kind: Kind

    var id: String { url.path }
    var title: String { url.lastPathComponent }
    var subtitle: String { url.path }

    static func kind(for url: URL) -> Kind {
        SupportedSongFile.kind(for: url)?.recentKind ?? .project
    }
}
