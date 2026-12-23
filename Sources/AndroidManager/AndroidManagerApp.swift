import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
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
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
}

@main
struct AndroidManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("SDK Manager for Android") {
            ContentView(menu: model.menu)
                .environmentObject(model)
                .frame(minWidth: 960, minHeight: 640)
                .task {
                    model.showStarCardIfDue()
                    await model.version()
                    await model.reload()
                    // After reload: the check waits on the network (up to 15 s), the package and device lists must not.
                    await model.checkLatestCLI()
                    await model.checkForUpdate()
                    if let dir = ProcessInfo.processInfo.environment["AM_SNAPSHOT_DIR"] { await SnapshotDriver.run(model: model, dir: dir) }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100, height: 760)
    }
}
