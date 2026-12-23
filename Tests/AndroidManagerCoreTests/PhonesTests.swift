import XCTest
@testable import AndroidManagerCore

/// Intent: Devices tab — list the phones adb sees, mirror them with `android device hub` (CLI 1.1) and install dropped APKs.
final class PhonesTests: XCTestCase {
    /// `adb devices -l` from platform-tools 37 with a phone and two emulators; the phone's serial is replaced.
    private let listing = """
    * daemon not running; starting now at tcp:5037
    * daemon started successfully
    List of devices attached
    ZY22EXAMPLE            device usb:34603008X product:lionl_ge model:moto_e14 device:lionl transport_id:2
    emulator-5554          device product:sdk_gphone16k_arm64 model:sdk_gphone16k_arm64 device:emu64a16k transport_id:1
    emulator-5556          offline transport_id:3

    """

    func testListingGivesSerialStateAndModelAndSkipsServerNotices() {
        let found = ADBDevice.parse(listing)
        XCTAssertEqual(found.map(\.serial), ["ZY22EXAMPLE", "emulator-5554", "emulator-5556"])
        XCTAssertEqual(found.map(\.state), ["device", "device", "offline"])
        XCTAssertEqual(found.map(\.name), ["moto e14", "sdk gphone16k arm64", "emulator-5556"])
    }

    /// An executable shell script standing in for a tool.
    private func script(_ url: URL, _ body: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ("#!/bin/sh\n" + body).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// Emulators already have a row as devices, so only phones are listed; a running one is found by its AVD name.
    func testPhonesAreListedAndRunningEmulatorsAreMatchedToTheirAVD() async throws {
        let env = try makeScratchEnv()
        let act = DeviceActions(env: env)
        // `emu avd name` answers with the name and "OK" on CRLF lines.
        try script(act.adb, """
        if [ "$1" = devices ]; then cat <<'EOF'
        \(listing)
        EOF
        elif [ "$2" = emulator-5554 ]; then printf 'Pixel_10\\r\\nOK\\r\\n'
        else exit 1
        fi
        """)
        let found = try await act.connectedDevices()
        XCTAssertEqual(found.phones.map(\.serial), ["ZY22EXAMPLE"])
        XCTAssertEqual(found.emulatorSerials, ["Pixel_10": "emulator-5554"])
    }

    func testInstallSendsEveryFileToTheChosenDevice() async throws {
        var env = try makeScratchEnv()
        let cli = env.sdk.appendingPathComponent("android")
        try script(cli, "for a in \"$@\"; do echo \"$a\"; done")
        env.androidBinary = cli.path
        let lines = LockedLines()
        let apks = [URL(fileURLWithPath: "/tmp/My Builds/base.apk"), URL(fileURLWithPath: "/tmp/My Builds/split,config.apk")]
        try await DeviceActions(env: env).install(apks: apks, serial: "ZY22EXAMPLE", onLine: { lines.add($0) })
        XCTAssertEqual(lines.all, ["--no-metrics", "--sdk=\(env.sdk.path)", "install", "--device=ZY22EXAMPLE",
                                   "/tmp/My Builds/base.apk", "/tmp/My Builds/split,config.apk"])
    }

    func testFailedInstallAndMirrorReportTheCLIsLastLine() async throws {
        var env = try makeScratchEnv()
        let cli = env.sdk.appendingPathComponent("android")
        try script(cli, "echo Installing; echo 'device offline'; exit 1")
        env.androidBinary = cli.path
        let act = DeviceActions(env: env)
        do { try await act.install(apks: [URL(fileURLWithPath: "/tmp/a.apk")], serial: "x"); XCTFail("install passed") }
        catch { XCTAssertEqual(error as? DeviceError, .failed("device offline")) }
        do { try await act.mirror(serial: "x"); XCTFail("mirror passed") }
        catch { XCTAssertEqual(error as? DeviceError, .failed("device offline")) }
    }

    /// Both versions are real: 1.0 is what a stale ~/.android/bin still runs, and it has no `device hub`.
    func testMirroringNeedsCLI11() {
        XCTAssertFalse(MirrorSupport.supported(cliVersion: "1.0.15985488"))
        XCTAssertTrue(MirrorSupport.supported(cliVersion: "1.1.17205650"))
        XCTAssertFalse(MirrorSupport.supported(cliVersion: ""))
    }
}
