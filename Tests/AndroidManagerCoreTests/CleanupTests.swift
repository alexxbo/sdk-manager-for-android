import XCTest
@testable import AndroidManagerCore

/// Intent (ANSM-43, disk cleanup beyond SDK packages): list system images no device uses, ~/.android caches and Gradle
/// versions no project names, with sizes, and move them to the Trash only. All paths are under a scratch home.
final class CleanupTests: XCTestCase {
    private func make(_ env: AMEnvironment, _ rel: String, bytes: Int = 10_000) throws {
        let u = URL(fileURLWithPath: env.home).appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: u)
    }

    func testGradleVersionGroupsItsDistributionsAndVersionCachesButNotTheSharedCache() throws {
        let env = try makeScratchEnv()
        try make(env, ".gradle/wrapper/dists/gradle-8.5-bin/abc123/gradle-8.5/lib/a.jar")
        try make(env, ".gradle/wrapper/dists/gradle-8.5-all/def456/gradle-8.5/lib/a.jar")
        try make(env, ".gradle/wrapper/dists/gradle-8.14.3-bin/aaa/gradle-8.14.3/lib/a.jar")
        try make(env, ".gradle/caches/8.5/generated-gradle-jars/x.jar")
        try make(env, ".gradle/caches/modules-2/files-2.1/big.jar", bytes: 1_000_000)
        try make(env, ".gradle/daemon/8.5/daemon.log")
        let items = Cleanup.gradleVersions(home: env.home)
        XCTAssertEqual(Set(items.map(\.key)), ["8.5", "8.14.3"])
        let v85 = try XCTUnwrap(items.first { $0.key == "8.5" })
        XCTAssertEqual(v85.urls.count, 4)
        XCTAssertFalse(items.flatMap(\.urls).contains { $0.path.contains("modules-2") })
        XCTAssertGreaterThan(v85.sizeBytes, 30_000)
    }

    func testOnlyRefillableAndroidCachesAreListed() throws {
        let env = try makeScratchEnv()
        try make(env, ".android/cache/a.xml")
        try make(env, ".android/adbkey", bytes: 50)
        try make(env, ".android/avd/Pixel.ini", bytes: 50)
        XCTAssertEqual(Cleanup.androidCaches(home: env.home).map(\.key), ["cache"])
    }

    /// Real wrapper file: Gradle writes the colon escaped.
    func testScanReadsTheWrapperVersionFromARealWrapperFile() throws {
        var u = ProjectUsage()
        ProjectScanner.scan(text: """
        distributionBase=GRADLE_USER_HOME
        distributionPath=wrapper/dists
        distributionUrl=https\\://services.gradle.org/distributions/gradle-8.14.3-bin.zip
        zipStoreBase=GRADLE_USER_HOME
        """, into: &u)
        XCTAssertEqual(u.gradleVersions, ["8.14.3"])
    }

    func testScanFindsWrapperFilesInsideAProject() throws {
        let env = try makeScratchEnv()
        let root = try XCTUnwrap(env.projectsRoot)
        let f = root.appendingPathComponent("app/gradle/wrapper/gradle-wrapper.properties")
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "distributionUrl=https\\://services.gradle.org/distributions/gradle-8.5-all.zip\n".write(to: f, atomically: true, encoding: .utf8)
        XCTAssertEqual(ProjectScanner.scan(root: root).usage.gradleVersions, ["8.5"])
    }

    /// A scan saved by an earlier version knows no wrapper files, so it must not mark every Gradle version unused.
    func testAnEarlierSavedScanMarksNoGradleVersion() throws {
        let old = #"{"date":"2026-12-19T10:00:00Z","root":"/p","usage":{"compileSdks":["36"],"buildTools":[],"ndks":[],"filesScanned":1,"projects":1}}"#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let scan = try dec.decode(ScanResult.self, from: Data(old.utf8))
        let item = CleanupItem(kind: .gradle, key: "8.5", name: "Gradle 8.5", detail: "", urls: [], sizeBytes: 1)
        XCTAssertNil(DiskReport.build(installed: [], avds: [], scan: scan, cleanup: [item]).first?.notFoundInProjects)
    }

    func testGradleVersionIsUnusedOnlyWhenNoProjectNamesIt() {
        func item(_ v: String) -> CleanupItem { CleanupItem(kind: .gradle, key: v, name: "Gradle " + v, detail: "", urls: [], sizeBytes: 1) }
        var u = ProjectUsage(); u.gradleVersions = ["8.14.3"]
        let rows = DiskReport.build(installed: [], avds: [], scan: ScanResult(date: Date(), root: "/p", usage: u), cleanup: [item("8.14.3"), item("7.6")])
        XCTAssertEqual(rows.first { $0.key == "8.14.3" }?.notFoundInProjects, false)
        XCTAssertEqual(rows.first { $0.key == "7.6" }?.notFoundInProjects, true)
        XCTAssertNil(DiskReport.build(installed: [], avds: [], scan: nil, cleanup: [item("7.6")]).first?.notFoundInProjects)
    }

    func testSystemImageIsMarkedWhenNoDeviceConfigNamesIt() throws {
        let env = try makeScratchEnv()
        let avd = try addAVD(env, name: "Pixel_10", files: [])
        let used = avd.imageSysdir.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        XCTAssertTrue(used.hasPrefix("system-images/"), used)
        func img(_ p: String) -> InstalledPackage { InstalledPackage(path: p, displayName: p, version: "1", obsolete: false, directory: "/x", sizeBytes: 5) }
        let rows = DiskReport.build(installed: [img(used), img("system-images/android-30/google_apis/x86_64"), img("emulator")], avds: [avd], scan: nil)
        XCTAssertEqual(rows.first { $0.key == used }?.unusedByDevices, false)
        XCTAssertEqual(rows.first { $0.key == "system-images/android-30/google_apis/x86_64" }?.unusedByDevices, true)
        XCTAssertNil(rows.first { $0.key == "emulator" }?.unusedByDevices)
    }

    func testMoveToTrashMovesFoldersIntoTheScratchTrashAndKeepsTheRest() throws {
        let env = try makeScratchEnv()
        try make(env, ".android/cache/a.xml")
        try make(env, ".gradle/caches/modules-2/keep.jar")
        let items = Cleanup.androidCaches(home: env.home)
        try Cleanup.moveToTrash(items, home: env.home, trash: Cleanup.trasher(home: env.home))
        let fm = FileManager.default
        XCTAssertFalse(fm.fileExists(atPath: items[0].urls[0].path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: env.home + "/.Trash").count, 1)
        XCTAssertTrue(fm.fileExists(atPath: env.home + "/.gradle/caches/modules-2/keep.jar"))
    }

    func testMoveToTrashRefusesAFolderOutsideTheHome() throws {
        let env = try makeScratchEnv()
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("am-outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let item = CleanupItem(kind: .androidCache, key: "cache", name: "x", detail: "", urls: [outside], sizeBytes: 0)
        XCTAssertThrowsError(try Cleanup.moveToTrash([item], home: env.home, trash: { _ in XCTFail("moved") }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    /// A home reached through a symlink (the README's neutral screenshot path) lists real paths; the guard must still accept them.
    func testMoveToTrashWorksWhenTheHomeIsReachedThroughASymlink() throws {
        let env = try makeScratchEnv()
        try make(env, ".gradle/wrapper/dists/gradle-7.6-all/h/g")
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("am-link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: env.home)
        let items = Cleanup.gradleVersions(home: link.path)
        XCTAssertEqual(items.map(\.detail), ["~/.gradle/wrapper/dists/gradle-7.6-all"])
        try Cleanup.moveToTrash(items, home: link.path, trash: Cleanup.trasher(home: link.path))
        XCTAssertTrue(Cleanup.gradleVersions(home: env.home).isEmpty)
    }
}
