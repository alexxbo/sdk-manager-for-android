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

/// The name in the device form: it follows the chosen profile until the person types one.
public struct DeviceNameField: Sendable, Equatable {
    public private(set) var text: String
    public private(set) var typed = false

    public init(_ text: String = "") { self.text = text }

    public mutating func follow(profile: String) {
        if !typed { text = DeviceNaming.profileLabel(profile) }
    }

    /// SwiftUI also writes a text field's unchanged text back when the field gets the focus, so only a different text
    /// counts as typing. A cleared field holds no typed name and follows the profile again.
    public mutating func edit(_ new: String) {
        guard new != text else { return }
        text = new
        typed = !new.isEmpty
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

/// The packages a new device needs and the SDK lacks, and the licenses their install accepts that the person has not.
public struct DeviceDownloads: Sendable {
    public struct Package: Sendable, Equatable {
        public let path: String, title: String, version: String
        public let sizeBytes: Int64?
    }
    public let packages: [Package]
    public let licenses: [SDKLicense]
}

/// A throwaway home for `emulator create`, deleted after the creation or with its last reference. The check for
/// licenses and the creation share one: Homebrew's launcher downloads the CLI into every new home, so a second home
/// would cost that again and could bring another CLI version, which may pick another image.
public final class DeviceStaging: Sendable {
    let root: URL
    var sdk: URL { root.appendingPathComponent("sdk") }

    public init(supportDir: URL) throws {
        let fm = FileManager.default
        // A quit while the license dialog waits leaves the folder behind, about 260 MB of CLI.
        for old in (try? fm.contentsOfDirectory(at: supportDir, includingPropertiesForKeys: [.creationDateKey])) ?? [] where old.lastPathComponent.hasPrefix("staging-") {
            if let made = try? old.resourceValues(forKeys: [.creationDateKey]).creationDate, made < Date(timeIntervalSinceNow: -86_400) { try? fm.removeItem(at: old) }
        }
        root = supportDir.appendingPathComponent("staging-\(UUID().uuidString)")
        try fm.createDirectory(at: root.appendingPathComponent("home/.android/avd"), withIntermediateDirectories: true)
    }

    deinit { remove() }

    func remove() { try? FileManager.default.removeItem(at: root) }

    func environment(_ env: AMEnvironment) -> AMEnvironment {
        var e = env
        e.home = root.appendingPathComponent("home").path
        return e
    }
}

extension DeviceActions {
    public func profiles() async throws -> [String] {
        let r = await cli(["emulator", "create", "--list-profiles"])
        let list = ProfileList.parse(r.output)
        if r.exitCode != 0 || list.isEmpty { throw DeviceError.failed(lastLine(r.output)) }
        return list
    }

    /// Everything `emulator create` would download for this profile. The CLI has no option for that and picks the image
    /// by a table of its own, so it runs against a stand-in SDK whose archive folder is read-only: it stops at each
    /// package it needs and names the archive, before it fetches a byte. That package is then marked installed and the
    /// CLI runs again, until it makes the device. The real SDK is only read.
    public func downloads(for profile: String, staging: DeviceStaging) async throws -> DeviceDownloads {
        let fm = FileManager.default
        try? fm.removeItem(at: staging.sdk)
        try fm.createDirectory(at: staging.sdk.appendingPathComponent(".sdk"), withIntermediateDirectories: true)
        try fm.createDirectory(at: staging.sdk.appendingPathComponent(".sdk/arch"), withIntermediateDirectories: false, attributes: [.posixPermissions: 0o555])
        let installed = SDKScanner.installed(sdk: env.sdk, withSizes: false)
        for p in installed {
            let dir = staging.sdk.appendingPathComponent(p.path)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            // Two folders can hold the same package; the first one is enough to count it as installed.
            try? fm.copyItem(at: URL(fileURLWithPath: p.directory).appendingPathComponent("package.xml"), to: dir.appendingPathComponent("package.xml"))
        }
        var dryEnv = staging.environment(env)
        dryEnv.sdk = staging.sdk
        var needed: [DeviceDownloads.Package] = []
        var licenses = Set<String>()
        var index: LicenseIndex?
        while true {
            let r = await Runner.run(env.androidBinary, dryEnv.androidArgs(["emulator", "create", profile]), environment: dryEnv.childEnvironment)
            if r.cancelled { throw CancellationError() }
            // The run that finds nothing missing makes a device, whose name the real run needs free.
            try fm.removeItem(at: dryEnv.avdHome)
            try fm.createDirectory(at: dryEnv.avdHome, withIntermediateDirectories: true)
            if r.exitCode == 0 { break }
            index = index ?? LicenseIndex.load(sdk: staging.sdk)
            guard let archive = Self.blockedArchive(r.output), let p = index?.package(archive: archive), !needed.contains(where: { $0.path == p.path }) else {
                throw DeviceError.failed(lastLine(r.output))
            }
            needed.append(DeviceDownloads.Package(path: p.path, title: p.title, version: p.version, sizeBytes: p.archives[archive]))
            licenses.insert(p.license)
            let xml = staging.sdk.appendingPathComponent(p.path + "/package.xml")
            try fm.createDirectory(at: xml.deletingLastPathComponent(), withIntermediateDirectories: true)
            try p.installedXML.write(to: xml, atomically: true, encoding: .utf8)
        }
        guard let index, !needed.isEmpty else { return DeviceDownloads(packages: [], licenses: []) }
        return DeviceDownloads(packages: needed, licenses: index.unaccepted(licenses.union(index.licenses(ofInstalled: installed)), sdk: env.sdk))
    }

    /// The SHA-1 in "Failed to download package archive for <package>: <sdk>/.sdk/arch/<sha1>.part". It names one
    /// revision, which the package path alone does not: the emulator's stable and canary licenses differ.
    static func blockedArchive(_ output: String) -> String? {
        output.range(of: "(?<=/\\.sdk/arch/)[0-9a-f]{40}(?=\\.part)", options: .regularExpression).map { String(output[$0]) }
    }

    /// The CLI names a new device after its profile and refuses a name already taken, and offers no way to choose
    /// another. So it runs in a throwaway home where the profile name is always free, and the device it makes is
    /// moved into the real AVD home under the name the person typed. Returns the new device's name.
    public func create(profile: String, displayName: String, staging: DeviceStaging? = nil, onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        let fm = FileManager.default
        let id = try newIdentifier(displayName)
        let staging = try staging ?? DeviceStaging(supportDir: env.supportDir)
        defer { staging.remove() }
        let stagingEnv = staging.environment(env)
        let r = await Runner.run(env.androidBinary, env.androidArgs(["emulator", "create", profile]), environment: stagingEnv.childEnvironment, onLine: onLine)
        if r.cancelled { throw CancellationError() }
        if r.exitCode != 0 { throw DeviceError.failed(lastLine(r.output)) }
        guard let made = AVDScanner.list(env: stagingEnv, running: [], withSizes: false).first else {
            throw DeviceError.failed("The CLI reported success but made no device.")
        }
        onLine("Naming the device \(displayName) (\(id))")
        let dir = env.avdHome.appendingPathComponent(id + ".avd")
        try fm.createDirectory(at: env.avdHome, withIntermediateDirectories: true)
        try fm.moveItem(at: made.directory, to: dir)
        do {
            let ini = try String(contentsOf: stagingEnv.avdHome.appendingPathComponent("\(made.name).ini"), encoding: .utf8)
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
