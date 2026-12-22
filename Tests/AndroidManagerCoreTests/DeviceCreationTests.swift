import XCTest
@testable import AndroidManagerCore

/// Intent (ANSM-43, builder brief 1): the Devices tab creates a device from a CLI profile, lets the person name it,
/// and copies a device.
final class DeviceCreationTests: XCTestCase {
    /// Real output of `android emulator create --list-profiles` on a home that had never run the CLI: banner first.
    func testProfilesComeFromRealOutputAfterTheFirstRunBanner() throws {
        XCTAssertEqual(ProfileList.parse(try fixture("emulator-create-list-profiles.txt")),
                       ["foldable_1_1", "foldable_4_3", "large_desktop", "medium_desktop", "medium_phone", "medium_tablet", "small_desktop", "small_phone"])
    }

    func testIdentifierKeepsOnlyWhatAvdManagerAllows() {
        XCTAssertEqual(DeviceNaming.identifier(for: "  My Pixel 7 (test)! "), "My_Pixel_7_test")
        XCTAssertEqual(DeviceNaming.identifier(for: "Pixel_7-API.36"), "Pixel_7-API.36")
        XCTAssertEqual(DeviceNaming.identifier(for: "Телефон"), "")
    }

    func testUniqueSuffixIgnoresCaseBecauseTheVolumeDoes() {
        XCTAssertEqual(DeviceNaming.unique("Pixel", taken: ["pixel", "Pixel_2"]), "Pixel_3")
        XCTAssertEqual(DeviceNaming.unique("Pixel", taken: ["Other"]), "Pixel")
    }

    /// Real files the CLI wrote for `emulator create small_phone`: the CLI's id is "Small_Phone", the folder "small_phone".
    func testRelocationRewritesTheNameFilesAndNothingElse() throws {
        let dir = URL(fileURLWithPath: "/Users/x/.android/avd/Work_Phone.avd")
        let ini = try fixture("small_phone.ini"), config = try fixture("small_phone.config.ini")
        let out = AVDFiles.relocated(ini: ini, config: config, id: "Work_Phone", directory: dir, displayName: "Work phone")
        XCTAssertEqual(out.ini, ini.replacingOccurrences(of: "small_phone", with: "Work_Phone"))
        XCTAssertEqual(out.config, config.replacingOccurrences(of: "AvdId=Small_Phone", with: "AvdId=Work_Phone")
            .replacingOccurrences(of: "avd.ini.displayname=Small Phone", with: "avd.ini.displayname=Work phone"))
    }

    func testCopyMakesAnIndependentDeviceUnderTheNewName() async throws {
        // Unique: copy reads the machine-wide process table, where a real AVD of the same name may be running.
        let name = "am_test_" + UUID().uuidString.prefix(8)
        let env = try makeScratchEnv()
        let src = try addAVD(env, name: name, files: ["userdata-qemu.img.qcow2", "sdcard.img", "snapshots/default_boot/ram.bin", "hardware-qemu.ini", "multiinstance.lock"])
        let id = try await DeviceActions(env: env).copy(src, displayName: "Pixel copy")
        XCTAssertEqual(id, "Pixel_copy")
        let copy = try XCTUnwrap(AVDScanner.list(env: env, running: []).first { $0.name == id })
        XCTAssertEqual(copy.displayName, "Pixel copy")
        XCTAssertEqual(copy.directory.lastPathComponent, "Pixel_copy.avd")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: copy.directory.path).sorted(),
                       ["config.ini", "sdcard.img", "snapshots", "userdata-qemu.img.qcow2"])
        let ini = IniFile.parse(try String(contentsOf: env.avdHome.appendingPathComponent("Pixel_copy.ini"), encoding: .utf8))
        XCTAssertEqual(ini["path"], copy.directory.path)
        XCTAssertEqual(ini["path.rel"], "avd/Pixel_copy.avd")
        let original = try XCTUnwrap(AVDScanner.list(env: env, running: []).first { $0.name == name })
        XCTAssertEqual(original.displayName, "Pixel 10")
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.directory.appendingPathComponent("hardware-qemu.ini").path))
    }

    func testCopyTakesAFreeNameWhenTheTypedOneIsTaken() async throws {
        let name = "am_test_" + UUID().uuidString.prefix(8)
        let env = try makeScratchEnv()
        let src = try addAVD(env, name: name, files: [])
        let a = try await DeviceActions(env: env).copy(src, displayName: "Twin")
        let b = try await DeviceActions(env: env).copy(src, displayName: "twin")
        XCTAssertEqual([a, b], ["Twin", "twin_2"])
    }

    func testCopyRefusesARunningDeviceAndAnEmptyName() async throws {
        let name = "am_test_" + UUID().uuidString.prefix(8)
        let env = try makeScratchEnv()
        var src = try addAVD(env, name: name, files: [])
        do { _ = try await DeviceActions(env: env).copy(src, displayName: "   "); XCTFail("accepted an empty name") }
        catch { XCTAssertEqual(error as? DeviceError, .failed("Enter a name with at least one letter or digit.")) }
        src.running = true
        do { _ = try await DeviceActions(env: env).copy(src, displayName: "X"); XCTFail("copied a running device") }
        catch { XCTAssertEqual(error as? DeviceError, .running(name)) }
        XCTAssertEqual(AVDScanner.list(env: env, running: []).count, 1)
    }
}
