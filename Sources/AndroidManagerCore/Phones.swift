import Foundation

/// A line of `adb devices -l`: a phone, or a running emulator.
public struct ADBDevice: Identifiable, Hashable, Sendable {
    public var id: String { serial }
    public let serial: String
    /// adb's word for it: `device` when usable, else `unauthorized`, `offline` and the like.
    public let state: String
    public let model: String?

    public var isEmulator: Bool { serial.hasPrefix("emulator-") }
    public var ready: Bool { state == "device" }
    public var name: String { model?.replacingOccurrences(of: "_", with: " ") ?? serial }

    public static func parse(_ output: String) -> [ADBDevice] {
        // Before the header adb prints notices about starting its server.
        output.split(whereSeparator: \.isNewline).drop { !$0.hasPrefix("List of devices") }.dropFirst().compactMap { line in
            let t = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard t.count >= 2 else { return nil }
            return ADBDevice(serial: t[0], state: t[1], model: t.first { $0.hasPrefix("model:") }.map { String($0.dropFirst("model:".count)) })
        }
    }
}

public struct ConnectedDevices: Sendable, Equatable {
    public var phones: [ADBDevice] = []
    /// The serial of each running emulator by AVD name: `android install` takes only a serial.
    public var emulatorSerials: [String: String] = [:]
    public init() {}
}

public enum MirrorSupport {
    /// `android device hub` first appears in Android CLI 1.1.
    public static func supported(cliVersion: String) -> Bool {
        VersionOrder.compare(cliVersion, "1.1") != .orderedAscending
    }
}

extension DeviceActions {
    public var adb: URL { env.sdk.appendingPathComponent("platform-tools/adb") }
    public var adbInstalled: Bool { FileManager.default.isExecutableFile(atPath: adb.path) }

    private func runADB(_ args: [String]) async -> CommandResult {
        await Runner.run(adb.path, args, environment: env.childEnvironment)
    }

    public func connectedDevices() async throws -> ConnectedDevices {
        let r = await runADB(["devices", "-l"])
        if r.exitCode != 0 { throw DeviceError.failed(lastLine(r.output)) }
        var out = ConnectedDevices()
        for d in ADBDevice.parse(r.output) {
            if !d.isEmulator { out.phones.append(d); continue }
            guard d.ready else { continue }
            // The emulator's console answers with the AVD name, then "OK".
            let n = await runADB(["-s", d.serial, "emu", "avd", "name"])
            if n.exitCode == 0, let name = n.output.split(whereSeparator: \.isNewline).first { out.emulatorSerials[String(name)] = d.serial }
        }
        return out
    }

    /// Opens Google's mirroring window. The call lasts as long as the CLI does.
    public func mirror(serial: String) async throws {
        let r = await cli(["device", "hub", "--device", serial])
        if r.exitCode != 0 && !r.cancelled { throw DeviceError.failed(lastLine(r.output)) }
    }

    /// Several files are the split APKs of one app.
    public func install(apks: [URL], serial: String, onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws {
        let r = await cli(["install", "--device=\(serial)"] + apks.map(\.path), onLine: onLine)
        if r.cancelled { throw CancellationError() }
        if r.exitCode != 0 { throw DeviceError.failed(lastLine(r.output)) }
    }
}
