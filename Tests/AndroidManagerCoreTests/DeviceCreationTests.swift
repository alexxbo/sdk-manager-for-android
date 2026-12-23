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

    /// Bug: the New device form opened with an empty name. On macOS 27 focusing the empty field wrote "" back before the
    /// profiles loaded, and that counted as typing.
    func testNameFollowsTheProfileAfterTheFieldWritesItsOwnTextBack() {
        var name = DeviceNameField()
        name.edit("")
        name.follow(profile: "medium_phone")
        XCTAssertEqual(name.text, "Medium phone")
        name.edit("Medium phone")
        name.follow(profile: "small_phone")
        XCTAssertEqual(name.text, "Small phone")
    }

    /// Intent, from the same bug: the name follows the profile until the person types one.
    func testATypedNameStaysUntilThePersonClearsIt() {
        var name = DeviceNameField()
        name.follow(profile: "medium_phone")
        name.edit("Work phone")
        name.follow(profile: "small_phone")
        XCTAssertEqual(name.text, "Work phone")
        name.edit("")
        name.follow(profile: "medium_tablet")
        XCTAssertEqual(name.text, "Medium tablet")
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

    // MARK: Licenses before a creation downloads anything

    private static let image = "system-images/android-36/google_apis_playstore/arm64-v8a"

    /// A stand-in for `android` that fails as CLI 1.1 does when it cannot store an archive: it asks for the emulator,
    /// then the image, and makes the device once both have a package.xml. It logs the SDK it was given.
    private func fakeCLI(_ env: inout AMEnvironment, failure: String? = nil) throws -> URL {
        let root = env.sdk.deletingLastPathComponent()
        let index = root.appendingPathComponent("index.bin"), log = root.appendingPathComponent("cli.log")
        try fixtureData("license-index/repository.bin").write(to: index)
        let script = """
        #!/bin/sh
        sdk="${2#--sdk=}"
        echo "$sdk" >> "\(log.path)"
        \(failure.map { "echo '\($0)'; exit 1" } ?? "")
        mkdir -p "$sdk/.sdk/refs" "$sdk/.sdk/objects"
        cp "\(index.path)" "$sdk/.sdk/objects/abc"; echo abc > "$sdk/.sdk/refs/remote"
        need() {
          [ -f "$sdk/$1/package.xml" ] && return
          if ! touch "$sdk/.sdk/arch/$2.part" 2>/dev/null; then
            echo "Failed to download package archive for $1: $sdk/.sdk/arch/$2.part"; exit 1
          fi
        }
        need emulator 3ec739595d44092e835f006d806dd380bc8d6dd7
        need \(Self.image) 5b91ef80a5eb60d7b7167528db259c2a12d20e9c
        [ -e "$HOME/.android/avd/$5.ini" ] && { echo "error: AVD $5 already exists"; exit 1; }
        mkdir -p "$HOME/.android/avd/$5.avd"
        echo "path=$HOME/.android/avd/$5.avd" > "$HOME/.android/avd/$5.ini"
        echo "AvdId=$5" > "$HOME/.android/avd/$5.avd/config.ini"
        """
        let cli = root.appendingPathComponent("android")
        try Data(script.utf8).write(to: cli)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        env.androidBinary = cli.path
        return log
    }

    private func install(_ path: String, in env: AMEnvironment) throws {
        let dir = env.sdk.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try fixture("real-sdk/emulator.package.xml").replacingOccurrences(of: "path=\"emulator\"", with: "path=\"\(path.replacingOccurrences(of: "/", with: ";"))\"")
            .write(to: dir.appendingPathComponent("package.xml"), atomically: true, encoding: .utf8)
    }

    private func staged(_ env: AMEnvironment) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: env.supportDir.path)) ?? []).filter { $0.hasPrefix("staging-") }
    }

    func testEveryPackageAndLicenseIsKnownBeforeTheRealSDKIsTouched() async throws {
        var env = try makeScratchEnv()
        let log = try fakeCLI(&env)
        let staging = try DeviceStaging(supportDir: env.supportDir)
        let d = try await DeviceActions(env: env).downloads(for: "medium_phone", staging: staging)
        XCTAssertEqual(d.packages.map(\.path), ["emulator", Self.image])
        XCTAssertEqual(d.packages.map(\.version), ["37.3.10", "7.0.0"], "the archive names the revision: the index also has a canary emulator")
        XCTAssertEqual(d.packages[0].sizeBytes, 420_629_851)
        XCTAssertEqual(d.licenses.map(\.id), ["android-sdk-arm-dbt-license", "android-sdk-license"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: env.sdk.path), [], "the real SDK was written to")
        XCTAssertFalse(try String(contentsOf: log, encoding: .utf8).contains(env.sdk.path + "\n"), "the CLI ran on the real SDK")
    }

    func testAnInstalledPackageOrAcceptedLicenseIsNotAskedAgain() async throws {
        var env = try makeScratchEnv()
        _ = try fakeCLI(&env)
        try install("emulator", in: env)
        let accepted = env.sdk.appendingPathComponent("licenses/android-sdk-license")
        try FileManager.default.createDirectory(at: accepted.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "\n24333f8a63b6825ea9c5514f83c2829b004d1fee".write(to: accepted, atomically: true, encoding: .utf8)
        let act = DeviceActions(env: env)
        let first = try await act.downloads(for: "medium_phone", staging: DeviceStaging(supportDir: env.supportDir))
        XCTAssertEqual(first.packages.map(\.path), [Self.image])
        XCTAssertEqual(first.licenses.map(\.id), ["android-sdk-arm-dbt-license"])
        try install(Self.image, in: env)
        let second = try await act.downloads(for: "medium_phone", staging: DeviceStaging(supportDir: env.supportDir))
        XCTAssertEqual(second.packages, [])
        XCTAssertEqual(second.licenses, [])
    }

    /// Seen with CLI 1.1: installing the image also wrote the license of the emulator that was already there, but not
    /// when that emulator was an older revision than the listed one.
    func testTheLicenseOfAnInstalledPackageIsShownWhenTheInstallWouldAcceptIt() async throws {
        for (version, expected) in [("37.3.10", ["android-sdk-arm-dbt-license", "android-sdk-license"]), ("35.1.1", ["android-sdk-arm-dbt-license"])] {
            var env = try makeScratchEnv()
            _ = try fakeCLI(&env)
            let dir = env.sdk.appendingPathComponent("emulator")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let p = LicenseIndex.Package(path: "emulator", title: "", version: version, license: "", archives: [:])
            try p.installedXML.write(to: dir.appendingPathComponent("package.xml"), atomically: true, encoding: .utf8)
            let d = try await DeviceActions(env: env).downloads(for: "medium_phone", staging: DeviceStaging(supportDir: env.supportDir))
            XCTAssertEqual(d.licenses.map(\.id), expected, "emulator \(version)")
        }
    }

    /// The check ends by making a device in the shared throwaway home, and the CLI refuses a taken name.
    func testTheDeviceIsCreatedAfterTheCheckInTheSameHomeAndNothingStaysBehind() async throws {
        var env = try makeScratchEnv()
        _ = try fakeCLI(&env)
        try install("emulator", in: env)
        try install(Self.image, in: env)
        let act = DeviceActions(env: env)
        let staging = try DeviceStaging(supportDir: env.supportDir)
        _ = try await act.downloads(for: "medium_phone", staging: staging)
        let id = try await act.create(profile: "medium_phone", displayName: "Work phone", staging: staging)
        XCTAssertEqual(AVDScanner.list(env: env, running: []).map(\.name), [id])
        XCTAssertEqual(staged(env), [])
    }

    /// CLI 1.0 hides the path. The app must learn that it does not know, not that nothing is needed.
    func testAnAnswerThatNamesNoArchiveIsAnError() async throws {
        var env = try makeScratchEnv()
        _ = try fakeCLI(&env, failure: "java.nio.file.AccessDeniedException: <elided>")
        do {
            _ = try await DeviceActions(env: env).downloads(for: "medium_phone", staging: DeviceStaging(supportDir: env.supportDir))
            XCTFail("reported downloads it could not know")
        } catch { XCTAssertEqual(error as? DeviceError, .failed("java.nio.file.AccessDeniedException: <elided>")) }
    }

    func testADroppedCheckLeavesNoFolderAndOldLeftoversAreSwept() throws {
        let env = try makeScratchEnv()
        let old = env.supportDir.appendingPathComponent("staging-old"), recent = env.supportDir.appendingPathComponent("staging-recent")
        for u in [old, recent] { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSinceNow: -2 * 86_400)], ofItemAtPath: old.path)
        var staging: DeviceStaging? = try DeviceStaging(supportDir: env.supportDir)
        XCTAssertEqual(staged(env).count, 2, "yesterday's leftover goes, a folder another run may be using stays")
        XCTAssertNotNil(staging)
        staging = nil
        XCTAssertEqual(staged(env), ["staging-recent"])
    }
}
