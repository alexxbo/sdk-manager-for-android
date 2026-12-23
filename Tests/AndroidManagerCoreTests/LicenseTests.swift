import XCTest
@testable import AndroidManagerCore

/// Intent (user's ask): show SDK licenses before the first install. The fixture is CLI 1.1's own package index,
/// cut down to five packages and three licenses.
final class LicenseTests: XCTestCase {
    private func index() throws -> LicenseIndex {
        try XCTUnwrap(LicenseIndex.parse(try fixtureData("license-index/repository.bin")))
    }

    private static let image = "system-images/android-36/google_apis_playstore/arm64-v8a"

    private func change(_ kind: ChangeKind, _ path: String, _ version: String, updateTo: String? = nil) -> PlannedChange {
        PlannedChange(kind: kind, entry: CatalogEntry(path: path, version: version, title: path, channel: .stable, installed: nil, updateTo: updateTo))
    }

    private func install(_ path: String, _ version: String, in env: AMEnvironment) throws {
        let dir = env.sdk.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try LicenseIndex.Package(path: path, title: "", version: version, license: "", archives: [:]).installedXML
            .write(to: dir.appendingPathComponent("package.xml"), atomically: true, encoding: .utf8)
    }

    func testAFreshSDKNeedsTheLicenseOfEachPackageOnce() throws {
        let env = try makeScratchEnv()
        let wanted = [change(.install, "platforms/android-36", "2"), change(.install, "build-tools/36.0.0", "36.0.0"), change(.install, Self.image, "7.0.0")]
        let needed = try index().unaccepted(for: wanted, sdk: env.sdk)
        XCTAssertEqual(needed.map(\.id), ["android-sdk-arm-dbt-license", "android-sdk-license"])
        XCTAssertTrue(needed[1].text.hasPrefix("Terms and Conditions"))
        XCTAssertEqual(needed.map(\.installedOnly), [false, false])
    }

    /// The hash is the one the CLI writes into licenses/android-sdk-license when it accepts.
    func testARecordedHashMeansAcceptedAndAnOlderOneDoesNot() throws {
        let env = try makeScratchEnv()
        let file = env.sdk.appendingPathComponent("licenses/android-sdk-license")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let wanted = [change(.install, "platforms/android-36", "2")]
        try "\nd56f5187479451eabf01fb78af6dfcb131a6481e".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try index().unaccepted(for: wanted, sdk: env.sdk).map(\.id), ["android-sdk-license"])
        try "\nd56f5187479451eabf01fb78af6dfcb131a6481e\n24333f8a63b6825ea9c5514f83c2829b004d1fee".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try index().unaccepted(for: wanted, sdk: env.sdk), [])
    }

    /// The emulator has a stable and a canary revision under different licenses.
    func testTheRevisionPicksTheLicense() throws {
        let env = try makeScratchEnv()
        let i = try index()
        XCTAssertEqual(i.unaccepted(for: [change(.install, "emulator", "37.3.10")], sdk: env.sdk).map(\.id), ["android-sdk-license"])
        XCTAssertEqual(i.unaccepted(for: [change(.install, "emulator", "37.4.5")], sdk: env.sdk).map(\.id), ["android-sdk-preview-license"])
        XCTAssertEqual(i.unaccepted(for: [change(.update, "emulator", "36.0.0", updateTo: "37.3.10")], sdk: env.sdk).map(\.id), ["android-sdk-license"])
    }

    /// Seen with CLI 1.1: an install and an update both record the license of a package that is already in the SDK, if the
    /// index lists its exact revision, and a removal records none.
    func testAnInstallOrUpdateAlsoShowsTheLicenseOfAPackageAlreadyInTheSDK() throws {
        let env = try makeScratchEnv()
        try install(Self.image, "7.0.0", in: env)
        for c in [change(.install, "platforms/android-36", "2"), change(.update, "emulator", "36.0.0", updateTo: "37.3.10")] {
            let shown = try index().unaccepted(for: [c], sdk: env.sdk)
            XCTAssertEqual(shown.map(\.id), ["android-sdk-arm-dbt-license", "android-sdk-license"], c.id)
            XCTAssertEqual(shown.map(\.installedOnly), [true, false], "the dialog has to say why the first one is there")
        }
        XCTAssertEqual(try index().unaccepted(for: [change(.remove, "platforms/android-36", "2")], sdk: env.sdk), [])
        try install(Self.image, "6.0.0", in: env)
        XCTAssertEqual(try index().unaccepted(for: [change(.install, "platforms/android-36", "2")], sdk: env.sdk).map(\.id), ["android-sdk-license"])
    }

    /// Removals run before installs, so the CLI no longer finds the package when it accepts licenses.
    func testAPackageRemovedInTheSameRunIsNotAskedAbout() throws {
        let env = try makeScratchEnv()
        try install(Self.image, "7.0.0", in: env)
        let run = [change(.remove, Self.image, "7.0.0"), change(.install, "platforms/android-36", "2")]
        XCTAssertEqual(try index().unaccepted(for: run, sdk: env.sdk).map(\.id), ["android-sdk-license"])
    }

    /// An install of a new device's packages also accepts the licenses of the packages already there, so those are shown
    /// too, and a package the index does not know is reported instead of installed with its license unseen.
    func testAnInstallShowsEveryLicenseItWouldAccept() throws {
        let env = try makeScratchEnv()
        let i = try index()
        let platform = ListedPackage(path: "platforms/android-36", version: "2", description: "")
        let image = InstalledPackage(path: "system-images/android-36/google_apis_playstore/arm64-v8a", displayName: "", version: "7.0.0",
                                     obsolete: false, directory: "", sizeBytes: 0)
        XCTAssertEqual(i.downloads(installing: [platform], installed: [image], sdk: env.sdk)?.licenses.map(\.id), ["android-sdk-arm-dbt-license", "android-sdk-license"])
        XCTAssertNil(i.downloads(installing: [ListedPackage(path: "platforms/android-99", version: "1", description: "")], installed: [], sdk: env.sdk))
    }

    /// New device names the size of each download before anything is fetched. The emulator
    /// has one archive for each Mac processor; a system image has one for all.
    func testADownloadHasTheSizeOfThisMacsArchive() throws {
        let env = try makeScratchEnv()
        let wanted = [ListedPackage(path: "emulator", version: "37.3.10", description: ""), ListedPackage(path: Self.image, version: "7.0.0", description: "")]
        #if arch(arm64)
        let emulator: Int64 = 420_629_851
        #else
        let emulator: Int64 = 487_638_528
        #endif
        XCTAssertEqual(try index().downloads(installing: wanted, installed: [], sdk: env.sdk)?.packages.map(\.sizeBytes), [emulator, 1_886_527_965])
    }

    func testATruncatedIndexIsUnreadableRatherThanGuessed() throws {
        let data = try fixtureData("license-index/repository.bin")
        XCTAssertNil(LicenseIndex.parse(data.prefix(data.count / 2)))
    }
}
