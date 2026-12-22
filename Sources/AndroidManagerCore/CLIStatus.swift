import Foundation

/// What `android info` says about the CLI that runs.
///
/// Homebrew's `android` is only a launcher: it executes the copy in ~/.android/bin and downloads one only when that
/// folder has none. So `brew upgrade` moves `launcher_version` and leaves `version`, the CLI that actually runs, behind.
public struct CLIInfo: Equatable, Sendable {
    public let version: String
    public let launcherVersion: String?

    public init(version: String, launcherVersion: String?) { self.version = version; self.launcherVersion = launcherVersion }

    /// Lines of `key: value`; a notice about a new version can follow them.
    public static func parse(_ output: String) -> CLIInfo? {
        var values: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { values[parts[0]] = parts[1] }
        }
        return values["version"].map { CLIInfo(version: $0, launcherVersion: values["launcher_version"]) }
    }
}

public struct OutdatedCLI: Equatable, Sendable {
    public let current: String
    public let latest: String
    /// The installed launcher, when it is newer than the copy it runs.
    public let shadowed: String?
}

public enum CLIStatus {
    /// Where Google publishes the newest CLI's version; `android update` downloads from the same folder.
    public static var metadataURL: String {
        #if arch(arm64)
        "https://dl.google.com/android/cli/latest/darwin_arm64/METADATA"
        #else
        "https://dl.google.com/android/cli/latest/darwin_x86_64/METADATA"
        #endif
    }

    public static func publishedVersion(metadata: String) -> String? {
        metadata.split(whereSeparator: \.isNewline).first { $0.hasPrefix("version=") }.map { String($0.dropFirst("version=".count)) }
    }

    /// `published` is nil offline; a newer launcher alone still proves the running copy is old.
    public static func outdated(_ info: CLIInfo, published: String?) -> OutdatedCLI? {
        func newer(_ v: String?) -> String? {
            v.flatMap { VersionOrder.compare($0, info.version) == .orderedDescending ? $0 : nil }
        }
        let launcher = newer(info.launcherVersion)
        let known = [launcher, newer(published)].compactMap { $0 }
        guard let latest = known.max(by: { VersionOrder.compare($0, $1) == .orderedAscending }) else { return nil }
        return OutdatedCLI(current: info.version, latest: latest, shadowed: launcher)
    }
}
