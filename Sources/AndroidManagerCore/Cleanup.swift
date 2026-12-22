import Foundation

/// Folders outside the SDK that the Disk tab offers to move to the Trash.
public struct CleanupItem: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable { case androidCache, gradle }
    public var id: String { kind.rawValue + ":" + key }
    public let kind: Kind
    /// Folder name for an Android cache, Gradle version for a Gradle item.
    public let key: String
    public let name: String
    public let detail: String
    public let urls: [URL]
    public let sizeBytes: Int64
}

public enum Cleanup {
    /// Folders in ~/.android that the tools fill again on demand. Keys (adbkey), AVDs and emulator settings are not listed.
    static let androidCacheNames = ["cache", "build-cache"]

    public static func scan(home: String) -> [CleanupItem] { androidCaches(home: home) + gradleVersions(home: home) }

    public static func androidCaches(home: String) -> [CleanupItem] {
        let base = URL(fileURLWithPath: home).appendingPathComponent(".android")
        return androidCacheNames.compactMap { n in
            let u = base.appendingPathComponent(n)
            guard isDirectory(u) else { return nil }
            return CleanupItem(kind: .androidCache, key: n, name: "~/.android/" + n, detail: "Refilled by the Android tools when needed",
                               urls: [u], sizeBytes: DiskSize.allocated(u))
        }.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    /// One item per Gradle version: its downloaded distributions (bin and all), its version cache and its daemon logs.
    /// The shared dependency cache (caches/modules-2) belongs to every version and is never listed.
    public static func gradleVersions(home: String) -> [CleanupItem] {
        let gradle = URL(fileURLWithPath: home).appendingPathComponent(".gradle")
        var byVersion: [String: [(label: String, url: URL)]] = [:]
        let distRe = try! NSRegularExpression(pattern: #"^gradle-([0-9][0-9A-Za-z.\-]*?)-(?:bin|all)$"#)
        for d in children(gradle.appendingPathComponent("wrapper/dists")) {
            let n = d.lastPathComponent
            if let m = distRe.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)), let r = Range(m.range(at: 1), in: n) {
                byVersion[String(n[r]), default: []].append((("~/.gradle/wrapper/dists/" + n), d))
            }
        }
        let versionDir = try! NSRegularExpression(pattern: #"^[0-9]+(\.[0-9]+)+(-[0-9A-Za-z.\-]+)?$"#)
        for sub in ["caches", "daemon"] {
            for d in children(gradle.appendingPathComponent(sub)) {
                let n = d.lastPathComponent
                if versionDir.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) != nil { byVersion[n, default: []].append(("~/.gradle/\(sub)/" + n, d)) }
            }
        }
        return byVersion.map { v, urls in
            CleanupItem(kind: .gradle, key: v, name: "Gradle " + v, detail: urls.map(\.label).sorted().joined(separator: ", "),
                        urls: urls.map(\.url).sorted { $0.path < $1.path }, sizeBytes: urls.reduce(0) { $0 + DiskSize.allocated($1.url) })
        }.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    /// The gate for trashing: only folders below the home that the scan produced.
    public static func moveToTrash(_ items: [CleanupItem], home: String, trash: (URL) throws -> Void) throws {
        let prefix = URL(fileURLWithPath: home).resolvingSymlinksInPath().path + "/"
        for u in items.flatMap(\.urls) {
            guard u.resolvingSymlinksInPath().path.hasPrefix(prefix) else { throw CleanupError.outsideHome(u.path) }
            if FileManager.default.fileExists(atPath: u.path) { try trash(u) }
        }
    }

    /// The real Trash for the real home. A scratch HOME has no Trash of its own, so the folder goes to $HOME/.Trash
    /// and a test run never touches the person's Trash.
    public static func trasher(home: String) -> (URL) throws -> Void {
        let real = getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_dir) }
        if home == real { return { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) } }
        let bin = URL(fileURLWithPath: home).appendingPathComponent(".Trash")
        return { u in
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: u, to: bin.appendingPathComponent(UUID().uuidString.prefix(8) + "-" + u.lastPathComponent))
        }
    }

    private static func children(_ u: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []).filter(isDirectory)
    }

    private static func isDirectory(_ u: URL) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue
    }
}

public enum CleanupError: Error, LocalizedError {
    case outsideHome(String)
    public var errorDescription: String? {
        if case .outsideHome(let p) = self { return "Refused to move \(p): it is outside the home folder." }
        return nil
    }
}
