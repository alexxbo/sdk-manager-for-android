import XCTest
@testable import AndroidManagerCore

/// Intent: Devices tab — AVDs with image, size and running state; wipe like the IDE; snapshot and cold-boot handling.
final class DeviceTests: XCTestCase {
    func testAVDReadFromRealIniAndConfig() throws {
        let env = try makeScratchEnv()
        let avd = try addAVD(env, name: "Pixel_10", files: ["userdata-qemu.img.qcow2"])
        XCTAssertEqual(avd.displayName, "Pixel 10")
        XCTAssertEqual(avd.imageSysdir, "system-images/android-37.2/google_apis_playstore_ps16k/arm64-v8a/")
        XCTAssertEqual(avd.imageLabel, "android-37.2 · google_apis_playstore_ps16k · arm64-v8a")
        XCTAssertEqual(avd.abi, "arm64-v8a")
        XCTAssertFalse(avd.alwaysColdBoot)
        XCTAssertFalse(avd.imageInstalled)
    }

    /// Real config.ini after a start in emulator 37.3.10, which raised a 2 GB data partition to its minimum and saved the
    /// whole file as `key = value`. The device then showed its folder name and "Image not installed".
    func testAVDKeepsItsNameAndImageAfterTheEmulatorRewroteItsConfig() throws {
        let env = try makeScratchEnv()
        let image = env.sdk.appendingPathComponent("system-images/android-37.2/google_apis_playstore_ps16k/arm64-v8a")
        try FileManager.default.createDirectory(at: image, withIntermediateDirectories: true)
        let avd = try addAVD(env, name: "Work_Phone", files: [], config: "emulator_rewritten.config.ini")
        XCTAssertEqual(avd.displayName, "Work phone")
        XCTAssertEqual(avd.imageLabel, "android-37.2 · google_apis_playstore_ps16k · arm64-v8a")
        XCTAssertTrue(avd.imageInstalled)
    }

    /// Real `ps` line of a headless emulator started by the CLI, plus a stale lock file: only the process counts.
    func testRunningComesFromTheProcessTableNotTheLockFile() throws {
        let ps = """
        /Users/x/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64-headless @medium_phone -no-snapshot-load -no-window
        /Applications/Foo.app/Contents/MacOS/Foo --flag
        /Users/x/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64 -avd Pixel_10_2 -netdelay none
        """
        XCTAssertEqual(RunningDetector.names(fromPS: ps), ["medium_phone", "Pixel_10_2"])
        let env = try makeScratchEnv()
        _ = try addAVD(env, name: "Pixel_10", files: ["multiinstance.lock"])
        let listed = AVDScanner.list(env: env, running: RunningDetector.names(fromPS: ps))
        XCTAssertFalse(listed[0].running)
    }

    func testWipeKeepsExactlyTheIDEsSevenFoundationalFiles() async throws {
        // Unique: the destructive actions read the machine-wide process table, where a real AVD of the same name may be running.
        let name = "am_test_" + UUID().uuidString.prefix(8)
        let env = try makeScratchEnv()
        let keep = ["config.ini", "sdcard.img", "user-settings.ini", "boot.prop", "environment.ini", "userdata.img", "environments/"]
        let drop = ["userdata-qemu.img.qcow2", "cache.img", "snapshots/default_boot/ram.bin", "hardware-qemu.ini", "multiinstance.lock", "data/misc/x", "AVD.conf"]
        let avd = try addAVD(env, name: name, files: keep + drop)
        try await DeviceActions(env: env).wipe(avd)
        let left = try FileManager.default.contentsOfDirectory(atPath: avd.directory.path).sorted()
        XCTAssertEqual(left, ["boot.prop", "config.ini", "environment.ini", "environments", "sdcard.img", "user-settings.ini", "userdata.img"])
    }

    func testWipeAndDeleteRefuseARunningDevice() async throws {
        // Unique: the destructive actions read the machine-wide process table, where a real AVD of the same name may be running.
        let name = "am_test_" + UUID().uuidString.prefix(8)
        let env = try makeScratchEnv()
        var avd = try addAVD(env, name: name, files: ["userdata-qemu.img.qcow2"])
        avd.running = true
        do { try await DeviceActions(env: env).wipe(avd); XCTFail("wiped a running device") } catch { XCTAssertEqual(error as? DeviceError, .running(name)) }
        do { try await DeviceActions(env: env).delete(avd); XCTFail("deleted a running device") } catch { XCTAssertEqual(error as? DeviceError, .running(name)) }
        do { _ = try await DeviceActions(env: env).deleteQuickBootSnapshot(avd); XCTFail() } catch { XCTAssertEqual(error as? DeviceError, .running(name)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: avd.directory.appendingPathComponent("userdata-qemu.img.qcow2").path))
    }

    /// The AVD struct says stopped (a stale refresh) but a qemu process for it started since: the process table wins.
    func testDestructiveActionsRecheckTheProcessTable() async throws {
        // Unique: the destructive actions read the machine-wide process table, where a real AVD of the same name may be running.
        let name = "am_test_" + UUID().uuidString.prefix(8)
        let env = try makeScratchEnv()
        let avd = try addAVD(env, name: name, files: ["userdata-qemu.img.qcow2", "cache.img"])
        XCTAssertFalse(avd.running)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 30; true", "qemu-system-aarch64-headless", "-avd", name]
        try p.run()
        defer { p.terminate(); p.waitUntilExit() }
        do { try await DeviceActions(env: env).wipe(avd); XCTFail("wiped a device that started after the refresh") } catch { XCTAssertEqual(error as? DeviceError, .running(name)) }
        do { _ = try await DeviceActions(env: env).deleteQuickBootSnapshot(avd); XCTFail() } catch { XCTAssertEqual(error as? DeviceError, .running(name)) }
        do { try await DeviceActions(env: env).delete(avd); XCTFail() } catch { XCTAssertEqual(error as? DeviceError, .running(name)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: avd.directory.appendingPathComponent("cache.img").path))
    }

    func testAlwaysColdBootChangesOnlyThatLine() throws {
        let env = try makeScratchEnv()
        let avd = try addAVD(env, name: "Pixel_10", files: [])
        let f = avd.directory.appendingPathComponent("config.ini")
        let before = try String(contentsOf: f, encoding: .utf8)
        try DeviceActions(env: env).setAlwaysColdBoot(avd, true)
        let after = try String(contentsOf: f, encoding: .utf8)
        XCTAssertEqual(after, before.replacingOccurrences(of: "fastboot.forceColdBoot=no", with: "fastboot.forceColdBoot=yes"))
        XCTAssertTrue(AVDScanner.list(env: env, running: []).first!.alwaysColdBoot)
    }

    /// Real `qemu-img snapshot -l` output (qemu-img 2.12) from a stopped emulator.
    func testSnapshotTagsFromRealQemuImgOutput() {
        let out = """
        Snapshot list:
        ID        TAG                 VM SIZE                DATE       VM CLOCK
        1         default_boot            68M 2026-12-18 13:46:34   00:00:41.192
        """
        XCTAssertEqual(DeviceActions.snapshotTags(out), ["default_boot"])
        XCTAssertEqual(DeviceActions.snapshotTags(""), [])
    }

    func testSnapshotDirectoryIsReportedAndCounted() throws {
        let env = try makeScratchEnv()
        let avd = try addAVD(env, name: "Pixel_10", files: ["snapshots/default_boot/ram.bin"])
        XCTAssertTrue(avd.hasQuickBootSnapshot)
    }

    /// Real `qemu-img measure` output of Pixel_10's userdata disk (qemu-img 2.12).
    func testRequiredSizeFromRealMeasureOutput() {
        let out = "required size: 8392998912\nfully allocated size: 10739318784\n"
        XCTAssertEqual(DeviceActions.requiredSize(out), 8_392_998_912)
        XCTAssertNil(DeviceActions.requiredSize("qemu-img: error"))
    }

    func testSizesAreEnglishDecimalUnits() {
        XCTAssertEqual(DiskSize.format(12_859_736_064), "12.86 GB")
        XCTAssertEqual(DiskSize.format(65_536), "66 KB")
    }

    func testIniSettingKeepsOtherLines() {
        XCTAssertEqual(IniFile.setting("b", "2", in: "a=1\nb=0\nc=3\n"), "a=1\nb=2\nc=3\n")
        XCTAssertEqual(IniFile.setting("d", "4", in: "a=1\n"), "a=1\nd=4\n")
    }
}
