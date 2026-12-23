import XCTest
@testable import AndroidManagerCore

/// Intent (user's ask, ANSM-64): New device offers Google's current phones, tablets and foldables, not only the medium
/// and small profiles, and creates the chosen one.
final class DeviceModelTests: XCTestCase {
    private static let image = "system-images/android-37.2/google_apis_playstore_ps16k/arm64-v8a"
    /// The lines of that image's source.properties, as installed from Google.
    private static let properties = """
        SystemImage.Abi=arm64-v8a
        SystemImage.TagId=google_apis_playstore,page_size_16kb
        SystemImage.TagDisplay=Google APIs PlayStore,Page Size 16KB
        AndroidVersion.ApiLevel=37.2
        """

    private func model(_ id: String) throws -> DeviceModel { try XCTUnwrap(DeviceModel.table.first { $0.id == id }) }

    private func installImage(_ env: AMEnvironment) throws {
        let dir = env.sdk.appendingPathComponent(Self.image)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.properties.write(to: dir.appendingPathComponent("source.properties"), atomically: true, encoding: .utf8)
    }

    /// `name` is a folder under `<sdk>/skins` that holds a `layout` file.
    private func installSkin(_ name: String, _ env: AMEnvironment) throws {
        let dir = env.sdk.appendingPathComponent("skins/\(name)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("parts {}".utf8).write(to: dir.appendingPathComponent("layout"))
    }

    /// The approved scope: 32 devices, 25 of them Pixels.
    func testTheFormHoldsTheApprovedDevices() {
        XCTAssertEqual(Dictionary(grouping: DeviceModel.table, by: \.family).mapValues(\.count), [.phone: 24, .tablet: 3, .foldable: 5])
        XCTAssertEqual(DeviceModel.table.filter { $0.name.hasPrefix("Pixel") }.count, 25)
        XCTAssertEqual(DeviceModel.table.first?.id, "pixel_10", "the form opens on it")
    }

    /// The fixture is the config.ini Android Studio wrote for a Pixel 10 on the same image.
    func testAPixel10GetsTheKeysAndroidStudioWrites() throws {
        let env = try makeScratchEnv()
        try installImage(env)
        try installSkin("pixel_10", env)
        let id = try DeviceActions(env: env).create(model("pixel_10"), image: Self.image, displayName: "Pixel 10")
        let dir = env.avdHome.appendingPathComponent("Pixel_10.avd")
        let made = IniFile.parse(try String(contentsOf: dir.appendingPathComponent("config.ini"), encoding: .utf8))
        var studio = IniFile.parse(try fixture("Pixel_10.config.ini"))
        // The plan keeps the CLI's 6 GB data disk, and leaves out a key Studio adds for XR glasses.
        studio["disk.dataPartition.size"] = "6G"
        studio["emulator.dev.xr.glasses_display"] = nil
        studio["skin.path"] = env.sdk.appendingPathComponent("skins/pixel_10").path
        XCTAssertEqual(made.filter { studio[$0.key] != nil }, studio)
        // What the app writes beyond Studio's file is the empty second display and the absent hinge.
        XCTAssertEqual(made.filter { studio[$0.key] == nil }.filter { !["0", "-1", "no"].contains($0.value) }, [:])
        XCTAssertEqual(id, "Pixel_10")
        let listed = try XCTUnwrap(AVDScanner.list(env: env, running: []).first)
        XCTAssertEqual([listed.name, listed.displayName, listed.deviceProfile], ["Pixel_10", "Pixel 10", "pixel_10"])
        XCTAssertTrue(listed.imageInstalled)
        let ini = IniFile.parse(try String(contentsOf: env.avdHome.appendingPathComponent("Pixel_10.ini"), encoding: .utf8))
        XCTAssertEqual(ini, ["avd.ini.encoding": "UTF-8", "path": dir.path, "path.rel": "avd/Pixel_10.avd", "target": "android-37.2"])
    }

    /// The approved plan: without the frame in <sdk>/skins the device has no skin keys; a second device takes a free name.
    func testWithoutItsFrameADeviceHasNoSkinKeys() throws {
        let env = try makeScratchEnv()
        try installImage(env)
        let act = DeviceActions(env: env)
        let ids = [try act.create(model("pixel_9"), image: Self.image, displayName: "Pixel 9"),
                   try act.create(model("pixel_9"), image: Self.image, displayName: "Pixel 9")]
        XCTAssertEqual(ids, ["Pixel_9", "Pixel_9_2"])
        let config = IniFile.parse(try String(contentsOf: env.avdHome.appendingPathComponent("Pixel_9.avd/config.ini"), encoding: .utf8))
        XCTAssertNil(config["skin.name"])
        XCTAssertNil(config["skin.path"])
    }

    /// Android Studio starts tablets and foldables in landscape. A foldable's frame has one layout for each posture, and
    /// Studio names the folder above them in config.ini.
    func testAFoldableStartsInLandscapeWithItsHingeAndFrame() throws {
        let env = try makeScratchEnv()
        try installImage(env)
        try installSkin("pixel_10_pro_fold/default", env)
        try installSkin("pixel_10_pro_fold/closed", env)
        _ = try DeviceActions(env: env).create(model("pixel_10_pro_fold"), image: Self.image, displayName: "Fold")
        let config = IniFile.parse(try String(contentsOf: env.avdHome.appendingPathComponent("Fold.avd/config.ini"), encoding: .utf8))
        XCTAssertEqual(config["hw.initialOrientation"], "landscape")
        XCTAssertEqual(config["hw.sensor.hinge"], "yes")
        XCTAssertEqual(config["skin.name"], "pixel_10_pro_fold")
        XCTAssertEqual(config["skin.path"], env.sdk.appendingPathComponent("skins/pixel_10_pro_fold").path)
    }

    func testAMissingImageLeavesNoDeviceBehind() throws {
        let env = try makeScratchEnv()
        XCTAssertThrowsError(try DeviceActions(env: env).create(model("pixel_10"), image: Self.image, displayName: "X"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: env.avdHome.path), [])
    }

    private func listed() throws -> [ListedPackage] { SDKListParser.parse(try fixture("sdk-list-all-all-versions.txt")).available }

    private func installed(_ path: String) -> InstalledPackage {
        InstalledPackage(path: path, displayName: path, version: "1.0.0", obsolete: false, directory: "", sizeBytes: 0)
    }

    /// The approved System image field: nothing older than the model's minimum, the newest installed one prefilled.
    func testImagesStartAtTheModelsMinimumWithTheNewestInstalledFirst() throws {
        let old = "system-images/android-36/google_apis_playstore/arm64-v8a"
        let mine = "system-images/android-36.1/google_apis/arm64-v8a"
        let options = SystemImage.options(for: try model("pixel_10"), installed: [installed(old), installed(mine)], available: try listed(), abi: "arm64-v8a")
        XCTAssertEqual(options.first?.path, mine)
        XCTAssertEqual(options.first?.label, "Android 16 · API 36.1 · Google APIs")
        XCTAssertFalse(options.contains { $0.api == "36" }, "Pixel 10 needs API 36.1")
        XCTAssertEqual(options.dropFirst().first?.path, Self.image, "then the newest download, Google Play first")
        XCTAssertFalse(options.contains { $0.path.contains("x86_64") || $0.path.contains("wear") || $0.path.contains("tablet") || $0.path.contains("beta") })
        let older = SystemImage.options(for: try model("pixel_9"), installed: [installed(old)], available: try listed(), abi: "arm64-v8a")
        XCTAssertEqual(older.first?.path, old)
        let tablet = SystemImage.options(for: try model("pixel_tablet"), installed: [], available: try listed(), abi: "arm64-v8a")
        XCTAssertTrue(tablet.contains { $0.path == "system-images/android-36/google_apis_playstore_tablet/arm64-v8a" })
    }

    /// The approved plan: a missing image, emulator or platform-tools goes through `android sdk install`.
    func testWhatIsMissingIsTheImageTheEmulatorAndPlatformTools() throws {
        let image = try XCTUnwrap(SystemImage(path: Self.image, version: "7.0.0", installed: false, abi: "arm64-v8a"))
        let all = try XCTUnwrap(DeviceActions.missingPackages(image: image, installed: [], available: try listed()))
        XCTAssertEqual(all.map(\.path), [Self.image, "emulator", "platform-tools"])
        XCTAssertEqual(all[2].version, "37.0.3")
        let some = DeviceActions.missingPackages(image: image, installed: [installed(Self.image), installed("emulator")], available: try listed())
        XCTAssertEqual(some?.map(\.path), ["platform-tools"])
        XCTAssertNil(DeviceActions.missingPackages(image: image, installed: [], available: []), "nothing to install it from")
    }
}
