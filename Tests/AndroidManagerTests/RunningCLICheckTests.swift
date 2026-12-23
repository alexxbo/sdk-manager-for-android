import XCTest
@testable import AndroidManager
@testable import AndroidManagerCore

/// Intent: the app stays in the menu bar for weeks, so it must notice a newer Android CLI without a restart.
/// The version numbers and texts are what `android info` and Google's METADATA file gave for CLI 1.0 and 1.1.
@MainActor
final class RunningCLICheckTests: XCTestCase {
    private let old = "1.0.15985488", new = "1.1.17205650"
    private let launch = Date(timeIntervalSince1970: 1_800_000_000)
    private var root: URL!
    private var model: AppModel!
    private var metadata: URL { root.appendingPathComponent("METADATA") }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("am-cli-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        setenv("AM_CLI_METADATA_URL", metadata.absoluteString, 1)
        model = AppModel(env: AMEnvironment(home: root.path, sdk: root.appendingPathComponent("sdk"),
                                            androidBinary: root.appendingPathComponent("android").path, projectsRoot: nil,
                                            supportDir: root.appendingPathComponent("support")))
    }

    override func tearDown() async throws {
        unsetenv("AM_CLI_METADATA_URL")
        try FileManager.default.removeItem(at: root)
    }

    /// The installed CLI: a script that answers `info` as that version does.
    private func install(_ version: String) throws {
        let file = root.appendingPathComponent("android")
        try "#!/bin/sh\necho 'sdk: /Users/me/Library/Android/sdk'\necho 'version: \(version)'\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func publish(_ version: String) throws {
        try "version=\(version)\ntimestamp=1797035890\n".write(to: metadata, atomically: true, encoding: .utf8)
    }

    /// The two checks the app makes at launch.
    private func launchApp() async {
        await model.version()
        await model.checkLatestCLI(now: launch)
    }

    func testAVersionPublishedAfterLaunchIsReportedAnHourLater() async throws {
        try install(old)
        try publish(old)
        await launchApp()
        XCTAssertNil(model.outdatedCLI)

        try publish(new)
        await model.recheckCLI(now: launch.addingTimeInterval(59 * 60))
        XCTAssertNil(model.outdatedCLI, "Google is asked once an hour, not at every look")
        await model.recheckCLI(now: launch.addingTimeInterval(60 * 60))
        XCTAssertEqual(model.outdatedCLI, OutdatedCLI(current: old, latest: new, shadowed: nil))
    }

    func testACheckThatFailedAtLaunchIsRepeatedAtTheNextLook() async throws {
        try install(old)
        await launchApp()
        try publish(new)
        await model.recheckCLI(now: launch.addingTimeInterval(5 * 60))
        XCTAssertEqual(model.outdatedCLI, OutdatedCLI(current: old, latest: new, shadowed: nil))
    }

    func testACLIUpdatedInATerminalIsNotReportedAsOld() async throws {
        try install(old)
        try publish(old)
        await launchApp()
        try publish(new)
        try install(new)
        await model.recheckCLI(now: launch.addingTimeInterval(60 * 60))
        XCTAssertNil(model.outdatedCLI)
        XCTAssertEqual(model.engineVersion, new)
    }

    /// The page is the start of what Google's download server sends with a 404.
    func testAnAnswerWithoutAVersionKeepsTheNotice() async throws {
        try install(old)
        try publish(new)
        await launchApp()
        try "<!DOCTYPE html>\n<html lang=en>\n  <meta charset=utf-8>\n  <title>Error 404 (Not Found)!!1</title>\n".write(to: metadata, atomically: true, encoding: .utf8)
        await model.recheckCLI(now: launch.addingTimeInterval(60 * 60))
        XCTAssertEqual(model.outdatedCLI, OutdatedCLI(current: old, latest: new, shadowed: nil))
    }
}
