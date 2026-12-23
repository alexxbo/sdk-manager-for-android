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
}
