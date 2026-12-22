import XCTest
@testable import AndroidManagerCore

/// Intent: tabs as in the IDE (SDK Platforms, SDK Tools) with Stable/Beta/Canary and "Hide obsolete packages".
final class CatalogTests: XCTestCase {
    private func installed(_ path: String, _ version: String, obsolete: Bool = false, size: Int64 = 10) -> InstalledPackage {
        InstalledPackage(path: path, displayName: path, version: version, obsolete: obsolete, directory: "/x/\(path)", sizeBytes: size)
    }

    private func catalog() throws -> [CatalogEntry] {
        let listed = SDKListParser.parse(try fixture("sdk-list-all-all-versions.txt")).available
        return Catalog.build(available: listed, installed: [
            installed("platform-tools", "37.0.0"), installed("tools", "26.1.1", obsolete: true),
            installed("build-tools/37.0.0", "37.0.0"), installed("emulator", "37.3.10"),
        ])
    }

    func testInstalledRowMatchesListingAndFlagsUpdate() throws {
        let pt = try XCTUnwrap(try catalog().first { $0.path == "platform-tools" && $0.isInstalled })
        XCTAssertEqual(pt.updateTo, "37.0.3")
        let em = try XCTUnwrap(try catalog().first { $0.path == "emulator" })
        XCTAssertTrue(em.isInstalled)
        XCTAssertNil(em.updateTo)
    }

    func testPackageMissingFromRepositoryStillGetsARow() throws {
        let tools = try XCTUnwrap(try catalog().first { $0.path == "tools" })
        XCTAssertTrue(tools.isInstalled && tools.obsolete)
    }

    func testObsoleteHiddenByDefaultAndShownOnRequest() throws {
        var f = Catalog.Filter()
        let hidden = Catalog.groups(try catalog(), tab: .tools, filter: f).flatMap(\.entries).map(\.path)
        XCTAssertFalse(hidden.contains("tools"))
        f.hideObsolete = false
        let shown = Catalog.groups(try catalog(), tab: .tools, filter: f).flatMap(\.entries).map(\.path)
        XCTAssertTrue(shown.contains("tools"))
    }

    func testChannelFilterHidesPreviewsUntilChosen() throws {
        var f = Catalog.Filter()
        f.showDetails = true
        func versions(_ f: Catalog.Filter) throws -> [String] {
            Catalog.groups(try catalog(), tab: .tools, filter: f).first { $0.title == "Android SDK Build-Tools" }!.entries.map(\.version)
        }
        XCTAssertFalse(try versions(f).contains("36.0.0-rc.5"))
        f.channel = .beta
        XCTAssertTrue(try versions(f).contains("36.0.0-rc.5"))
    }

    func testPlatformTabGroupsByApiNewestFirstAndKeepsImagesUnderDetails() throws {
        var f = Catalog.Filter()
        let plain = Catalog.groups(try catalog(), tab: .platforms, filter: f)
        XCTAssertEqual(plain.first?.title.hasPrefix("Android API"), true)
        XCTAssertTrue(plain.flatMap(\.entries).allSatisfy { $0.path.hasPrefix("platforms/") })
        f.showDetails = true
        let detailed = Catalog.groups(try catalog(), tab: .platforms, filter: f).flatMap(\.entries)
        XCTAssertTrue(detailed.contains { $0.path.hasPrefix("system-images/") })
    }

    /// Bug: groups with the same API number followed the dictionary's per-launch order, so "Android API 37.2" and
    /// "Android API 37.2-ext25" swapped places between launches. The base platform comes first, then its extensions in
    /// numeric order.
    func testPlatformGroupsWithTheSameApiNumberKeepOneOrder() throws {
        let titles = Catalog.groups(try catalog(), tab: .platforms, filter: Catalog.Filter()).map(\.title)
        XCTAssertEqual(titles.filter { $0.hasPrefix("Android API 37.2") }, ["Android API 37.2", "Android API 37.2-ext25"])
        XCTAssertEqual(titles.filter { $0.hasPrefix("Android API 34") },
                       ["Android API 34", "Android API 34-ext8", "Android API 34-ext10", "Android API 34-ext11", "Android API 34-ext12"])
    }

    func testToolsTabWithoutDetailsListsOnlyTheNewestUninstalledBuildTools() throws {
        let g = Catalog.groups(try catalog(), tab: .tools, filter: Catalog.Filter()).first { $0.title == "Android SDK Build-Tools" }!
        XCTAssertEqual(g.entries.filter { !$0.isInstalled }.count, 1)
        XCTAssertTrue(g.entries.contains { $0.isInstalled && $0.version == "37.0.0" })
    }

    /// Every extras/ path is its own family: with details off each uninstalled one still gets a row.
    func testExtrasKeepsOneRowPerPackageNotOnePerGroup() throws {
        let g = Catalog.groups(try catalog(), tab: .tools, filter: Catalog.Filter()).first { $0.title == "Extras" }!
        XCTAssertTrue(g.entries.contains { $0.path == "extras/google/m2repository" })
        XCTAssertTrue(g.entries.contains { $0.path == "extras/google/market_licensing" })
        XCTAssertGreaterThanOrEqual(g.entries.count, 10)
    }
}
