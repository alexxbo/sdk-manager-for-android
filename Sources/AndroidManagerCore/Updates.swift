import Foundation

/// A Semantic Versioning 2.0 version, enough to order this project's own tags (1.0.0-alpha.10 > 1.0.0-alpha.9).
public struct SemVer: Comparable, Sendable, Equatable, CustomStringConvertible {
    public enum Identifier: Sendable, Equatable { case number(Int), text(String) }

    public let major: Int, minor: Int, patch: Int
    public let pre: [Identifier]

    public var isPreRelease: Bool { !pre.isEmpty }

    /// Accepts a leading "v" (the tags have one). Build metadata after "+" does not take part in the order, so it is dropped.
    public init?(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("v") { s.removeFirst() }
        if let plus = s.firstIndex(of: "+") { s = String(s[..<plus]) }
        var core = s
        var preText: String?
        if let dash = s.firstIndex(of: "-") {
            core = String(s[..<dash])
            preText = String(s[s.index(after: dash)...])
        }
        let nums = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard nums.count == 3, let a = nums[0], let b = nums[1], let c = nums[2], a >= 0, b >= 0, c >= 0 else { return nil }
        major = a; minor = b; patch = c
        if let preText {
            let parts = preText.split(separator: ".", omittingEmptySubsequences: false)
            guard !parts.isEmpty, !parts.contains(where: \.isEmpty) else { return nil }
            pre = parts.map { p in Int(p).map(Identifier.number) ?? .text(String(p)) }
        } else {
            pre = []
        }
    }

    public var description: String {
        let base = "\(major).\(minor).\(patch)"
        guard isPreRelease else { return base }
        return base + "-" + pre.map { i -> String in
            switch i { case .number(let n): return String(n); case .text(let t): return t }
        }.joined(separator: ".")
    }

    public static func < (l: SemVer, r: SemVer) -> Bool {
        if (l.major, l.minor, l.patch) != (r.major, r.minor, r.patch) { return (l.major, l.minor, l.patch) < (r.major, r.minor, r.patch) }
        // A version without a pre-release part is newer than the same numbers with one.
        if l.pre.isEmpty || r.pre.isEmpty { return !l.pre.isEmpty && r.pre.isEmpty }
        for (a, b) in zip(l.pre, r.pre) where a != b {
            switch (a, b) {
            case (.number(let x), .number(let y)): return x < y
            case (.number, .text): return true
            case (.text, .number): return false
            case (.text(let x), .text(let y)): return x < y
            }
        }
        return l.pre.count < r.pre.count
    }
}

public struct Release: Codable, Sendable, Equatable {
    public let tag: String
    public let prerelease: Bool
    public let url: String
    public var version: SemVer? { SemVer(tag) }
}

public enum UpdateCheck {
    public static let releasesURL = "https://api.github.com/repos/alexxbo/sdk-manager-for-android/releases?per_page=20"
    /// With a day between checks, a release that came out minutes after one stayed hidden until the next day; an hour
    /// keeps repeated launches well under GitHub's 60 unauthenticated requests an hour.
    public static let interval: TimeInterval = 3600
    /// How often a running app looks whether a check is due. Shorter than `interval`, because a check that failed (offline,
    /// or a Mac just woken) is not stored and is tried again at the next look: at most 12 requests an hour.
    public static let pollInterval: TimeInterval = 300

    /// Drafts are not public, so they are skipped. A tag that is not a version is skipped as well.
    public static func parse(_ data: Data) -> [Release]? {
        struct Item: Decodable { let tag_name: String; let draft: Bool; let prerelease: Bool; let html_url: String }
        guard let items = try? JSONDecoder().decode([Item].self, from: data) else { return nil }
        return items.filter { !$0.draft && SemVer($0.tag_name) != nil }.map { Release(tag: $0.tag_name, prerelease: $0.prerelease, url: $0.html_url) }
    }

    /// The newest release above `current`. A pre-release is offered only to someone who runs one: a stable install
    /// should not be moved onto a build the project itself calls a pre-release.
    public static func newest(above current: SemVer, in releases: [Release]) -> Release? {
        releases
            .compactMap { r in r.version.map { (r, $0) } }
            .filter { $0.1 > current && (current.isPreRelease || !$0.0.prerelease && !$0.1.isPreRelease) }
            .max { $0.1 < $1.1 }?.0
    }

    public static func isDue(lastCheck: Date?, now: Date = Date()) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= interval || lastCheck > now
    }
}

/// The last successful check and the releases it returned, so a notice survives a restart within the interval.
public struct UpdateStore: Codable, Sendable {
    public var checkedAt: Date
    public var releases: [Release]

    public init(checkedAt: Date, releases: [Release]) { self.checkedAt = checkedAt; self.releases = releases }

    static func file(_ dir: URL) -> URL { dir.appendingPathComponent("update-check.json") }

    public static func load(supportDir: URL) -> UpdateStore? {
        guard let d = try? Data(contentsOf: file(supportDir)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(UpdateStore.self, from: d)
    }

    public func save(supportDir: URL) throws {
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(self).write(to: Self.file(supportDir), options: .atomic)
    }
}

/// How a Homebrew cask is named: `alexxbo/tap/sdk-manager-for-android`.
public struct BrewCask: Sendable, Equatable {
    public let tap: String
    public let token: String
    public var fullName: String { "\(tap)/\(token)" }

    public static let release = BrewCask(tap: "alexxbo/tap", token: "sdk-manager-for-android")

    public init(tap: String, token: String) { self.tap = tap; self.token = token }

    /// AM_CASK=<owner>/<tap>/<token> points the update flow at a scratch tap for a test run.
    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> BrewCask {
        guard let v = environment["AM_CASK"] else { return .release }
        let p = v.split(separator: "/").map(String.init)
        return p.count == 3 ? BrewCask(tap: "\(p[0])/\(p[1])", token: p[2]) : .release
    }
}

public enum InstallKind: Sendable, Equatable {
    /// Installed by `brew install --cask`; `brew` is the executable of the prefix that holds the receipt.
    case tap(brew: String)
    case dmg
}

public enum InstallDetector {
    public static let prefixes = ["/opt/homebrew", "/usr/local"]

    /// A tap install has a Homebrew receipt for this cask whose source tap matches, and the running bundle is the one
    /// the cask placed: its file name is an app the receipt lists, in the cask's appdir. A copy dragged somewhere else,
    /// built locally, or kept beside the installed one ("... 2.app") is not what brew upgrades.
    public static func detect(bundlePath: String, cask: BrewCask = .release, prefixes: [String] = prefixes) -> InstallKind {
        let fm = FileManager.default
        for prefix in prefixes {
            let meta = URL(fileURLWithPath: prefix).appendingPathComponent("Caskroom/\(cask.token)/.metadata")
            guard let data = try? Data(contentsOf: meta.appendingPathComponent("INSTALL_RECEIPT.json")),
                  let receipt = try? JSONDecoder().decode(Receipt.self, from: data), receipt.source?.tap == cask.tap else { continue }
            let brew = URL(fileURLWithPath: prefix).appendingPathComponent("bin/brew").path
            guard fm.isExecutableFile(atPath: brew) else { continue }
            let config = (try? Data(contentsOf: meta.appendingPathComponent("config.json"))).flatMap { try? JSONDecoder().decode(CaskConfig.self, from: $0) }
            let appdir = config?.explicit?.appdir ?? config?.default?.appdir ?? "/Applications"
            let bundle = URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath()
            guard receipt.appNames.contains(bundle.lastPathComponent) else { continue }
            if URL(fileURLWithPath: appdir).resolvingSymlinksInPath().path == bundle.deletingLastPathComponent().path { return .tap(brew: brew) }
        }
        return .dmg
    }

    private struct Receipt: Decodable {
        struct Source: Decodable { let tap: String? }
        struct Artifact: Decodable { let app: [String]? }
        let source: Source?
        let uninstall_artifacts: [Artifact]?
        var appNames: [String] { (uninstall_artifacts ?? []).flatMap { $0.app ?? [] } }
    }
    private struct CaskConfig: Decodable {
        struct Dirs: Decodable { let appdir: String? }
        let `default`: Dirs?
        let explicit: Dirs?
    }
}

/// The steps of `Update and restart`, run in the operation dialog.
public enum BrewUpdate {
    public enum Failure: Error, Equatable { case failed(String), notYetPublished(running: String) }

    /// `brew update` first, so a release the tap received minutes ago is seen; `HOMEBREW_NO_AUTO_UPDATE` then stops the
    /// upgrade from updating a second time. Returns the version of the bundle brew left in place.
    public static func run(brew: String, cask: BrewCask, bundle: URL, running: SemVer, environment: [String: String],
                           onLine: @escaping @Sendable (String) -> Void) async throws -> SemVer {
        var env = environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        onLine("$ brew update")
        let up = await Runner.run(brew, ["update"], environment: env, onLine: onLine)
        guard up.exitCode == 0 else { throw Failure.failed("brew update failed (exit \(up.exitCode)). The app was not changed.") }
        onLine("$ brew upgrade --cask \(cask.fullName)")
        let ug = await Runner.run(brew, ["upgrade", "--cask", cask.fullName], environment: env, onLine: onLine)
        guard ug.exitCode == 0 else { throw Failure.failed("brew upgrade failed (exit \(ug.exitCode)). See the log above.") }
        guard let now = installedVersion(bundle: bundle), now > running else { throw Failure.notYetPublished(running: running.description) }
        // Homebrew quarantines every download, so without this macOS asks to allow the new copy again at its first launch.
        onLine("$ xattr -dr com.apple.quarantine")
        let x = await Runner.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", bundle.path], onLine: onLine)
        if x.exitCode != 0 { onLine("Could not clear the quarantine mark; macOS may ask to open the new copy.") }
        return now
    }

    public static func installedVersion(bundle: URL) -> SemVer? {
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        guard let d = NSDictionary(contentsOf: plist), let v = d["CFBundleShortVersionString"] as? String else { return nil }
        return SemVer(v)
    }
}
