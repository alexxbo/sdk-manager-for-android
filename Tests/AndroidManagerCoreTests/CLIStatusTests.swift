import XCTest
@testable import AndroidManagerCore

/// Intent (user's ask): show an outdated Android CLI, including a ~/.android/bin copy that shadows Homebrew's.
/// The inputs are what `android info` and Google's METADATA file printed, with the SDK path shortened.
final class CLIStatusTests: XCTestCase {
    private let shadowedInfo = """
    sdk: /Users/me/Library/Android/sdk
    version: 1.0.15985488
    launcher_version: 1.1.17205650

    A new version of Android CLI is available (1.1.17205650).
    Please run 'android update' to install it.
    """
    private let currentInfo = """
    sdk: /Users/me/Library/Android/sdk
    version: 1.1.17205650
    launcher_version: 1.1.17205650
    """
    private let metadata = "version=1.1.17205650\ntimestamp=1797035890\n"

    func testAnOlderCopyBehindTheLauncherIsReportedEvenOffline() throws {
        let info = try XCTUnwrap(CLIInfo.parse(shadowedInfo))
        XCTAssertEqual(CLIStatus.outdated(info, published: nil),
                       OutdatedCLI(current: "1.0.15985488", latest: "1.1.17205650", shadowed: "1.1.17205650"))
    }

    func testACurrentCLIIsNotReported() throws {
        let info = try XCTUnwrap(CLIInfo.parse(currentInfo))
        XCTAssertNil(CLIStatus.outdated(info, published: CLIStatus.publishedVersion(metadata: metadata)))
    }

    /// Launcher and copy agree, and Google has published a later one.
    func testAPublishedVersionAboveBothIsOutdatedButNotShadowed() throws {
        let info = try XCTUnwrap(CLIInfo.parse("version: 1.0.15985488\nlauncher_version: 1.0.15985488"))
        XCTAssertEqual(CLIStatus.outdated(info, published: CLIStatus.publishedVersion(metadata: metadata)),
                       OutdatedCLI(current: "1.0.15985488", latest: "1.1.17205650", shadowed: nil))
    }
}
