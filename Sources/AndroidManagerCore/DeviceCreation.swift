import Foundation

public enum DeviceNaming {
    /// The name the tools take (the .ini basename): avdmanager allows letters, digits, `.`, `_` and `-`.
    public static func identifier(for displayName: String) -> String {
        var out = ""
        for ch in displayName.trimmingCharacters(in: .whitespacesAndNewlines) {
            if ch.isASCII, ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_" { out.append(ch) }
            else if ch == " " || ch == "_" { out.append("_") }
        }
        while out.contains("__") { out = out.replacingOccurrences(of: "__", with: "_") }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "_."))
    }

    /// The macOS volume is case-insensitive, so `Pixel` and `pixel` would be the same folder.
    public static func unique(_ id: String, taken: Set<String>) -> String {
        let lower = Set(taken.map { $0.lowercased() })
        if !lower.contains(id.lowercased()) { return id }
        var n = 2
        while lower.contains("\(id)_\(n)".lowercased()) { n += 1 }
        return "\(id)_\(n)"
    }

    /// `medium_phone` as "Medium phone"; the profile id stays visible next to it.
    public static func profileLabel(_ profile: String) -> String {
        let words = profile.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

public enum ProfileList {
    /// `android emulator create --list-profiles` prints a licence banner on its first run in a home, then one id per line.
    public static func parse(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_") } }
    }
}

public enum AVDFiles {
    /// The two files that name a device. `path` and `path.rel` in the .ini and `AvdId` in config.ini are what the
    /// emulator and the IDE use to find it again, so a renamed or copied folder needs all three changed with the name shown.
    public static func relocated(ini: String, config: String, id: String, directory: URL, displayName: String) -> (ini: String, config: String) {
        var i = IniFile.setting("path", directory.path, in: ini)
        i = IniFile.setting("path.rel", "avd/\(id).avd", in: i)
        var c = IniFile.setting("AvdId", id, in: config)
        c = IniFile.setting("avd.ini.displayname", displayName, in: c)
        return (i, c)
    }

    /// The emulator rewrites hardware-qemu.ini at every start, with absolute paths of the device it came from.
    static let notCopied: Set<String> = ["hardware-qemu.ini", "multiinstance.lock", "hardware-qemu.ini.lock", "read-snapshot.txt"]
}

extension DeviceActions {
    public func profiles() async throws -> [String] {
        let r = await cli(["emulator", "create", "--list-profiles"])
        let list = ProfileList.parse(r.output)
        if r.exitCode != 0 || list.isEmpty { throw DeviceError.failed(lastLine(r.output)) }
        return list
    }

    /// The CLI names a new device after its profile and refuses a name already taken, and offers no way to choose
    /// another. So it runs in a throwaway home where the profile name is always free, and the device it makes is
    /// moved into the real AVD home under the name the person typed. Returns the new device's name.
    public func create(profile: String, displayName: String, onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        let fm = FileManager.default
        let id = try newIdentifier(displayName)
        let staging = env.supportDir.appendingPathComponent("staging-\(UUID().uuidString)")
        let stagingHome = staging.appendingPathComponent("home")
        try fm.createDirectory(at: stagingHome.appendingPathComponent(".android/avd"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        var childEnv = env.childEnvironment
        childEnv["HOME"] = stagingHome.path
        let r = await Runner.run(env.androidBinary, env.androidArgs(["emulator", "create", profile]), environment: childEnv, onLine: onLine)
        if r.cancelled { throw CancellationError() }
        if r.exitCode != 0 { throw DeviceError.failed(lastLine(r.output)) }
        var stagingEnv = env
        stagingEnv.home = stagingHome.path
        guard let made = AVDScanner.list(env: stagingEnv, running: [], withSizes: false).first else {
            throw DeviceError.failed("The CLI reported success but made no device.")
        }
        onLine("Naming the device \(displayName) (\(id))")
        let dir = env.avdHome.appendingPathComponent(id + ".avd")
        try fm.createDirectory(at: env.avdHome, withIntermediateDirectories: true)
        try fm.moveItem(at: made.directory, to: dir)
        do {
            let ini = try String(contentsOf: stagingHome.appendingPathComponent(".android/avd/\(made.name).ini"), encoding: .utf8)
            let config = try String(contentsOf: dir.appendingPathComponent("config.ini"), encoding: .utf8)
            try write(id: id, directory: dir, ini: ini, config: config, displayName: displayName)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
        return id
    }

    /// Clones the folder (copy-on-write on APFS, so it costs little until the copy diverges) and registers it under a
    /// new name. The source must be stopped: its disks change while it runs.
    public func copy(_ avd: AVD, displayName: String, onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        try await requireStopped(avd)
        let fm = FileManager.default
        let id = try newIdentifier(displayName)
        let dir = env.avdHome.appendingPathComponent(id + ".avd")
        let ini = try String(contentsOf: env.avdHome.appendingPathComponent(avd.name + ".ini"), encoding: .utf8)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            for item in try fm.contentsOfDirectory(at: avd.directory, includingPropertiesForKeys: nil) where !AVDFiles.notCopied.contains(item.lastPathComponent) {
                onLine("Copying \(item.lastPathComponent)")
                try fm.copyItem(at: item, to: dir.appendingPathComponent(item.lastPathComponent))
            }
            let config = try String(contentsOf: dir.appendingPathComponent("config.ini"), encoding: .utf8)
            try write(id: id, directory: dir, ini: ini, config: config, displayName: displayName)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
        return id
    }

    private func newIdentifier(_ displayName: String) throws -> String {
        let base = DeviceNaming.identifier(for: displayName)
        guard !base.isEmpty else { throw DeviceError.failed("Enter a name with at least one letter or digit.") }
        let taken = Set(((try? FileManager.default.contentsOfDirectory(at: env.avdHome, includingPropertiesForKeys: nil)) ?? [])
            .map { $0.deletingPathExtension().lastPathComponent })
        return DeviceNaming.unique(base, taken: taken)
    }

    /// The .ini goes last: a device is listed only once it has one, so a failure halfway never shows a broken device.
    private func write(id: String, directory: URL, ini: String, config: String, displayName: String) throws {
        let out = AVDFiles.relocated(ini: ini, config: config, id: id, directory: directory, displayName: displayName)
        try out.config.write(to: directory.appendingPathComponent("config.ini"), atomically: true, encoding: .utf8)
        try out.ini.write(to: env.avdHome.appendingPathComponent(id + ".ini"), atomically: true, encoding: .utf8)
    }
}
