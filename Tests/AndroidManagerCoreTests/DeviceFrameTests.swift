import XCTest
@testable import AndroidManagerCore

/// Intent (approved plan, frames=download): a new Pixel gets its frame when <sdk>/skins has none, from Google's
/// repository, each file checked against the table; frames already in the SDK are not written over.
/// The fixtures are the archives that repository served for the table's commit.
final class DeviceFrameTests: XCTestCase {
    private func model(_ id: String) throws -> DeviceModel { try XCTUnwrap(DeviceModel.table.first { $0.id == id }) }

    private func archives() -> URL { Bundle.module.resourceURL!.appendingPathComponent("Fixtures/device-art") }

    /// Every entry under <sdk>/skins, hidden ones included.
    private func skins(_ env: AMEnvironment) -> [String] {
        (FileManager.default.subpaths(atPath: env.sdk.appendingPathComponent("skins").path) ?? []).sorted()
    }

    func testAMissingFrameIsInstalled() async throws {
        let env = try makeScratchEnv()
        let act = DeviceActions(env: env)
        try await act.downloadFrame(model("pixel_9"), from: archives())
        XCTAssertEqual(skins(env), ["pixel_9", "pixel_9/back.webp", "pixel_9/layout", "pixel_9/mask.webp"])
        XCTAssertEqual(act.frame(for: try model("pixel_9")), env.sdk.appendingPathComponent("skins/pixel_9"))
    }

    func testAFoldablesFrameKeepsItsTwoPostures() async throws {
        let env = try makeScratchEnv()
        let act = DeviceActions(env: env)
        try await act.downloadFrame(model("pixel_9_pro_fold"), from: archives())
        XCTAssertEqual(skins(env), ["pixel_9_pro_fold",
                                    "pixel_9_pro_fold/closed", "pixel_9_pro_fold/closed/back.webp", "pixel_9_pro_fold/closed/layout", "pixel_9_pro_fold/closed/mask.webp",
                                    "pixel_9_pro_fold/default", "pixel_9_pro_fold/default/back.webp", "pixel_9_pro_fold/default/layout", "pixel_9_pro_fold/default/mask.webp"])
        XCTAssertNotNil(act.frame(for: try model("pixel_9_pro_fold")))
    }

    /// Another Pixel's archive under this name: the same file names with other contents.
    func testFilesThatDoNotMatchTheTableAreNotInstalled() async throws {
        let env = try makeScratchEnv()
        let served = env.supportDir.appendingPathComponent("served")
        try FileManager.default.createDirectory(at: served, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: archives().appendingPathComponent("pixel_9.tar.gz"), to: served.appendingPathComponent("pixel_9_pro.tar.gz"))
        do {
            try await DeviceActions(env: env).downloadFrame(model("pixel_9_pro"), from: served)
            XCTFail("files with other checksums were accepted")
        } catch {}
        XCTAssertEqual(skins(env), [])
    }

    func testAFailedDownloadLeavesNothing() async throws {
        let env = try makeScratchEnv()
        do {
            try await DeviceActions(env: env).downloadFrame(model("pixel_10"), from: archives())
            XCTFail("there is no pixel_10 archive to download")
        } catch {}
        XCTAssertEqual(skins(env), [])
    }

    func testAFrameAlreadyInTheSDKIsKeptWithoutADownload() async throws {
        let env = try makeScratchEnv()
        let layout = env.sdk.appendingPathComponent("skins/pixel_9/layout")
        try FileManager.default.createDirectory(at: layout.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("parts {}".utf8).write(to: layout)
        // A source with nothing in it: a request would fail.
        try await DeviceActions(env: env).downloadFrame(model("pixel_9"), from: env.supportDir)
        XCTAssertEqual(try String(contentsOf: layout, encoding: .utf8), "parts {}")
        XCTAssertEqual(skins(env), ["pixel_9", "pixel_9/layout"])
    }

    /// A folder the emulator cannot read as a frame is still the person's.
    func testAFolderWithoutAFrameIsLeftAsItIs() async throws {
        let env = try makeScratchEnv()
        let mine = env.sdk.appendingPathComponent("skins/pixel_9/back.webp")
        try FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: mine)
        do {
            try await DeviceActions(env: env).downloadFrame(model("pixel_9"), from: archives())
            XCTFail("the folder was written over")
        } catch {}
        XCTAssertEqual(try String(contentsOf: mine, encoding: .utf8), "mine")
        XCTAssertEqual(skins(env), ["pixel_9", "pixel_9/back.webp"])
    }

    /// A cancelled creation must not leave a frame behind half done.
    func testACancelledDownloadLeavesNothing() async throws {
        let env = try makeScratchEnv()
        let pixel = try model("pixel_9"), source = archives()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await DeviceActions(env: env).downloadFrame(pixel, from: source)
        }
        do {
            try await task.value
            XCTFail("a cancelled download installed a frame")
        } catch {}
        XCTAssertEqual(skins(env), [])
    }
}
