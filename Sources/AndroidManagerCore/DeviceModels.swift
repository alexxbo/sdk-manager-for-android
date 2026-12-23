import Foundation

/// A device the app writes itself, from Google's device definitions: the Android CLI offers none of the Pixels.
public struct DeviceModel: Identifiable, Hashable, Sendable {
    public enum Family: String, CaseIterable, Sendable {
        case phone, tablet, foldable, desktop
        public var title: String { self == .phone ? "Phones" : self == .tablet ? "Tablets" : self == .foldable ? "Foldables" : "Desktop" }
    }

    public let id: String
    public let name: String
    public let family: Family
    /// Inches.
    public let diagonal: Double
    public let width: Int
    public let height: Int
    /// The lowest API level of a system image the definition takes, such as "36.1".
    public let minimumAPI: String
    /// The folder under `<sdk>/skins` that holds the frame.
    public let skin: String?
    /// The config.ini keys that differ from device to device.
    public let keys: [String: String]

    public var screenLabel: String {
        let inches = String(format: "%.1f", diagonal).replacingOccurrences(of: ".0", with: "")
        return "\(inches)″ · \(width) × \(height)"
    }

    /// The Android CLI creates the desktops under its own ids, so they need no keys here.
    public static func desktop(_ id: String) -> DeviceModel {
        let known: [String: (Double, Int, Int)] = ["small_desktop": (14, 1366, 768), "medium_desktop": (15, 3840, 2160), "large_desktop": (17, 1920, 1080)]
        let (diagonal, width, height) = known[id] ?? (0, 0, 0)
        let words = id.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return DeviceModel(id: id, name: words, family: .desktop, diagonal: diagonal, width: width, height: height, minimumAPI: "", skin: nil, keys: [:])
    }
}

/// A system image a device can run: installed, or listed by the CLI for download.
public struct SystemImage: Identifiable, Hashable, Sendable {
    public var id: String { path }
    /// The CLI's form: system-images/android-37.2/google_apis_playstore/arm64-v8a.
    public let path: String
    public let api: String
    /// The SDK extension level of an "-ext" image, otherwise 0.
    public let extensionLevel: Int
    public let tag: String
    public let version: String
    public let installed: Bool

    #if arch(arm64)
    public static let hostABI = "arm64-v8a"
    #else
    public static let hostABI = "x86_64"
    #endif

    /// Nil for what is not a phone or tablet image for this processor: Wear, TV, automotive, test images, and previews
    /// named by a code word, whose API level cannot be compared.
    init?(path: String, version: String, installed: Bool, abi: String) {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 4, parts[0] == "system-images", parts[1].hasPrefix("android-"), parts[3] == abi else { return nil }
        var level = parts[1].dropFirst("android-".count).split(separator: "-").map(String.init)
        guard let api = level.first, Double(api) != nil else { return nil }
        level.removeFirst()
        var ext = 0
        if let suffix = level.first {
            guard suffix.hasPrefix("ext"), let n = Int(suffix.dropFirst(3)) else { return nil }
            ext = n
        }
        let base = parts[2].replacingOccurrences(of: "_ps16k", with: "")
        guard ["google_apis_playstore", "google_apis_playstore_tablet", "google_apis", "google_apis_tablet", "default"].contains(base) else { return nil }
        self.path = path; self.api = api; extensionLevel = ext; tag = parts[2]; self.version = version; self.installed = installed
    }

    public var label: String {
        let names = [24: "7.0", 25: "7.1", 26: "8.0", 27: "8.1", 28: "9", 29: "10", 30: "11", 31: "12", 32: "12L", 33: "13", 34: "14", 35: "15", 36: "16", 37: "17"]
        let major = Int(Double(api) ?? 0)
        var out = (names[major].map { "Android \($0) · " } ?? "") + "API \(api)"
        if extensionLevel > 0 { out += " ext\(extensionLevel)" }
        out += " · " + (tag.hasPrefix("google_apis_playstore") ? "Google Play" : tag.hasPrefix("google_apis") ? "Google APIs" : "AOSP")
        if tag.contains("_tablet") { out += " Tablet" }
        if tag.hasSuffix("_ps16k") { out += " 16 KB" }
        return out
    }

    /// Google Play first, then Google APIs, then plain Android; 4 KB pages before 16 KB.
    private var rank: Int {
        (tag.hasPrefix("google_apis_playstore") ? 0 : tag.hasPrefix("google_apis") ? 2 : 4) + (tag.hasSuffix("_ps16k") ? 1 : 0)
    }

    /// Installed first, then the newest; the first is the form's default.
    public static func options(for model: DeviceModel, installed: [InstalledPackage], available: [ListedPackage], abi: String = hostABI) -> [SystemImage] {
        var found: [String: SystemImage] = [:]
        // Extension images are offered only when installed: the list has many of them for each API level.
        for p in available where p.channel == .stable {
            if let image = SystemImage(path: p.path, version: p.version, installed: false, abi: abi), image.extensionLevel == 0 { found[p.path] = image }
        }
        for p in installed {
            if let image = SystemImage(path: p.path, version: p.version, installed: true, abi: abi) { found[p.path] = image }
        }
        return found.values.filter { image in
            VersionOrder.compare(image.api, model.minimumAPI) != .orderedAscending
                && (!image.tag.contains("_tablet") || model.family != .phone)
        }.sorted { a, b in
            if a.installed != b.installed { return a.installed }
            let api = VersionOrder.compare(a.api, b.api)
            if api != .orderedSame { return api == .orderedDescending }
            if a.extensionLevel != b.extensionLevel { return a.extensionLevel < b.extensionLevel }
            return a.rank != b.rank ? a.rank < b.rank : a.path < b.path
        }
    }
}

extension DeviceActions {
    /// What has to be installed before a device with this image can start, with the newest stable revision of each.
    /// Nil when the package list does not offer one of them.
    public static func missingPackages(image: SystemImage, installed: [InstalledPackage], available: [ListedPackage]) -> [ListedPackage]? {
        let have = Set(installed.map(\.path))
        var out: [ListedPackage] = []
        for path in [image.path, "emulator", "platform-tools"] where !have.contains(path) {
            let listed = available.filter { $0.path == path && $0.channel == .stable }
            guard let newest = listed.max(by: { VersionOrder.compare($0.version, $1.version) == .orderedAscending }) else { return nil }
            out.append(newest)
        }
        return out
    }

    /// Writes a device of this model on an installed image. The Android CLI has no way to do it: it refuses the Pixel
    /// profiles and picks the image itself. Returns the new device's name.
    public func create(_ model: DeviceModel, image: String, displayName: String) throws -> String {
        let fm = FileManager.default
        let imageDir = env.sdk.appendingPathComponent(image)
        guard let text = try? String(contentsOf: imageDir.appendingPathComponent("source.properties"), encoding: .utf8) else {
            throw DeviceError.failed("The system image \(image) is not installed.")
        }
        let id = try newIdentifier(displayName)
        let skin = model.skin.map { env.sdk.appendingPathComponent("skins/\($0)") }
            // A foldable's frame has no layout of its own: the emulator reads default/layout inside it.
            .flatMap { dir in ["layout", "default/layout"].contains { fm.fileExists(atPath: dir.appendingPathComponent($0).path) } ? dir : nil }
        let dir = env.avdHome.appendingPathComponent(id + ".avd")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            let config = Self.config(model, image: image, properties: IniFile.parse(text), skin: skin, id: id, displayName: displayName)
            let target = image.split(separator: "/")[1]
            let ini = "avd.ini.encoding=UTF-8\npath=\(dir.path)\npath.rel=avd/\(id).avd\ntarget=\(target)\n"
            try config.write(to: dir.appendingPathComponent("config.ini"), atomically: true, encoding: .utf8)
            // The .ini goes last: a device is listed only once it has one.
            try ini.write(to: env.avdHome.appendingPathComponent(id + ".ini"), atomically: true, encoding: .utf8)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
        return id
    }

    /// config.ini as Android CLI 1.1 writes it for medium_phone, with the model's keys and the image's on top.
    static func config(_ model: DeviceModel, image: String, properties: [String: String], skin: URL?, id: String, displayName: String) -> String {
        var c = baseConfig.merging(model.keys) { _, new in new }
        let parts = image.split(separator: "/").map(String.init)
        let tags = (properties["SystemImage.TagId"] ?? parts[2]).split(separator: ",").map(String.init)
        let names = (properties["SystemImage.TagDisplay"] ?? parts[2]).split(separator: ",").map(String.init)
        let abi = parts[3]
        c["AvdId"] = id
        c["avd.ini.displayname"] = displayName
        c["image.sysdir.1"] = image + "/"
        c["target"] = parts[1]
        c["abi.type"] = abi
        c["hw.cpu.arch"] = abi == "arm64-v8a" ? "arm64" : abi
        c["tag.id"] = tags.first
        c["tag.ids"] = tags.joined(separator: ",")
        c["tag.display"] = names.first
        c["tag.displaynames"] = names.joined(separator: ",")
        c["PlayStore.enabled"] = tags.first?.contains("playstore") == true ? "true" : "false"
        if let skin, let name = model.skin {
            c["skin.name"] = name
            c["skin.path"] = skin.path
        }
        return c.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)\n" }.joined()
    }

    private static let baseConfig = IniFile.parse("""
        avd.ini.encoding=UTF-8
        disk.dataPartition.size=6G
        fastboot.chosenSnapshotFile=
        fastboot.forceChosenSnapshotBoot=no
        fastboot.forceColdBoot=no
        fastboot.forceFastBoot=yes
        hw.accelerometer=yes
        hw.arc=false
        hw.audioInput=yes
        hw.battery=yes
        hw.camera.back=virtualscene
        hw.camera.front=emulated
        hw.cpu.ncore=4
        hw.dPad=no
        hw.gps=yes
        hw.gpu.enabled=yes
        hw.gpu.mode=auto
        hw.gyroscope=yes
        hw.keyboard=yes
        hw.mainKeys=no
        hw.sdCard=yes
        hw.sensors.light=yes
        hw.sensors.magnetic_field=yes
        hw.sensors.orientation=yes
        hw.sensors.pressure=yes
        hw.sensors.proximity=yes
        hw.trackBall=no
        runtime.network.latency=none
        runtime.network.speed=full
        sdcard.size=512M
        showDeviceFrame=yes
        skin.dynamic=yes
        """)
}
