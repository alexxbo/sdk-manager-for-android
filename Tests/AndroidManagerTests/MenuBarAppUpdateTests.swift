import AppKit
import XCTest
@testable import AndroidManager
@testable import AndroidManagerCore

/// Intent: someone who never opens the window sees a new app version in the menu bar menu and can start the update there.
/// How the item is worded belongs to MenuBarTests; here it is only looked up.
@MainActor
final class MenuBarAppUpdateTests: XCTestCase {
    private let release = Release(tag: "v1.2.0", prerelease: false, url: "https://github.com/alexxbo/sdk-manager-for-android/releases/tag/v1.2.0")
    private var root: URL!
    private var model: AppModel!
    private var bar: MenuBarController!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("am-menu-\(UUID().uuidString)")
        model = AppModel(env: AMEnvironment(home: root.path, sdk: root.appendingPathComponent("sdk"),
                                            androidBinary: root.appendingPathComponent("android").path, projectsRoot: nil,
                                            supportDir: root.appendingPathComponent("support")))
        bar = MenuBarController(model: model)
    }

    override func tearDown() async throws { NSStatusBar.system.removeStatusItem(bar.item) }

    /// The item as the menu shows it when it opens now.
    private func updateItem() throws -> NSMenuItem? {
        bar.menuNeedsUpdate(bar.menu)
        let title = try XCTUnwrap(MenuBarUpdates(sdk: 0, app: release).appTitle)
        return bar.menu.items.first { $0.title == title }
    }

    func testPickingTheNewVersionOpensTheUpdateDialogInTheWindow() throws {
        var windowShown = false
        model.showWindow = { windowShown = true }
        XCTAssertNil(try updateItem(), "nothing to offer before a check finds a release")

        model.availableUpdate = release
        let item = try XCTUnwrap(try updateItem())
        XCTAssertTrue(item.isEnabled)
        bar.menu.performActionForItem(at: bar.menu.index(of: item))
        XCTAssertTrue(model.updateDialog)
        XCTAssertTrue(windowShown)
    }

    /// Two dialogs at once would both answer Return and Escape.
    func testTheItemIsOffWhileAnotherDialogIsOpen() throws {
        model.availableUpdate = release
        model.begin(Operation(title: "Confirm SDK changes", verb: "Apply", items: [], note: nil, danger: false, option: nil) { _, _ in "" })
        XCTAssertFalse(try XCTUnwrap(try updateItem()).isEnabled)
        model.operation = nil
        XCTAssertTrue(try XCTUnwrap(try updateItem()).isEnabled)
    }
}
