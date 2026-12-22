import XCTest
@testable import AndroidManagerCore

/// Intent (user's ask): install the packages projects name but the SDK lacks. The catalog is the CLI's real listing.
final class MissingPackagesTests: XCTestCase {
    private func catalog(installed: [InstalledPackage] = []) throws -> [CatalogEntry] {
        Catalog.build(available: SDKListParser.parse(try fixture("sdk-list-all-all-versions.txt")).available, installed: installed)
    }

    private func installed(_ path: String) -> InstalledPackage {
        InstalledPackage(path: path, displayName: path, version: "1.0.0", obsolete: false, directory: "", sizeBytes: 0)
    }

    func testNamesResolveToRepositoryPackagesAndInstalledOnesAreLeftOut() throws {
        var u = ProjectUsage()
        u.compileSdks = ["36", "37", "37.0", "35", "36.1"]
        u.buildTools = ["36.0.0"]
        u.ndks = ["27.1.12297006"]
        let have = [installed("platforms/android-35"), installed("platforms/android-36.1")]
        let m = MissingPackages.find(u, installed: have, catalog: try catalog(installed: have))
        XCTAssertEqual(m.entries.map(\.path), ["build-tools/36.0.0", "ndk/27.1.12297006", "platforms/android-36", "platforms/android-37.0"])
        XCTAssertEqual(m.unlisted, [])
    }

    func testANameTheRepositoryDoesNotOfferIsListedApart() throws {
        var u = ProjectUsage()
        u.compileSdks = ["99"]
        let m = MissingPackages.find(u, installed: [], catalog: try catalog())
        XCTAssertEqual(m.entries, [])
        XCTAssertEqual(m.unlisted, ["platforms/android-99"])
    }
}
