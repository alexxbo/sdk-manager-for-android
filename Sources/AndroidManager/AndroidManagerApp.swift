import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private(set) var menuBar: MenuBarController?

    func applicationWillFinishLaunching(_ n: Notification) { M3Fonts.register() }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular)
        // The window follows the macOS appearance. AM_APPEARANCE is a test hook for screenshots of the other theme.
        switch ProcessInfo.processInfo.environment["AM_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        NSApp.activate(ignoringOtherApps: true)
        let menuBar = MenuBarController(model: model)
        self.menuBar = menuBar
        // Here and not on the window: the window can be closed and reopened while the app stays in the menu bar.
        Task {
            model.showStarCardIfDue()
            await model.version()
            await model.reload()
            // After reload: the check waits on the network (up to 15 s), the package and device lists must not.
            await model.checkLatestCLI()
            await model.checkForUpdate()
            Task { await model.keepCheckingForUpdate() }
            if let dir = ProcessInfo.processInfo.environment["AM_SNAPSHOT_DIR"] { await SnapshotDriver.run(model: model, menuBar: menuBar, dir: dir) }
        }
    }
    /// A click on the Dock icon after the window was closed: without this no window comes back. The flag is not used,
    /// because the status item's own window can count as visible.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if app.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { return true }
        model.showWindow()
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
}

@main
struct AndroidManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        // One window: the menu bar reopens it, and two would share one model and one dialog.
        Window("SDK Manager for Android", id: "main") {
            MainWindow(model: delegate.model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100, height: 760)
    }
}

private struct MainWindow: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ContentView(menu: model.menu)
            .environmentObject(model)
            .frame(minWidth: 960, minHeight: 640)
            .onAppear {
                model.showWindow = {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
            // The app lives on in the menu bar, and an open update dialog holds back its hourly check for a newer version.
            // Not onDisappear: SwiftUI keeps the view of a closed Window scene and does not call it.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { n in
                if (n.object as? NSWindow)?.canBecomeMain == true { model.updateDialog = false }
            }
    }
}
