import XCTest
@testable import AndroidManagerCore

/// Intent: the menu bar lists devices with start, cold start, stop and headless start, and marks SDK updates that the
/// saved package list holds.
final class MenuBarTests: XCTestCase {
    private func offered(running: Bool, emulatorInstalled: Bool = true, cliMissing: Bool = false, cliVersion: String = "1.1.17205650", busy: Bool = false) -> [String] {
        DeviceMenuAction.allCases
            .filter { $0.enabled(running: running, emulatorInstalled: emulatorInstalled, cliMissing: cliMissing, cliVersion: cliVersion, busy: busy) }
            .map(\.title)
    }

    func testAStoppedDeviceOffersTheThreeStartsAndARunningOneOnlyStop() {
        XCTAssertEqual(offered(running: false), ["Start", "Cold boot", "Start headless"])
        XCTAssertEqual(offered(running: true), ["Stop"])
    }

    func testNothingIsOfferedWithoutTheCLIOrWhileAnotherRunHoldsTheApp() {
        XCTAssertEqual(offered(running: false, cliMissing: true), [])
        XCTAssertEqual(offered(running: true, busy: true), [])
    }

    func testWithoutTheEmulatorARunningDeviceCanStillBeStopped() {
        XCTAssertEqual(offered(running: false, emulatorInstalled: false), [])
        XCTAssertEqual(offered(running: true, emulatorInstalled: false), ["Stop"])
    }

    /// Android CLI 1.0 answers `emulator start --headless` with "Unknown option".
    func testHeadlessStartIsNotOfferedByAnOlderCLI() {
        XCTAssertEqual(offered(running: false, cliVersion: "1.0.15985488"), ["Start", "Cold boot"])
        XCTAssertEqual(offered(running: false, cliVersion: ""), ["Start", "Cold boot", "Start headless"])
    }

    private func installed(_ path: String, _ version: String, obsolete: Bool = false) -> InstalledPackage {
        InstalledPackage(path: path, displayName: path, version: version, obsolete: obsolete, directory: "", sizeBytes: 0)
    }

    func testTheMarkCountsOnlyInstalledPackagesWithANewerStableRevisionInTheSavedList() throws {
        let list = SDKListParser.parse(try fixture("sdk-list-all-all-versions.txt")).available
        func newest(_ path: String) throws -> String {
            try XCTUnwrap(list.filter { $0.path == path && $0.channel == .stable }
                .map(\.version).max { VersionOrder.compare($0, $1) == .orderedAscending }, path)
        }
        XCTAssertEqual(Catalog.updates(available: list, installed: [
            installed("platform-tools", "35.0.0"),
            installed("emulator", try newest("emulator")),
        ]).map(\.path), ["platform-tools"])
        XCTAssertEqual(Catalog.updates(available: [], installed: [installed("platform-tools", "35.0.0")]), [])
        XCTAssertEqual(Catalog.updates(available: list, installed: [installed("platform-tools", "35.0.0", obsolete: true)]), [])
    }

    /// Intent: someone who never opens the window learns about a new app version from the menu bar.
    /// The releases are GitHub's real answer, whose newest one is v1.0.0-alpha.2.
    private func menuBar(running version: String, sdkUpdates: Int = 0) throws -> MenuBarUpdates {
        let releases = try XCTUnwrap(UpdateCheck.parse(fixtureData("github/releases.json")))
        return MenuBarUpdates(sdk: sdkUpdates, app: UpdateCheck.newest(above: try XCTUnwrap(SemVer(version)), in: releases))
    }

    func testANewerAppVersionIsOfferedByNumberAndMarksTheIconWithoutAnySDKUpdate() throws {
        let m = try menuBar(running: "1.0.0-alpha.1")
        XCTAssertEqual(m.appTitle, "Update SDK Manager to 1.0.0-alpha.2…")
        XCTAssertNil(m.sdkTitle)
        XCTAssertTrue(m.marked)
        XCTAssertEqual(m.iconLabel, "SDK Manager, version 1.0.0-alpha.2 available")
    }

    func testTheNewestAppVersionIsNotOfferedAnUpdateAndLeavesTheMarkToTheSDK() throws {
        let quiet = try menuBar(running: "1.0.0-alpha.2")
        XCTAssertNil(quiet.appTitle)
        XCTAssertFalse(quiet.marked)
        XCTAssertEqual(quiet.iconLabel, "SDK Manager")
        let sdkOnly = try menuBar(running: "1.0.0-alpha.2", sdkUpdates: 1)
        XCTAssertTrue(sdkOnly.marked)
        XCTAssertEqual(sdkOnly.iconLabel, "SDK Manager, SDK updates available")
    }
}
