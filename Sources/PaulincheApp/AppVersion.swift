import Foundation

enum AppVersion {
    static let current = "1.1.0"

    static var displayString: String {
        guard let build else { return version }
        return "\(version) (\(build))"
    }

    static var surfaceDisplayString: String {
        var components = ["Version", version]
        if let build { components.append("(\(build))") }
        if let gitShortHash { components.append(gitShortHash) }
        return components.joined(separator: " ")
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? current
    }

    private static var build: String? {
        nonemptyBundleString(forKey: "CFBundleVersion")
    }

    private static var gitShortHash: String? {
        nonemptyBundleString(forKey: "PaulincheGitShortHash")
    }

    private static func nonemptyBundleString(forKey key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.isEmpty
        else { return nil }
        return value
    }
}
