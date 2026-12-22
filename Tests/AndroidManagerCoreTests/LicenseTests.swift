import XCTest
@testable import AndroidManagerCore

/// Intent (user's ask): show SDK licenses before the first install. The fixture is CLI 1.1's own package index,
/// cut down to five packages and three licenses.
final class LicenseTests: XCTestCase {
    private func index() throws -> LicenseIndex {
        try XCTUnwrap(LicenseIndex.parse(try fixtureData("license-index/repository.bin")))
    }

    func testAFreshSDKNeedsTheLicenseOfEachPackageOnce() throws {
        let env = try makeScratchEnv()
        let wanted = [(path: "platforms/android-36", version: "2"), (path: "build-tools/36.0.0", version: "36.0.0"),
                      (path: "system-images/android-36/google_apis_playstore/arm64-v8a", version: "7.0.0")]
        let needed = try index().unaccepted(for: wanted, sdk: env.sdk)
        XCTAssertEqual(needed.map(\.id), ["android-sdk-arm-dbt-license", "android-sdk-license"])
        XCTAssertTrue(needed[1].text.hasPrefix("Terms and Conditions"))
    }

    /// The hash is the one the CLI writes into licenses/android-sdk-license when it accepts.
    func testARecordedHashMeansAcceptedAndAnOlderOneDoesNot() throws {
        let env = try makeScratchEnv()
        let file = env.sdk.appendingPathComponent("licenses/android-sdk-license")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let wanted = [(path: "platforms/android-36", version: "2")]
        try "\nd56f5187479451eabf01fb78af6dfcb131a6481e".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try index().unaccepted(for: wanted, sdk: env.sdk).map(\.id), ["android-sdk-license"])
        try "\nd56f5187479451eabf01fb78af6dfcb131a6481e\n24333f8a63b6825ea9c5514f83c2829b004d1fee".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try index().unaccepted(for: wanted, sdk: env.sdk), [])
    }

    /// The emulator has a stable and a canary revision under different licenses.
    func testTheRevisionPicksTheLicense() throws {
        let env = try makeScratchEnv()
        let i = try index()
        XCTAssertEqual(i.unaccepted(for: [(path: "emulator", version: "37.3.10")], sdk: env.sdk).map(\.id), ["android-sdk-license"])
        XCTAssertEqual(i.unaccepted(for: [(path: "emulator", version: "37.4.5")], sdk: env.sdk).map(\.id), ["android-sdk-preview-license"])
    }

    func testATruncatedIndexIsUnreadableRatherThanGuessed() throws {
        let data = try fixtureData("license-index/repository.bin")
        XCTAssertNil(LicenseIndex.parse(data.prefix(data.count / 2)))
    }
}
