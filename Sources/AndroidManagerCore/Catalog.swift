import Foundation

public enum CatalogTab: String, Sendable { case platforms, tools }

public struct CatalogEntry: Identifiable, Hashable, Sendable {
    public var id: String { path + "@" + version }
    public let path: String
    public let version: String
    public let title: String
    public let channel: Channel
    public var installed: InstalledPackage?
    public var updateTo: String?
    public var obsolete: Bool { installed?.obsolete ?? false }
    public var isInstalled: Bool { installed != nil }

    /// What `android sdk install` takes: a bare path installs the newest, `path@version` a specific revision.
    public var installSpec: String { path + "@" + version }

    public init(path: String, version: String, title: String, channel: Channel, installed: InstalledPackage?, updateTo: String? = nil) {
        self.path = path; self.version = version; self.title = title; self.channel = channel
        self.installed = installed; self.updateTo = updateTo
    }
}

public struct CatalogGroup: Identifiable, Sendable {
    public var id: String { title }
    public let title: String
    public var entries: [CatalogEntry]
}

public enum Catalog {
    /// Joins the CLI's repository listing with the disk scan. An installed package the repository no
    /// longer offers (the obsolete `tools`, a withdrawn revision) still gets a row.
    public static func build(available: [ListedPackage], installed: [InstalledPackage]) -> [CatalogEntry] {
        var byPath: [String: [InstalledPackage]] = [:]
        for p in installed { byPath[p.path, default: []].append(p) }
        var matched = Set<String>()
        var entries: [CatalogEntry] = []
        for l in available {
            let hit = byPath[l.path]?.first { VersionOrder.compare($0.version, l.version) == .orderedSame }
            if let hit { matched.insert(hit.path + "@" + hit.version) }
            entries.append(CatalogEntry(path: l.path, version: l.version, title: l.description, channel: l.channel, installed: hit))
        }
        for p in installed where !matched.contains(p.path + "@" + p.version) {
            entries.append(CatalogEntry(path: p.path, version: p.version, title: p.displayName, channel: .stable, installed: p))
        }
        // An installed row has an update when the repository holds a higher stable revision of the same path.
        for i in entries.indices where entries[i].isInstalled {
            let cur = entries[i].version
            let newer = entries.filter { $0.path == entries[i].path && $0.channel == .stable && VersionOrder.compare($0.version, cur) == .orderedDescending && !$0.isInstalled }
            if let best = newer.max(by: { VersionOrder.compare($0.version, $1.version) == .orderedAscending }) { entries[i].updateTo = best.version }
        }
        return entries
    }

    /// The installed packages for which the list holds a newer stable revision: the rows the main window offers to update.
    public static func updates(available: [ListedPackage], installed: [InstalledPackage]) -> [CatalogEntry] {
        build(available: available, installed: installed).filter { $0.updateTo != nil && !$0.obsolete }
    }

    public static func tab(of path: String) -> CatalogTab {
        let head = path.split(separator: "/").first.map(String.init) ?? path
        return ["platforms", "sources", "system-images", "add-ons"].contains(head) ? .platforms : .tools
    }

    /// "android-36", "android-34-ext10", "android-canary-2026…" -> the API label the IDE groups by.
    static func apiLabel(_ path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return "Other" }
        var key = parts[1]
        if parts[0] == "add-ons" {
            key = key.split(separator: "-").last.map { "android-\($0)" } ?? key
        }
        if key.hasPrefix("android-canary") { return "Android CANARY Preview " + key.dropFirst("android-canary-".count) }
        if key.hasPrefix("android-") { return "Android API " + key.dropFirst("android-".count) }
        return key
    }

    static func toolGroup(_ path: String) -> String {
        switch path.split(separator: "/").first.map(String.init) ?? path {
        case "build-tools": return "Android SDK Build-Tools"
        case "cmdline-tools": return "Android SDK Command-line Tools"
        case "ndk", "ndk-bundle": return "NDK"
        case "cmake": return "CMake"
        case "emulator": return "Android Emulator"
        case "platform-tools": return "Android SDK Platform-Tools"
        case "extras": return "Extras"
        case "skiaparser": return "Skia Parser"
        case "build": return "Android CLI Build Assets"
        case "tools": return "Android SDK Tools (obsolete)"
        default: return "Other"
        }
    }

    public struct Filter: Sendable {
        public var hideObsolete = true
        public var showDetails = false
        public var channel: Channel = .stable
        public init() {}
    }

    /// Visible rows for a tab. Without package details only the packages an IDE user decides on are shown:
    /// installed ones plus the newest of each path family; system images and sources stay under details.
    public static func groups(_ all: [CatalogEntry], tab: CatalogTab, filter: Filter) -> [CatalogGroup] {
        var rows = all.filter { Self.tab(of: $0.path) == tab }
        rows = rows.filter { $0.isInstalled || $0.channel <= filter.channel }
        if filter.hideObsolete { rows = rows.filter { !$0.obsolete } }
        if !filter.showDetails {
            let head: (CatalogEntry) -> String = { $0.path.split(separator: "/").first.map(String.init) ?? $0.path }
            if tab == .platforms { rows = rows.filter { head($0) == "platforms" || $0.isInstalled } }
            else {
                let families = Dictionary(grouping: rows) { family($0.path) }
                rows = families.values.flatMap { fam -> [CatalogEntry] in
                    guard let newest = fam.filter({ !$0.isInstalled }).max(by: { VersionOrder.compare($0.version, $1.version) == .orderedAscending }) else { return fam }
                    return fam.filter { $0.isInstalled || $0.id == newest.id }
                }
            }
        }
        let keyed = Dictionary(grouping: rows) { tab == .platforms ? apiLabel($0.path) : toolGroup($0.path) }
        let sorted = keyed.map { CatalogGroup(title: $0.key, entries: $0.value.sorted(by: order)) }
        return tab == .platforms ? sorted.sorted(by: platformOrder) : sorted.sorted { $0.title < $1.title }
    }

    /// Newest API first. Groups that share an API number ("Android API 34", "34-ext8" … "34-ext12") are ordered by title,
    /// or they would follow the dictionary's hash seed, which changes on every launch. The numeric comparison puts ext8
    /// before ext10.
    static func platformOrder(_ a: CatalogGroup, _ b: CatalogGroup) -> Bool {
        let (ka, kb) = (numericKey(a.title), numericKey(b.title))
        if ka != kb { return ka > kb }
        return a.title.compare(b.title, options: .numeric) == .orderedAscending
    }

    /// Side-by-side packages (one directory per version) share a family; every other path is its own.
    static func family(_ path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        return parts.count >= 2 && ["build-tools", "cmake", "ndk", "cmdline-tools"].contains(parts[0]) ? parts[0] : path
    }

    static func numericKey(_ s: String) -> Double {
        let digits = s.split(whereSeparator: { !$0.isNumber && $0 != "." }).first.flatMap { Double($0) } ?? 0
        return s.contains("CANARY") ? 1000 + digits / 1e9 : digits
    }

    static func order(_ a: CatalogEntry, _ b: CatalogEntry) -> Bool {
        let (pa, pb) = (a.path.split(separator: "/").first.map(String.init) ?? "", b.path.split(separator: "/").first.map(String.init) ?? "")
        if pa != pb { return pa == "platforms" || (pb != "platforms" && pa < pb) }
        if a.path != b.path { return a.path > b.path }
        return VersionOrder.compare(a.version, b.version) == .orderedDescending
    }
}
