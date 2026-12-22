import Foundation

/// What the build files under the projects folder ask the SDK for.
public struct ProjectUsage: Codable, Sendable, Equatable {
    public var compileSdks: Set<String> = []
    public var buildTools: Set<String> = []
    public var ndks: Set<String> = []
    /// nil in a scan saved before wrapper files were read: no Gradle version can be called unused from it.
    public var gradleVersions: Set<String>?
    public var filesScanned = 0
    public var projects: Int = 0

    public init() {}
}

public struct ScanResult: Codable, Sendable, Equatable {
    public var date: Date
    public var root: String
    public var usage: ProjectUsage
}

public enum ProjectScanner {
    static let skipDirs: Set<String> = ["node_modules", "build", ".git", "Pods", ".gradle", ".idea", "intermediates", "DerivedData", ".build", "venv", ".venv", "vendor"]
    static let buildFiles: Set<String> = ["build.gradle", "build.gradle.kts", "libs.versions.toml", "gradle.properties", "local.properties", "gradle-wrapper.properties"]

    private static let keyRe = try! NSRegularExpression(
        pattern: #"\b(compileSdkVersion|compileSdk|buildToolsVersion|ndkVersion)\b\s*[=(:]?\s*["']?(?:android-)?([A-Za-z0-9._\-]+)"#)
    private static let wrapperRe = try! NSRegularExpression(pattern: #"gradle-([0-9][0-9A-Za-z.\-]*?)-(?:bin|all)\.zip"#)
    private static let releaseRe = try! NSRegularExpression(pattern: #"\brelease\(\s*(\d+)(?:\s*,\s*(\d+))?(?:\s*\)\s*\{[^}]*?\bminorApiLevel\s*=\s*(\d+))?"#)

    /// Reads one file's text. Version catalogs and properties files use the same key names as Gradle scripts.
    public static func scan(text: String, into usage: inout ProjectUsage) {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        for m in keyRe.matches(in: text, range: full) {
            let key = ns.substring(with: m.range(at: 1)), val = ns.substring(with: m.range(at: 2))
            switch key {
            case "compileSdkVersion", "compileSdk": if val.first?.isNumber == true { usage.compileSdks.insert(val) }
            case "buildToolsVersion": if val.first?.isNumber == true { usage.buildTools.insert(val) }
            case "ndkVersion": if val.first?.isNumber == true { usage.ndks.insert(val) }
            default: break
            }
        }
        if text.contains("distributionUrl") {
            for m in wrapperRe.matches(in: text, range: full) {
                usage.gradleVersions = (usage.gradleVersions ?? []).union([ns.substring(with: m.range(at: 1))])
            }
        }
        for m in releaseRe.matches(in: text, range: full) {
            let major = ns.substring(with: m.range(at: 1))
            let minorRange = [2, 3].map { m.range(at: $0) }.first { $0.location != NSNotFound }
            usage.compileSdks.insert(minorRange.map { "\(major).\(ns.substring(with: $0))" } ?? major)
        }
    }

    public static func scan(root: URL, now: Date = Date()) -> ScanResult {
        var usage = ProjectUsage()
        usage.gradleVersions = []
        let fm = FileManager.default
        var settingsDirs = Set<String>()
        if let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let u as URL in e {
                let name = u.lastPathComponent
                let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if isDir {
                    if skipDirs.contains(name) { e.skipDescendants() }
                    continue
                }
                if name.hasPrefix("settings.gradle") { settingsDirs.insert(u.deletingLastPathComponent().path) }
                guard buildFiles.contains(name), let text = try? String(contentsOf: u, encoding: .utf8) else { continue }
                usage.filesScanned += 1
                scan(text: text, into: &usage)
            }
        }
        usage.projects = settingsDirs.count
        return ScanResult(date: now, root: root.path, usage: usage)
    }
}

public struct ScanStore: Sendable {
    public let file: URL
    public init(supportDir: URL) { file = supportDir.appendingPathComponent("projects-scan.json") }

    public func load() -> ScanResult? {
        guard let d = try? Data(contentsOf: file) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(ScanResult.self, from: d)
    }

    public func save(_ r: ScanResult) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(r).write(to: file, options: .atomic)
    }
}

public struct DiskRow: Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case package = "SDK package", device = "Device", cache = "Android cache", gradle = "Gradle"
        /// Packages go through the CLI, caches and Gradle versions to the Trash; devices are managed in the Devices tab.
        public var removable: Bool { self != .device }
    }
    public var id: String { kind.rawValue + ":" + key }
    public let kind: Kind
    /// Package path or AVD name: display names repeat (system images of different API levels share one).
    public let key: String
    public let name: String
    public let detail: String
    public let sizeBytes: Int64
    public let obsolete: Bool
    /// nil when no scan result exists, or the package kind is not tied to build files.
    public let notFoundInProjects: Bool?
    /// Set only for system images: true when no device's config names the image.
    public var unusedByDevices: Bool? = nil
}

public enum DiskReport {
    public static func build(installed: [InstalledPackage], avds: [AVD], scan: ScanResult?, cleanup: [CleanupItem] = []) -> [DiskRow] {
        let used = Set(avds.map { $0.imageSysdir.trimmingCharacters(in: CharacterSet(charactersIn: "/")) })
        var rows = installed.map { p in
            DiskRow(kind: .package, key: p.path, name: p.displayName.isEmpty ? p.path : p.displayName, detail: p.path + " · " + p.version,
                    sizeBytes: p.sizeBytes, obsolete: p.obsolete, notFoundInProjects: scan.flatMap { unused(p, $0.usage) },
                    unusedByDevices: p.path.hasPrefix("system-images/") ? !used.contains(p.path) : nil)
        }
        rows += cleanup.map { c in
            DiskRow(kind: c.kind == .gradle ? .gradle : .cache, key: c.key, name: c.name, detail: c.detail, sizeBytes: c.sizeBytes, obsolete: false,
                    notFoundInProjects: c.kind == .gradle ? scan?.usage.gradleVersions.map { !$0.contains(c.key) } : nil)
        }
        rows += avds.map { DiskRow(kind: .device, key: $0.name, name: $0.displayName, detail: $0.imageLabel, sizeBytes: $0.sizeBytes, obsolete: false, notFoundInProjects: nil) }
        return rows.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    /// Only platforms, build-tools and NDKs are named by build files; for the rest the mark would mean nothing.
    static func unused(_ p: InstalledPackage, _ u: ProjectUsage) -> Bool? {
        let parts = p.path.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "platforms":
            let api = parts[1].replacingOccurrences(of: "android-", with: "")
            let bare = api.hasSuffix(".0") ? String(api.dropLast(2)) : api
            return !u.compileSdks.contains(api) && !u.compileSdks.contains(bare)
        case "build-tools": return !u.buildTools.contains(parts[1])
        case "ndk": return !u.ndks.contains(parts[1])
        default: return nil
        }
    }
}

/// What the build files name and the SDK does not hold.
public struct MissingPackages: Sendable, Equatable {
    /// The repository's rows to install.
    public var entries: [CatalogEntry] = []
    /// Named, but in no row of the package list: an unknown version, or no list loaded yet.
    public var unlisted: [String] = []
    public init() {}
    public var isEmpty: Bool { entries.isEmpty && unlisted.isEmpty }
    public var names: [String] { entries.map(\.path) + unlisted }

    public static func find(_ usage: ProjectUsage, installed: [InstalledPackage], catalog: [CatalogEntry]) -> MissingPackages {
        /// Each element is the paths that satisfy one name: platform 37 ships as android-37.0, 36 as android-36.
        let platforms = usage.compileSdks.map { api -> [String] in
            let other = api.hasSuffix(".0") ? String(api.dropLast(2)) : api.contains(".") ? nil : api + ".0"
            return [api, other].compactMap { $0.map { "platforms/android-" + $0 } }
        }
        let wanted = platforms + usage.buildTools.map { ["build-tools/" + $0] } + usage.ndks.map { ["ndk/" + $0] }
        let have = Set(installed.map(\.path))
        var out = MissingPackages()
        for paths in wanted.sorted(by: { $0[0].compare($1[0], options: .numeric) == .orderedAscending }) where have.isDisjoint(with: paths) {
            let best = catalog.filter { paths.contains($0.path) }.min {
                $0.channel != $1.channel ? $0.channel < $1.channel : VersionOrder.compare($0.version, $1.version) == .orderedDescending
            }
            // "37" and "37.0" in two projects are one package.
            if let best { if !out.entries.contains(best) { out.entries.append(best) } }
            else { out.unlisted.append(paths[0]) }
        }
        return out
    }
}
