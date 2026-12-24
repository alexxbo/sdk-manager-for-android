import SwiftUI
import XCTest
@testable import AndroidManager
@testable import AndroidManagerCore

/// Intent (two follow-ups on Return in the New device form): a Return held down since that form never accepts the
/// licenses in the dialog that opens after it, and one held down since the confirmation never closes the result of the
/// run; each takes a separate press. The keys come from the key step of AM_SHOTS, whose own intent is that Return in a
/// text field presses the default button, as a person's press does.
@MainActor
final class ConfirmDialogTests: XCTestCase {
    private var window: NSWindow!

    override func tearDown() async throws {
        window.close()
        window = nil
    }

    private func openLicenseDialog() throws -> AppModel {
        let env = try makeScratchEnv()
        let m = AppModel(env: env)
        let index = try XCTUnwrap(LicenseIndex.parse(try fixtureData("license-index/repository.bin")))
        let image = CatalogEntry(path: "system-images/android-36/google_apis_playstore/arm64-v8a", version: "7.0.0", title: "", channel: .stable, installed: nil)
        let licenses = index.unaccepted(for: [PlannedChange(kind: .install, entry: image)], sdk: env.sdk)
        // Fails, because a success counts toward the star request in the defaults.
        let op = Operation(title: "Create Pixel 9", verb: "Accept and create", items: [], note: nil, danger: false, licenses: licenses, option: nil) { _, _ in
            throw OperationFailure("stopped by the test")
        }
        m.begin(op)
        openWindow(OperationDialog(op: op).environmentObject(m))
        return m
    }

    private func openWindow(_ dialog: some View) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: dialog)
        window.makeKeyAndOrderFront(nil)
        pump(0.3)
    }

    private func pressReturn(repeated: Bool) {
        SnapshotDriver.press(.return, repeated: repeated, in: window)
        pump(0.05)
    }

    private func pump(_ seconds: TimeInterval) {
        let end = Date(timeIntervalSinceNow: seconds)
        while let e = NSApplication.shared.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
    }

    private func isConfirming(_ m: AppModel) -> Bool { if case .confirm = m.phase { return true }; return false }
    private func hasFailed(_ m: AppModel) -> Bool { if case .finished(_, false) = m.phase { return true }; return false }

    func testAHeldReturnDoesNotAcceptTheLicensesAndTheNextPressDoes() throws {
        let m = try openLicenseDialog()
        for _ in 0..<10 { pressReturn(repeated: true) }
        XCTAssertTrue(isConfirming(m), "key repeats accepted the licenses")
        pressReturn(repeated: false)
        XCTAssertFalse(isConfirming(m), "a separate press has to accept")
    }

    func testAHeldReturnLeavesTheResultOfAFailedRunAndTheNextPressCloses() throws {
        let m = try openLicenseDialog()
        pressReturn(repeated: false)
        for _ in 0..<100 where !hasFailed(m) { pump(0.05) }
        XCTAssertTrue(hasFailed(m), "the run has to end before the key repeats")
        pump(0.3)
        for _ in 0..<10 { pressReturn(repeated: true) }
        XCTAssertNotNil(m.operation, "key repeats closed the message")
        pressReturn(repeated: false)
        XCTAssertNil(m.operation, "a separate press has to close")
    }

    func testReturnInTheNameFieldOfTheCopyFormPressesCopy() throws {
        var env = try makeScratchEnv()
        // The form does nothing while the CLI is missing, and CI installs none. The copy does not run it.
        env.androidBinary = "/usr/bin/true"
        let device = try addAVD(env, name: "Pixel_10", files: [])
        // Makes the copy fail, because a success counts toward the star request in the defaults.
        try FileManager.default.removeItem(at: env.avdHome.appendingPathComponent("Pixel_10.avd"))
        let m = AppModel(env: env)
        m.copyDevice(device)
        openWindow(DeviceFormDialog().environmentObject(m))
        XCTAssertTrue(window.firstResponder is NSTextView, "the Name field has to have the focus")
        pressReturn(repeated: false)
        XCTAssertEqual(m.operation?.title, "Copy Pixel 10")
        for _ in 0..<100 where !hasFailed(m) { pump(0.05) }
        XCTAssertTrue(hasFailed(m), "the copy has to end inside the test")
    }
}
