import XCTest
@testable import AndroidManagerCore

/// Journeys against the real android CLI and a real emulator. They run only when AM_SCRATCH_ROOT names a
/// scratch folder holding `home/` and `sdk/` (the SDK has the emulator package and a system image, and
/// home/.android/avd has the AVD medium_phone). They never touch the real SDK or the real AVD home.
final class JourneyTests: XCTestCase {
    private func scratch() throws -> AMEnvironment {
        guard let root = ProcessInfo.processInfo.environment["AM_SCRATCH_ROOT"] else { throw XCTSkip("AM_SCRATCH_ROOT not set") }
        let r = URL(fileURLWithPath: root)
        precondition(!r.path.contains("Library/Android"), "refusing to run against a real SDK")
        return AMEnvironment(home: r.appendingPathComponent("home").path, sdk: r.appendingPathComponent("sdk"), androidBinary: AMEnvironment.findAndroidBinary(),
                             projectsRoot: r.appendingPathComponent("projects"), supportDir: r.appendingPathComponent("support"))
    }

    private func entry(_ path: String, _ version: String) -> CatalogEntry {
        CatalogEntry(path: path, version: version, title: path, channel: .stable, installed: nil)
    }

    func testInstallThenRemoveInScratchSDK() async throws {
        let env = try scratch()
        let pkg = "extras/google/market_licensing"
        let lines = LockedLines()
        let ins = await ChangeRunner.run([PlannedChange(kind: .install, entry: entry(pkg, "1.0.0"))], env: env, onLine: { lines.add($0) })
        XCTAssertEqual(ins.first?.1, .done)
        XCTAssertTrue(lines.all.contains { $0.contains("market_licensing") }, "install output streams")
        let found = SDKScanner.installed(sdk: env.sdk)
        let p = try XCTUnwrap(found.first { $0.path == pkg })
        XCTAssertEqual(p.version, "1.0.0")
        let rem = await ChangeRunner.run([PlannedChange(kind: .remove, entry: CatalogEntry(path: pkg, version: "1.0.0", title: "", channel: .stable, installed: p))], env: env, onLine: { _ in })
        XCTAssertEqual(rem.first?.1, .done)
        XCTAssertNil(SDKScanner.installed(sdk: env.sdk).first { $0.path == pkg })
    }

    /// Approved plan, frames=download: every Pixel's frame comes from Google's repository and matches the table.
    func testEveryFrameInTheTableMatchesGooglesRepository() async throws {
        var env = try scratch()
        env.sdk = env.supportDir.appendingPathComponent("frames-sdk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: env.sdk) }
        let act = DeviceActions(env: env)
        let pixels = DeviceModel.table.filter { $0.skin != nil }
        XCTAssertEqual(pixels.count, 25)
        for model in pixels {
            try await act.downloadFrame(model)
            XCTAssertNotNil(act.frame(for: model), model.id)
        }
    }

    /// The licenses listed before an install must be the ones the real CLI then records, with the license of a package
    /// that is already in the SDK. This breaks first if a CLI version accepts more or fewer of them.
    func testTheRealCLIRecordsTheLicensesShownBeforeAnInstall() async throws {
        var env = try scratch()
        env.sdk = env.supportDir.appendingPathComponent("license-sdk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: env.sdk, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: env.sdk) }
        _ = await Runner.run(env.androidBinary, env.androidArgs(["sdk", "list"]), environment: env.childEnvironment)
        let index = try XCTUnwrap(LicenseIndex.load(sdk: env.sdk))
        let image = try XCTUnwrap(index.packages.first { $0.license == "android-googlexr-license" })
        let dir = env.sdk.appendingPathComponent(image.path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try image.installedXML.write(to: dir.appendingPathComponent("package.xml"), atomically: true, encoding: .utf8)
        let changes = [PlannedChange(kind: .install, entry: entry("extras/google/market_licensing", "1.0.0"))]
        let shown = index.unaccepted(for: changes, sdk: env.sdk).map(\.id)
        XCTAssertEqual(shown, ["android-googlexr-license", "android-sdk-license"])
        let result = await ChangeRunner.run(changes, env: env, onLine: { _ in })
        XCTAssertEqual(result.first?.1, .done)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: env.sdk.appendingPathComponent("licenses").path).sorted(), shown)
    }

    /// The Update button runs `sdk update <path>`; an installed copy whose recorded revision is older must come back to the listed one.
    func testUpdateBringsAnOlderInstalledPackageToTheListedVersion() async throws {
        let env = try scratch()
        let pt = "platform-tools"
        let ins = await Runner.run(env.androidBinary, env.androidArgs(["sdk", "install", pt]), environment: env.childEnvironment)
        XCTAssertEqual(ins.exitCode, 0)
        let xml = env.sdk.appendingPathComponent("\(pt)/package.xml")
        let latest = try XCTUnwrap(SDKScanner.installed(sdk: env.sdk).first { $0.path == pt }).version
        let major = try XCTUnwrap(Int(latest.split(separator: ".").first ?? ""))
        let text = try String(contentsOf: xml, encoding: .utf8)
        try text.replacingOccurrences(of: "<major>\(major)</major>", with: "<major>\(major - 1)</major>").write(to: xml, atomically: true, encoding: .utf8)
        let old = try XCTUnwrap(SDKScanner.installed(sdk: env.sdk).first { $0.path == pt })
        XCTAssertNotEqual(old.version, latest)
        let upd = await ChangeRunner.run([PlannedChange(kind: .update, entry: CatalogEntry(path: pt, version: old.version, title: "", channel: .stable, installed: old, updateTo: latest))], env: env, onLine: { _ in })
        XCTAssertEqual(upd.first?.1, .done)
        XCTAssertEqual(SDKScanner.installed(sdk: env.sdk).first { $0.path == pt }?.version, latest)
    }

    func testUnknownPackageIsReportedAsFailure() async throws {
        let env = try scratch()
        let r = await ChangeRunner.run([PlannedChange(kind: .install, entry: entry("nonexistent/foo", "1.0.0"))], env: env, onLine: { _ in })
        guard case .failed = r.first?.1 else { return XCTFail("expected failure, got \(String(describing: r.first?.1))") }
    }

    func testCancelStopsAnInstallMidDownload() async throws {
        let env = try scratch()
        let change = PlannedChange(kind: .install, entry: entry("build-tools/36.0.0", "36.0.0"))
        let t = Task { await ChangeRunner.run([change], env: env, onLine: { _ in }) }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        t.cancel()
        let r = await t.value
        XCTAssertEqual(r.first?.1, .cancelled)
        let left = await Runner.run("/bin/ps", ["-axo", "command="])
        XCTAssertFalse(left.output.contains("--sdk=\(env.sdk.path) sdk install"), "no install process is left behind")
    }

    func testListThroughTheCLIParsesInScratchSDK() async throws {
        let env = try scratch()
        let r = await Runner.run(env.androidBinary, env.androidArgs(["sdk", "list", "--all", "--all-versions"]), environment: env.childEnvironment)
        let parsed = SDKListParser.parse(r.output)
        XCTAssertGreaterThan(parsed.available.count, 600)
        XCTAssertTrue(parsed.installed.contains { $0.path == "emulator" })
    }

    private func avd(_ env: AMEnvironment, _ name: String) -> AVD { AVDScanner.list(env: env, running: []).first { $0.name == name }! }

    private func tags(_ env: AMEnvironment, _ a: AVD) async -> [String] {
        var out: [String] = []
        let disks = ((try? FileManager.default.contentsOfDirectory(at: a.directory, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "qcow2" }
        for d in disks { out += DeviceActions.snapshotTags(await Runner.run(env.qemuImg.path, ["snapshot", "-l", "-U", d.path]).output) }
        return out
    }

    /// Start (cold), see it running, stop; Quick Boot saved a snapshot on exit; delete it; apps and data remain.
    func testSnapshotLifecycleOnAThrowawayAVD() async throws {
        let env = try scratch()
        let act = DeviceActions(env: env)
        var a = avd(env, "medium_phone")
        try act.setAlwaysColdBoot(a, false)
        a = avd(env, "medium_phone")
        try await act.start(a, cold: true, headless: true)
        let up = await RunningDetector.current()
        XCTAssertTrue(up.contains("medium_phone"))
        try await act.stop(a)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        a = avd(env, "medium_phone")
        let tagsAfterExit = await tags(env, a)
        XCTAssertTrue(tagsAfterExit.contains("default_boot"), "stopping a normal AVD saves a Quick Boot snapshot")
        XCTAssertTrue(a.hasQuickBootSnapshot)
        let userdata = a.directory.appendingPathComponent("userdata-qemu.img.qcow2")
        let sizeBefore = DiskSize.allocated(userdata)
        let res = try await act.deleteQuickBootSnapshot(a)
        a = avd(env, "medium_phone")
        let tagsLeft = await tags(env, a)
        XCTAssertEqual(tagsLeft, [])
        XCTAssertFalse(a.hasQuickBootSnapshot)
        XCTAssertGreaterThan(res.freedBytes, 0)
        XCTAssertTrue(res.removedDirectory)
        XCTAssertLessThanOrEqual(DiskSize.allocated(userdata), sizeBefore)
        let info = await Runner.run(env.qemuImg.path, ["info", "--output=json", "-U", userdata.path])
        XCTAssertTrue(info.output.contains("\"backing-filename\": \"userdata-qemu.img\""), "backing file is kept")
    }

    /// The setting the app offers as "Always cold boot": with forceColdBoot=yes the stop leaves no snapshot.
    func testAlwaysColdBootLeavesNoSnapshotOnExit() async throws {
        let env = try scratch()
        let act = DeviceActions(env: env)
        var a = avd(env, "medium_phone")
        if a.hasQuickBootSnapshot { _ = try await act.deleteQuickBootSnapshot(a) }
        try act.setAlwaysColdBoot(a, true)
        a = avd(env, "medium_phone")
        XCTAssertTrue(a.alwaysColdBoot)
        try await act.start(a, cold: false, headless: true)
        try await act.stop(a)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        a = avd(env, "medium_phone")
        let t = await tags(env, a)
        XCTAssertEqual(t, [])
        XCTAssertFalse(a.hasQuickBootSnapshot)
        try act.setAlwaysColdBoot(a, false)
    }

    func testDeleteAThrowawayCloneThroughTheCLI() async throws {
        let env = try scratch()
        let src = avd(env, "medium_phone")
        let name = "journey_clone"
        let dir = env.avdHome.appendingPathComponent(name + ".avd")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: src.directory.appendingPathComponent("config.ini"), to: dir.appendingPathComponent("config.ini"))
        try "avd.ini.encoding=UTF-8\npath=\(dir.path)\npath.rel=avd/\(name).avd\ntarget=android-36\n".write(to: env.avdHome.appendingPathComponent(name + ".ini"), atomically: true, encoding: .utf8)
        let clone = avd(env, name)
        let listed = await Runner.run(env.androidBinary, env.androidArgs(["emulator", "list"]), environment: env.childEnvironment)
        XCTAssertTrue(listed.output.contains(name))
        try await DeviceActions(env: env).delete(clone)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: env.avdHome.appendingPathComponent(name + ".ini").path))
        XCTAssertNotNil(AVDScanner.list(env: env, running: []).first { $0.name == "medium_phone" }, "other AVDs stay")
    }

    /// The CLI names a device after its profile and refuses a taken name; the app must still make two devices
    /// from one profile under the names typed, leaving nothing behind in the real AVD home but those two.
    func testCreateTwoDevicesFromOneProfileUnderTypedNames() async throws {
        let env = try scratch()
        let act = DeviceActions(env: env)
        let profiles = try await act.profiles()
        XCTAssertTrue(profiles.contains("small_phone"))
        let before = Set(AVDScanner.list(env: env, running: [], withSizes: false).map(\.name))
        let first = try await act.create(profile: "small_phone", displayName: "Journey One")
        let second = try await act.create(profile: "small_phone", displayName: "Journey Two")
        let after = AVDScanner.list(env: env, running: [], withSizes: false)
        XCTAssertEqual(Set(after.map(\.name)).subtracting(before), ["Journey_One", "Journey_Two"])
        XCTAssertEqual([first, second], ["Journey_One", "Journey_Two"])
        let one = try XCTUnwrap(after.first { $0.name == first })
        XCTAssertEqual(one.displayName, "Journey One")
        XCTAssertEqual(one.deviceProfile, "small_phone")
        XCTAssertTrue(one.imageInstalled)
        let listed = await Runner.run(env.androidBinary, env.androidArgs(["emulator", "list"]), environment: env.childEnvironment)
        XCTAssertTrue(listed.output.contains("Journey_One") && listed.output.contains("Journey_Two"), "the CLI sees both: \(listed.output)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: env.supportDir.path).filter { $0.hasPrefix("staging-") }, [])
        let copy = try await act.copy(one, displayName: "Journey Copy")
        XCTAssertEqual(AVDScanner.list(env: env, running: [], withSizes: false).first { $0.name == copy }?.displayName, "Journey Copy")
        for n in [first, second, copy] { try await act.delete(avd(env, n)) }
        XCTAssertEqual(Set(AVDScanner.list(env: env, running: [], withSizes: false).map(\.name)), before)
    }

    /// The user's ask: a Pixel chosen in the form is a device that starts. The scratch SDK needs the emulator,
    /// platform-tools, a Google Play image of API 36.1 or newer and skins/pixel_10.
    func testCreateAndBootAPixel() async throws {
        let env = try scratch()
        let act = DeviceActions(env: env)
        let model = try XCTUnwrap(DeviceModel.table.first { $0.id == "pixel_10" })
        let image = try XCTUnwrap(SystemImage.options(for: model, installed: SDKScanner.installed(sdk: env.sdk, withSizes: false), available: []).first)
        let id = try act.create(model, image: image.path, displayName: "Journey Pixel")
        let config = IniFile.parse(try String(contentsOf: env.avdHome.appendingPathComponent("\(id).avd/config.ini"), encoding: .utf8))
        XCTAssertEqual(config["skin.name"], "pixel_10")
        XCTAssertEqual(config["skin.path"], env.sdk.appendingPathComponent("skins/pixel_10").path)
        let adb = env.sdk.appendingPathComponent("platform-tools/adb").path
        do {
            try await act.start(avd(env, id), cold: true, headless: true)
            let serial = try await act.connectedDevices().emulatorSerials[id]
            let s = try XCTUnwrap(serial)
            func shell(_ command: [String]) async -> String {
                await Runner.run(adb, ["-s", s, "shell"] + command, environment: env.childEnvironment).output.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let size = await shell(["wm", "size"]), density = await shell(["wm", "density"]), booted = await shell(["getprop", "sys.boot_completed"])
            let store = await shell(["pm", "path", "com.android.vending"])
            XCTAssertEqual(booted, "1")
            XCTAssertEqual(size, "Physical size: 1080x2424")
            XCTAssertEqual(density, "Physical density: 420")
            XCTAssertTrue(store.hasPrefix("package:"), "Google Play is on the device: \(store)")
        } catch {
            XCTFail("\(error.localizedDescription)")
        }
        if await RunningDetector.current().contains(id) { try await act.stop(avd(env, id)) }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        try await act.delete(avd(env, id))
        XCTAssertFalse(AVDScanner.list(env: env, running: [], withSizes: false).contains { $0.name == id })
    }

    /// The real CLI's own answer to what a device needs, on an SDK that has nothing: it must name the image without
    /// downloading it, and leave the SDK and its licenses as they were. This breaks first if a CLI version changes its words.
    func testTheRealCLINamesTheImageAndItsLicenseWithoutDownloading() async throws {
        var env = try scratch()
        env.sdk = env.supportDir.appendingPathComponent("empty-sdk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: env.sdk, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: env.sdk) }
        let d = try await DeviceActions(env: env).downloads(for: "small_phone", staging: DeviceStaging(supportDir: env.supportDir))
        XCTAssertEqual(d.packages.filter { $0.path.hasPrefix("system-images/") }.count, 1, "\(d.packages.map(\.path))")
        XCTAssertTrue(d.packages.contains { $0.path == "emulator" })
        XCTAssertTrue(d.licenses.contains { $0.id == "android-sdk-license" })
        XCTAssertGreaterThan(d.licenses.count, 1, "the image has a license of its own")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: env.sdk.path), [])
    }
}
