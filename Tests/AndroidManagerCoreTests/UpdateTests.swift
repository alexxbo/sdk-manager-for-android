import Foundation
import XCTest
@testable import AndroidManagerCore

final class SemVerTests: XCTestCase {
    func v(_ s: String) -> SemVer { SemVer(s)! }

    /// SemVer 2.0 rule 11: numeric pre-release parts compare as numbers, so alpha.10 is newer than alpha.9.
    func testNumericPreReleasePartsCompareAsNumbers() {
        XCTAssertTrue(v("1.0.0-alpha.9") < v("1.0.0-alpha.10"))
        XCTAssertTrue(v("1.0.0-alpha.2") < v("1.0.0-alpha.3"))
    }

    func testReleaseIsNewerThanItsPreReleasesAndPreReleasesOrderByName() {
        XCTAssertTrue(v("1.0.0-rc.1") < v("1.0.0"))
        XCTAssertTrue(v("1.0.0-alpha.2") < v("1.0.0-beta.1"))
        XCTAssertTrue(v("1.0.0-alpha") < v("1.0.0-alpha.1"))
        XCTAssertTrue(v("1.0.0-alpha.1") < v("1.0.0-alpha.beta"))
        XCTAssertTrue(v("1.9.0") < v("1.10.0"))
    }

    func testTagPrefixAndBuildMetadata() {
        XCTAssertEqual(v("v1.0.0-alpha.2"), v("1.0.0-alpha.2+7"))
        XCTAssertEqual(v("v1.0.0-alpha.2").description, "1.0.0-alpha.2")
    }

    func testRejectsWhatIsNotAVersion() {
        for s in ["dev", "0.0.0-dev.", "1.0", "1.0.0-", "a.b.c", ""] { XCTAssertNil(SemVer(s), s) }
        XCTAssertNotNil(SemVer("0.0.0-dev"))
    }
}

final class UpdateCheckTests: XCTestCase {
    /// The real answer of the releases endpoint for this repository: two pre-releases, so /releases/latest would be a 404.
    func releases() throws -> [Release] { try XCTUnwrap(UpdateCheck.parse(fixtureData("github/releases.json"))) }

    func testParsesTheRealReleasesResponse() throws {
        let r = try releases()
        XCTAssertEqual(r.map(\.tag), ["v1.0.0-alpha.2", "v1.0.0-alpha.1"])
        XCTAssertTrue(r.allSatisfy(\.prerelease))
        XCTAssertEqual(r[0].url, "https://github.com/alexxbo/sdk-manager-for-android/releases/tag/v1.0.0-alpha.2")
    }

    func testPreReleaseInstallIsOfferedTheNewerPreRelease() throws {
        let n = UpdateCheck.newest(above: SemVer("1.0.0-alpha.1")!, in: try releases())
        XCTAssertEqual(n?.tag, "v1.0.0-alpha.2")
    }

    func testUpToDateInstallIsOfferedNothing() throws {
        XCTAssertNil(UpdateCheck.newest(above: SemVer("1.0.0-alpha.2")!, in: try releases()))
        XCTAssertNil(UpdateCheck.newest(above: SemVer("1.0.0")!, in: try releases()))
    }

    /// A stable install stays off pre-releases, and moves to the stable release that follows them.
    func testStableInstallSkipsPreReleases() throws {
        let stable = Release(tag: "v1.0.0", prerelease: false, url: "https://example.test/1.0.0")
        let list = try releases()
        XCTAssertNil(UpdateCheck.newest(above: SemVer("0.9.0")!, in: list))
        XCTAssertEqual(UpdateCheck.newest(above: SemVer("0.9.0")!, in: [stable] + list)?.tag, "v1.0.0")
    }

    func testDraftsAndNonVersionTagsAreSkipped() throws {
        let json = """
        [{"tag_name":"v2.0.0","draft":true,"prerelease":false,"html_url":"https://example.test/2"},
         {"tag_name":"nightly","draft":false,"prerelease":true,"html_url":"https://example.test/n"},
         {"tag_name":"v1.0.1","draft":false,"prerelease":false,"html_url":"https://example.test/1"}]
        """
        let r = try XCTUnwrap(UpdateCheck.parse(Data(json.utf8)))
        XCTAssertEqual(r.map(\.tag), ["v1.0.1"])
    }

    func testAnErrorBodyIsNotAReleaseList() {
        XCTAssertNil(UpdateCheck.parse(Data(#"{"message":"Not Found","documentation_url":"https://docs.github.com"}"#.utf8)))
        XCTAssertNil(UpdateCheck.parse(Data("<html>".utf8)))
    }

    /// Asked for after 1.1.0 came out 39 minutes after a daily check and stayed hidden at the next day's launch.
    func testChecksAtMostOncePerHour() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(UpdateCheck.isDue(lastCheck: nil, now: now))
        XCTAssertFalse(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-59 * 60), now: now))
        XCTAssertTrue(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-60 * 60), now: now))
        XCTAssertTrue(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(3600), now: now), "a clock set back must not stop checks for good")
    }

    func testStoreKeepsTheCheckTimeAndReleases() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("am-update-\(UUID().uuidString)")
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        try UpdateStore(checkedAt: when, releases: try releases()).save(supportDir: dir)
        let back = try XCTUnwrap(UpdateStore.load(supportDir: dir))
        XCTAssertEqual(back.checkedAt, when)
        XCTAssertEqual(back.releases, try releases())
        XCTAssertNil(UpdateStore.load(supportDir: dir.appendingPathComponent("none")))
    }
}

final class InstallDetectorTests: XCTestCase {
    let app = "/Applications/SDK Manager for Android.app"

    /// A Homebrew prefix in a scratch folder, with the real receipt and cask config of a tap install.
    func prefix(receipt: String? = "brew/INSTALL_RECEIPT.json", config: String? = "brew/config.json", brew: Bool = true) throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("am-prefix-\(UUID().uuidString)")
        let meta = root.appendingPathComponent("Caskroom/sdk-manager-for-android/.metadata")
        try FileManager.default.createDirectory(at: meta, withIntermediateDirectories: true)
        if let receipt { try fixtureData(receipt).write(to: meta.appendingPathComponent("INSTALL_RECEIPT.json")) }
        if let config { try fixtureData(config).write(to: meta.appendingPathComponent("config.json")) }
        if brew {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("bin"), withIntermediateDirectories: true)
            let b = root.appendingPathComponent("bin/brew")
            try Data("#!/bin/sh\n".utf8).write(to: b)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: b.path)
        }
        return root.path
    }

    func testTapInstallInTheCaskAppdir() throws {
        let p = try prefix()
        XCTAssertEqual(InstallDetector.detect(bundlePath: app, prefixes: [p]), .tap(brew: p + "/bin/brew"))
    }

    func testNoReceiptMeansDMG() throws {
        XCTAssertEqual(InstallDetector.detect(bundlePath: app, prefixes: [try prefix(receipt: nil)]), .dmg)
        XCTAssertEqual(InstallDetector.detect(bundlePath: app, prefixes: ["/nonexistent-prefix"]), .dmg)
    }

    func testAnotherTapIsNotOurs() throws {
        let p = try prefix()
        let other = BrewCask(tap: "someone/tap", token: "sdk-manager-for-android")
        XCTAssertEqual(InstallDetector.detect(bundlePath: app, cask: other, prefixes: [p]), .dmg)
    }

    /// A copy of the app dragged to another folder is not what brew would replace.
    func testBundleOutsideTheAppdirIsDMG() throws {
        let p = try prefix()
        XCTAssertEqual(InstallDetector.detect(bundlePath: "/Users/demo/Downloads/SDK Manager for Android.app", prefixes: [p]), .dmg)
    }

    /// Finder's "Keep Both" copy beside the brew-installed app sits in the same appdir but is not the cask's app.
    func testAnotherAppInTheSameAppdirIsDMG() throws {
        let p = try prefix()
        XCTAssertEqual(InstallDetector.detect(bundlePath: "/Applications/SDK Manager for Android 2.app", prefixes: [p]), .dmg)
        XCTAssertEqual(InstallDetector.detect(bundlePath: app, prefixes: [p]), .tap(brew: p + "/bin/brew"))
    }

    func testReceiptWithoutABrewExecutableIsDMG() throws {
        XCTAssertEqual(InstallDetector.detect(bundlePath: app, prefixes: [try prefix(brew: false)]), .dmg)
    }

    func testCaskInstalledWithAnExplicitAppdir() throws {
        let p = try prefix(config: nil)
        let meta = URL(fileURLWithPath: p).appendingPathComponent("Caskroom/sdk-manager-for-android/.metadata/config.json")
        try Data(#"{"default":{"appdir":"/Applications"},"explicit":{"appdir":"/Users/demo/Apps"}}"#.utf8).write(to: meta)
        XCTAssertEqual(InstallDetector.detect(bundlePath: "/Users/demo/Apps/SDK Manager for Android.app", prefixes: [p]), .tap(brew: p + "/bin/brew"))
        XCTAssertEqual(InstallDetector.detect(bundlePath: app, prefixes: [p]), .dmg)
    }

    func testCaskNameFromEnvironment() {
        XCTAssertEqual(BrewCask.current(environment: [:]), .release)
        XCTAssertEqual(BrewCask.current(environment: ["AM_CASK": "scratch/tap/spike"]), BrewCask(tap: "scratch/tap", token: "spike"))
        XCTAssertEqual(BrewCask.current(environment: ["AM_CASK": "junk"]), .release)
    }
}

final class BrewUpdateTests: XCTestCase {
    /// A scratch bundle at 1.0.0-alpha.2 and a stand-in `brew` that logs its arguments and, on `upgrade`, writes `newVersion`.
    /// The real brew is exercised by the live run; this checks the order, the failure paths and what the app does afterwards.
    func scene(newVersion: String, failOn: String? = nil) throws -> (brew: String, bundle: URL, log: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("am-brew-\(UUID().uuidString)")
        let bundle = root.appendingPathComponent("SDK Manager for Android.app")
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        try NSDictionary(dictionary: ["CFBundleShortVersionString": "1.0.0-alpha.2"]).write(to: plist)
        let log = root.appendingPathComponent("brew.log")
        let script = """
        #!/bin/sh
        echo "$1 $2 $3 NO_AUTO_UPDATE=$HOMEBREW_NO_AUTO_UPDATE" >> "\(log.path)"
        [ "$1" = "\(failOn ?? "")" ] && { echo "Error: boom"; exit 1; }
        if [ "$1" = "upgrade" ]; then
          /usr/bin/plutil -replace CFBundleShortVersionString -string "\(newVersion)" "\(plist.path)"
        fi
        exit 0
        """
        let brew = root.appendingPathComponent("brew")
        try Data(script.utf8).write(to: brew)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
        return (brew.path, bundle, log)
    }

    func run(_ s: (brew: String, bundle: URL, log: URL)) async throws -> SemVer {
        try await BrewUpdate.run(brew: s.brew, cask: .release, bundle: s.bundle, running: SemVer("1.0.0-alpha.2")!, environment: ProcessInfo.processInfo.environment) { _ in }
    }

    func testUpdatesThenUpgradesTheCaskAndClearsQuarantine() async throws {
        let s = try scene(newVersion: "1.0.0-alpha.3")
        let q = Process()
        q.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        q.arguments = ["-w", "com.apple.quarantine", "0181;6b264728;Safari;", s.bundle.path]
        try q.run(); q.waitUntilExit()
        XCTAssertTrue(try xattrs(s.bundle).contains("com.apple.quarantine"), "the setup did not quarantine the bundle")

        let now = try await run(s)

        XCTAssertEqual(now, SemVer("1.0.0-alpha.3"))
        XCTAssertEqual(try String(contentsOf: s.log).split(separator: "\n").map(String.init),
                       ["update   NO_AUTO_UPDATE=1", "upgrade --cask alexxbo/tap/sdk-manager-for-android NO_AUTO_UPDATE=1"])
        XCTAssertFalse(try xattrs(s.bundle).contains("com.apple.quarantine"))
    }

    func testFailedUpdateStopsBeforeTheUpgrade() async throws {
        let s = try scene(newVersion: "1.0.0-alpha.3", failOn: "update")
        do { _ = try await run(s); XCTFail("expected a failure") } catch let e as BrewUpdate.Failure {
            guard case .failed(let m) = e else { return XCTFail("\(e)") }
            XCTAssertTrue(m.contains("brew update failed"))
        }
        XCTAssertEqual(try String(contentsOf: s.log).split(separator: "\n").count, 1)
    }

    func testFailedUpgradeIsReported() async throws {
        let s = try scene(newVersion: "1.0.0-alpha.3", failOn: "upgrade")
        do { _ = try await run(s); XCTFail("expected a failure") } catch let e as BrewUpdate.Failure {
            guard case .failed(let m) = e else { return XCTFail("\(e)") }
            XCTAssertTrue(m.contains("brew upgrade failed"))
        }
    }

    /// The tap gets the new cask a few minutes after a release; until then brew upgrade succeeds and changes nothing,
    /// and relaunching would just reopen the old version.
    func testUpgradeThatLeavesTheSameVersionIsNotARestart() async throws {
        let s = try scene(newVersion: "1.0.0-alpha.2")
        do { _ = try await run(s); XCTFail("expected a failure") } catch let e as BrewUpdate.Failure {
            XCTAssertEqual(e, .notYetPublished(running: "1.0.0-alpha.2"))
        }
    }

    private func xattrs(_ u: URL) throws -> String {
        let p = Process(); let out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr"); p.arguments = [u.path]; p.standardOutput = out
        try p.run(); p.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
}
