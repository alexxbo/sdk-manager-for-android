import Foundation

public enum IniFile {
    public static func parse(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            // The CLI writes `key=value`; the emulator saves the whole file as `key = value` when it changes a setting at start.
            out[line[..<eq].trimmingCharacters(in: .whitespaces)] = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    /// Replaces the key's line in place, or appends it, leaving every other line byte-for-byte.
    public static func setting(_ key: String, _ value: String, in text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        if let i = lines.firstIndex(where: { $0.hasPrefix(key + "=") }) { lines[i] = "\(key)=\(value)" }
        else {
            if lines.last == "" { lines.insert("\(key)=\(value)", at: lines.count - 1) } else { lines.append("\(key)=\(value)") }
        }
        return lines.joined(separator: "\n")
    }
}

public struct AVD: Identifiable, Hashable, Sendable {
    public var id: String { name }
    /// The name the CLI takes: the basename of the .ini file.
    public let name: String
    public let displayName: String
    public let directory: URL
    public let imageSysdir: String
    public let tag: String
    public let abi: String
    public let deviceProfile: String
    public let alwaysColdBoot: Bool
    public var sizeBytes: Int64
    public var hasQuickBootSnapshot: Bool
    public var running: Bool
    public var imageInstalled: Bool

    public var imageLabel: String {
        let parts = imageSysdir.split(separator: "/").map(String.init)
        guard parts.count >= 4 else { return imageSysdir }
        return "\(parts[1]) · \(parts[2]) · \(parts[3])"
    }
}

public enum AVDScanner {
    public static func list(env: AMEnvironment, running: Set<String>, withSizes: Bool = true) -> [AVD] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: env.avdHome, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "ini" }.compactMap { ini -> AVD? in
            let name = ini.deletingPathExtension().lastPathComponent
            let top = IniFile.parse((try? String(contentsOf: ini, encoding: .utf8)) ?? "")
            var dir = URL(fileURLWithPath: top["path"] ?? "")
            if top["path"] == nil || !fm.fileExists(atPath: dir.path) { dir = env.avdHome.appendingPathComponent(name + ".avd") }
            guard let cfgText = try? String(contentsOf: dir.appendingPathComponent("config.ini"), encoding: .utf8) else { return nil }
            let c = IniFile.parse(cfgText)
            let sysdir = c["image.sysdir.1"] ?? ""
            let snapDir = dir.appendingPathComponent("snapshots/default_boot")
            return AVD(
                name: name,
                displayName: c["avd.ini.displayname"] ?? name,
                directory: dir,
                imageSysdir: sysdir,
                tag: c["tag.id"] ?? "",
                abi: c["abi.type"] ?? "",
                deviceProfile: c["hw.device.name"] ?? "",
                alwaysColdBoot: c["fastboot.forceColdBoot"] == "yes",
                sizeBytes: withSizes ? DiskSize.allocated(dir) : 0,
                hasQuickBootSnapshot: fm.fileExists(atPath: snapDir.path),
                running: running.contains(name),
                imageInstalled: !sysdir.isEmpty && fm.fileExists(atPath: env.sdk.appendingPathComponent(sysdir).path))
        }.sorted { $0.name < $1.name }
    }
}

public enum RunningDetector {
    /// An emulator is running when a qemu process was started for it ("@name" or "-avd name"). The
    /// multiinstance.lock file stays behind after exit, so it says nothing about it.
    public static func names(fromPS output: String) -> Set<String> {
        var out = Set<String>()
        for line in output.split(whereSeparator: \.isNewline) where line.contains("qemu-system") {
            let toks = line.split(separator: " ").map(String.init)
            for (i, t) in toks.enumerated() {
                if t.hasPrefix("@"), t.count > 1 { out.insert(String(t.dropFirst())) }
                if t == "-avd", i + 1 < toks.count { out.insert(toks[i + 1]) }
            }
        }
        return out
    }

    public static func current() async -> Set<String> {
        names(fromPS: await Runner.run("/bin/ps", ["-axo", "command="]).output)
    }

    /// Blocking: a menu has to hold the right state before it appears.
    public static func currentNow() -> Set<String> {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "command="]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return [] }
        // Read before waiting: the process table can be larger than the pipe buffer.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return names(fromPS: String(decoding: data, as: UTF8.self))
    }
}

public enum DeviceError: Error, LocalizedError, Equatable {
    case running(String), emulatorMissing, failed(String)
    public var errorDescription: String? {
        switch self {
        case .running(let n): return "\(n) is running. Stop it first."
        case .emulatorMissing: return "The emulator package is not installed."
        case .failed(let m): return m
        }
    }
}

public struct SnapshotResult: Sendable, Equatable {
    public var freedBytes: Int64
    public var removedInternal: [String]
    public var removedDirectory: Bool
    public var compacted: Bool
    public var notes: [String]
}

public struct DeviceActions: Sendable {
    public let env: AMEnvironment
    public init(env: AMEnvironment) { self.env = env }

    /// Files the IDE's Wipe Data keeps (AvdManager.isFoundationalAvdFile).
    public static let wipeKeeps: Set<String> = ["config.ini", "sdcard.img", "user-settings.ini", "boot.prop", "environments", "environment.ini", "userdata.img"]

    public var emulatorInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: env.sdk.appendingPathComponent("emulator/emulator").path)
    }

    func cli(_ args: [String], onLine: @escaping @Sendable (String) -> Void = { _ in }) async -> CommandResult {
        await Runner.run(env.androidBinary, env.androidArgs(args), environment: env.childEnvironment, onLine: onLine)
    }

    public func start(_ avd: AVD, cold: Bool, headless: Bool = false, onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws {
        guard emulatorInstalled else { throw DeviceError.emulatorMissing }
        var a = ["emulator", "start"]
        if cold { a.append("--cold") }
        if headless { a.append("--headless") }
        let r = await cli(a + [avd.name], onLine: onLine)
        if r.exitCode != 0 { throw DeviceError.failed(lastLine(r.output)) }
    }

    public func stop(_ avd: AVD, onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws {
        let r = await cli(["emulator", "stop", avd.name], onLine: onLine)
        if r.exitCode != 0 { throw DeviceError.failed(lastLine(r.output)) }
    }

    /// The `running` flag on an AVD is from the last refresh; a device started elsewhere since then must still block
    /// destructive actions, so they re-read the process table right before acting.
    func requireStopped(_ avd: AVD) async throws {
        let now = await RunningDetector.current()
        if avd.running || now.contains(avd.name) { throw DeviceError.running(avd.name) }
    }

    public func delete(_ avd: AVD) async throws {
        try await requireStopped(avd)
        let r = await cli(["emulator", "remove", "--force", avd.name])
        if r.exitCode != 0 { throw DeviceError.failed(lastLine(r.output)) }
    }

    public func setAlwaysColdBoot(_ avd: AVD, _ on: Bool) throws {
        let f = avd.directory.appendingPathComponent("config.ini")
        let text = try String(contentsOf: f, encoding: .utf8)
        try IniFile.setting("fastboot.forceColdBoot", on ? "yes" : "no", in: text).write(to: f, atomically: true, encoding: .utf8)
    }

    public func wipeCandidates(_ avd: AVD) -> [URL] {
        let kids = (try? FileManager.default.contentsOfDirectory(at: avd.directory, includingPropertiesForKeys: nil)) ?? []
        return kids.filter { !Self.wipeKeeps.contains($0.lastPathComponent) }
    }

    public func wipe(_ avd: AVD) async throws {
        try await requireStopped(avd)
        for u in wipeCandidates(avd) { try FileManager.default.removeItem(at: u) }
    }

    // MARK: Quick Boot snapshot

    static let snapshotTag = "default_boot"

    func qcow2Disks(_ avd: AVD) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: avd.directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "qcow2" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Reads the snapshot tables only (fast); -U shares the file so a running emulator is not disturbed.
    public func hasQuickBootSnapshot(_ avd: AVD) async -> Bool {
        if FileManager.default.fileExists(atPath: avd.directory.appendingPathComponent("snapshots/\(Self.snapshotTag)").path) { return true }
        guard FileManager.default.isExecutableFile(atPath: env.qemuImg.path) else { return false }
        for d in qcow2Disks(avd) {
            let l = await qemu(["snapshot", "-l", "-U", d.path])
            if Self.snapshotTags(l.output).contains(Self.snapshotTag) { return true }
        }
        return false
    }

    /// Bytes a snapshot delete plus compaction can give back: the snapshots/ folder, and for each disk its allocated
    /// size minus what a fresh copy needs (qemu-img measure; about 20 s for a 12 GB disk, so it runs on demand).
    public func reclaimableEstimate(_ avd: AVD) async -> Int64 {
        var total: Int64 = 0
        let dir = avd.directory.appendingPathComponent("snapshots/\(Self.snapshotTag)")
        if FileManager.default.fileExists(atPath: dir.path) { total += DiskSize.allocated(dir) }
        guard FileManager.default.isExecutableFile(atPath: env.qemuImg.path) else { return total }
        for d in qcow2Disks(avd) {
            let l = await qemu(["snapshot", "-l", "-U", d.path])
            guard Self.snapshotTags(l.output).contains(Self.snapshotTag) else { continue }
            let m = await qemu(["measure", "-U", "-f", "qcow2", "-O", "qcow2", d.path])
            if let need = Self.requiredSize(m.output) { total += max(0, DiskSize.allocated(d) - need) }
        }
        return total
    }

    public static func requiredSize(_ measureOutput: String) -> Int64? {
        for l in measureOutput.split(whereSeparator: \.isNewline) where l.hasPrefix("required size:") {
            return Int64(l.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "")
        }
        return nil
    }

    func qemu(_ args: [String]) async -> CommandResult {
        await Runner.run(env.qemuImg.path, args, environment: env.childEnvironment, cwd: nil)
    }

    public static func snapshotTags(_ listOutput: String) -> [String] {
        var tags: [String] = []
        var seenHeader = false
        for line in listOutput.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("ID") { seenHeader = true; continue }
            guard seenHeader else { continue }
            let t = line.split(separator: " ")
            if t.count >= 2 { tags.append(String(t[1])) }
        }
        return tags
    }

    /// Removes the Quick Boot snapshot from every qcow2 disk and its snapshots/ folder. Apps and data stay;
    /// the next start is a cold boot. qcow2 never truncates on snapshot delete, so a disk that did not
    /// shrink is rewritten with its backing file kept, and swapped in only if smaller and identical.
    public func deleteQuickBootSnapshot(_ avd: AVD, onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws -> SnapshotResult {
        try await requireStopped(avd)
        guard FileManager.default.isExecutableFile(atPath: env.qemuImg.path) else { throw DeviceError.emulatorMissing }
        let fm = FileManager.default
        let before = DiskSize.allocated(avd.directory)
        var result = SnapshotResult(freedBytes: 0, removedInternal: [], removedDirectory: false, compacted: false, notes: [])
        let disks = ((try? fm.contentsOfDirectory(at: avd.directory, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "qcow2" }
        var shrinkCandidates: [URL] = []
        for disk in disks.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let l = await qemu(["snapshot", "-l", "-U", disk.path])
            guard Self.snapshotTags(l.output).contains(Self.snapshotTag) else { continue }
            let sizeBefore = DiskSize.allocated(disk)
            let d = await qemu(["snapshot", "-d", Self.snapshotTag, disk.path])
            if d.exitCode != 0 { throw DeviceError.failed("qemu-img could not delete the snapshot in \(disk.lastPathComponent): \(lastLine(d.output))") }
            onLine("Removed \(Self.snapshotTag) from \(disk.lastPathComponent)")
            result.removedInternal.append(disk.lastPathComponent)
            if DiskSize.allocated(disk) >= sizeBefore { shrinkCandidates.append(disk) }
        }
        let dir = avd.directory.appendingPathComponent("snapshots/\(Self.snapshotTag)")
        if fm.fileExists(atPath: dir.path) {
            try fm.removeItem(at: dir)
            result.removedDirectory = true
            onLine("Removed snapshots/\(Self.snapshotTag)")
        }
        for disk in shrinkCandidates where disk.lastPathComponent == "userdata-qemu.img.qcow2" {
            if try await compact(disk, onLine: onLine, notes: &result.notes) { result.compacted = true }
        }
        result.freedBytes = max(0, before - DiskSize.allocated(avd.directory))
        return result
    }

    func compact(_ disk: URL, onLine: @escaping @Sendable (String) -> Void, notes: inout [String]) async throws -> Bool {
        let fm = FileManager.default
        let dir = disk.deletingLastPathComponent()
        let info = await qemu(["info", "--output=json", "-U", disk.path])
        guard let data = info.output.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let backing = json["backing-filename"] as? String else {
            notes.append("No backing file found; skipped compaction.")
            return false
        }
        guard fm.fileExists(atPath: dir.appendingPathComponent(backing).path) else {
            notes.append("Backing file \(backing) is missing; skipped compaction.")
            return false
        }
        let current = DiskSize.allocated(disk)
        let free = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        guard free > current + 1_000_000_000 else {
            notes.append("Not enough free space to compact.")
            return false
        }
        let tmp = dir.appendingPathComponent(disk.lastPathComponent + ".compact")
        try? fm.removeItem(at: tmp)
        onLine("Compacting \(disk.lastPathComponent), keeping backing file \(backing)")
        let fmt = (json["backing-filename-format"] as? String) ?? "qcow2"
        let conv = await Runner.run(env.qemuImg.path, ["convert", "-O", "qcow2", "-B", backing, "-o", "backing_fmt=\(fmt)", disk.path, tmp.path], environment: env.childEnvironment, cwd: dir, onLine: onLine)
        guard conv.exitCode == 0 else {
            try? fm.removeItem(at: tmp)
            throw DeviceError.failed("Compaction failed: \(lastLine(conv.output)). The original disk is unchanged.")
        }
        let same = await qemu(["compare", disk.path, tmp.path])
        let smaller = DiskSize.allocated(tmp) + 1_000_000 < current
        guard same.exitCode == 0, smaller else {
            try? fm.removeItem(at: tmp)
            notes.append(same.exitCode == 0 ? "Compaction would not free space; left the disk unchanged." : "Compacted copy differed; left the disk unchanged.")
            return false
        }
        _ = try fm.replaceItemAt(disk, withItemAt: tmp)
        return true
    }
}

func lastLine(_ s: String) -> String {
    s.split(whereSeparator: \.isNewline).last.map(String.init) ?? "Unknown error"
}
