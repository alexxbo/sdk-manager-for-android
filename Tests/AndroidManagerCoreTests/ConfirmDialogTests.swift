import SwiftUI
import XCTest
@testable import AndroidManager
@testable import AndroidManagerCore

/// Intent (two follow-ups on Return in the New device form): a Return held down since that form never accepts the
/// licenses in the dialog that opens after it, and one held down since the confirmation never closes the result of the
/// run; each takes a separate press.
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
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: OperationDialog(op: op).environmentObject(m))
        window.makeKeyAndOrderFront(nil)
        pump(0.3)
        return m
    }

    /// Goes through the event queue: only an event taken from it becomes NSApp.currentEvent, as a real key press does.
    private func pressReturn(repeated: Bool) {
        NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: repeated, keyCode: 36)!, atStart: false)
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
}
