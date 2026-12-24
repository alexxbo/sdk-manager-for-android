import AppKit
import AndroidManagerCore
import SwiftUI

/// Test hook: when AM_SNAPSHOT_DIR is set, the app writes a PNG of each tab (and of any sheet) from its own
/// window, so screenshots need no screen-recording permission. AM_SHOTS picks the steps.
@MainActor
enum SnapshotDriver {
    static func run(model m: AppModel, menuBar: MenuBarController, dir: String) async {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let steps = (ProcessInfo.processInfo.environment["AM_SHOTS"] ?? "platforms,tools,sites,devices,disk").split(separator: ",").map(String.init)
        while m.loadingSDK { try? await Task.sleep(nanoseconds: 300_000_000) }
        func avd(_ name: String?) -> AVD? { name.flatMap { n in m.avds.first { $0.name == n } } ?? m.avds.first }
        func waitOperation() async { for _ in 0..<240 where m.operation == nil { try? await Task.sleep(nanoseconds: 500_000_000) } }
        var counter = 0
        for s in steps {
            let parts = s.split(separator: ":", maxSplits: 1).map(String.init)
            let verb = parts[0], arg = parts.count > 1 ? parts[1] : nil
            switch verb {
            case "platforms": m.tab = .platforms
            case "tools": m.tab = .tools
            case "sites": m.tab = .sites
            case "devices": m.tab = .devices
            case "disk": m.tab = .disk
            case "details": m.filter.showDetails = true
            case "nodetails": m.filter.showDetails = false
            case "beta": m.filter.channel = .beta
            case "canary": m.filter.channel = .canary
            case "reload": await m.reload()
            case "scan": m.tab = .disk; m.checkProjects(); while m.scanning { try? await Task.sleep(nanoseconds: 300_000_000) }
            case "fetch": m.fetchAvailable(); try? await Task.sleep(nanoseconds: 500_000_000); while m.loadingList { try? await Task.sleep(nanoseconds: 300_000_000) }
            case "pick": if let e = m.catalog.first(where: { $0.path == arg && ($0.isInstalled || $0.channel == .stable) }) { m.toggle(e) }
            case "update": if let e = m.catalog.first(where: { $0.path == arg && $0.isInstalled }) { m.pendingUpdates.insert(e.id) }
            case "confirm-changes": m.reviewChanges()
            case "confirm-wipe": if let a = avd(arg) { m.wipe(a) }
            case "confirm-snapshot": if let a = avd(arg) { m.deleteSnapshot(a); await waitOperation() }
            case "confirm-delete": if let a = avd(arg) { m.delete(a) }
            case "start": if let a = avd(arg) { m.startDevice(a, cold: false) }
            case "coldboot": if let a = avd(arg) { m.startDevice(a, cold: true) }
            case "stop": if let a = avd(arg) { m.stopDevice(a) }
            case "confirm-trash":
                let rows = DiskReport.build(installed: m.installed, avds: m.avds, scan: m.scan, cleanup: m.cleanup)
                let ids = Set(rows.filter { $0.kind == .cache || ($0.kind == .gradle && $0.notFoundInProjects == true) }.map(\.id))
                m.trashCleanup(m.cleanup.filter { ids.contains(($0.kind == .gradle ? DiskRow.Kind.gradle : .cache).rawValue + ":" + $0.key) })
            case "confirm-cli-update": m.updateCLI()
            case "confirm-missing": m.installMissing(); await waitOperation()
            case "close": m.closeOperation()
            case "new-device":
                m.newDevice()
                while m.deviceForm.map({ $0.loadingDesktops || $0.loadingImages }) ?? false { try? await Task.sleep(nanoseconds: 300_000_000) }
            case "profile":
                if let d = (DeviceModel.table + (m.deviceForm?.desktops ?? [])).first(where: { $0.id == arg }) { m.chooseDevice(d) }
            case "family": if let arg, let f = DeviceModel.Family(rawValue: arg) { m.chooseFamily(f) }
            // "images" opens the System image list; "image:<package path>" picks from it.
            case "images": m.deviceForm?.pickingImage = true
            case "image": m.deviceForm?.imageChoice = arg; m.deviceForm?.pickingImage = false
            case "device-name": if let arg { m.deviceForm?.name.edit(arg) }
            case "copy-device": if let a = avd(arg) { m.copyDevice(a) }
            case "submit-device": m.submitDeviceForm()
            case "wait-device-check": while m.deviceForm?.checking ?? false { try? await Task.sleep(nanoseconds: 300_000_000) }
            case "cancel-device": m.cancelDeviceForm()
            case "mirror":
                if let a = avd(arg), let s = m.connected.emulatorSerials[a.name] { m.mirror(serial: s, name: a.displayName) }
            case "install":
                // "install:<device name>=<apk path>+<apk path>": what a drop on that running device's row does.
                if let p = arg?.split(separator: "=", maxSplits: 1).map(String.init), p.count == 2, let a = avd(p[0]), let s = m.connected.emulatorSerials[a.name] {
                    m.installAPKs(p[1].split(separator: "+").map { URL(fileURLWithPath: String($0)) }, serial: s, name: a.displayName)
                }
            // "menubar" draws the icon and the menu, "menubar:<device>" that device's submenu.
            case "menubar": captureMenu(menuBar, device: arg, name: "menubar-\(counter)" + (arg.map { "-" + $0 } ?? ""), dir: dir)
            case "menu-pick":
                // "menu-pick:<device>/<title>" or "menu-pick:<title>", performed through the menu item as a click would.
                menuBar.menuNeedsUpdate(menuBar.menu)
                let path = (arg ?? "").split(separator: "/", maxSplits: 1).map(String.init)
                let parent = path.count == 2 ? menuBar.menu.items.first { $0.title == path[0] }?.submenu : menuBar.menu
                if let parent, let i = parent.items.firstIndex(where: { $0.title == path.last }), parent.items[i].isEnabled { parent.performActionForItem(at: i) }
                else { print("menu-pick: \(arg ?? "") is not offered") }
            case "close-window": NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.performClose(nil)
            // Sends the app the reopen event a click on its Dock icon sends.
            case "reopen": _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
            case "windows": print("WINDOWS visible=\(NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }.count)")
            case "appearance": NSApp.appearance = NSAppearance(named: arg == "light" ? .aqua : .darkAqua)
            case "more": if let a = avd(arg) { m.menu.triggers["more:\(a.name)"]?() }
            case "closemenu": m.menu.close()
            case "updatedialog": m.updateDialog = true
            case "closeupdate": m.updateDialog = false
            case "updaterun": m.updateAndRestart()
            case "expand": m.tab = .tools
            case "run": m.run()
            case "slow":
                // An operation that keeps running, to see that Escape does not close a run in progress.
                m.begin(Operation(title: "Slow test", verb: "Go", items: [], note: nil, danger: false, option: nil) { _, _ in
                    try await Task.sleep(nanoseconds: 6_000_000_000); return "done"
                })
            case "key":
                if let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let k = Key(rawValue: arg ?? "") {
                    w.makeKeyAndOrderFront(nil)
                    press(k, in: w)
                    try? await Task.sleep(nanoseconds: 700_000_000)
                }
            case "star": m.starCardVisible = true
            case "star-no": m.answerStarRequest(openRepository: false)
            case "star-yes": m.answerStarRequest(openRepository: true)
            case "star-link": m.openStarPage()
            case "status": m.statusMessage = arg ?? "Status message"
            case "state": break
            case "wait-done":
                // A run started from the menu bar leaves no dialog when it succeeds.
                while m.operation != nil { if case .finished = m.phase { break }; try? await Task.sleep(nanoseconds: 500_000_000) }
            default: break
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if ["key", "state", "slow", "run", "close", "menu-pick", "close-window"].contains(verb) || verb.hasPrefix("confirm") {
                print("STATE after \(s): operation=\(m.operation?.title ?? "none") phase=\(m.phase) menuOpen=\(m.menu.presented != nil) updateDialog=\(m.updateDialog)")
            }
            if !["nodetails", "beta", "close", "run", "reload", "appearance", "closemenu", "closeupdate", "key", "state", "menubar", "menu-pick", "close-window", "windows", "reopen"].contains(verb) { counter += 1; capture(name: String(format: "%02d-", counter) + s.replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "/", with: "_"), dir: dir) }
        }
        if ProcessInfo.processInfo.environment["AM_SNAPSHOT_QUIT"] != nil { NSApp.terminate(nil) }
    }

    enum Key: String {
        case `return`, escape, tab
        var characters: String { switch self { case .return: "\r"; case .escape: "\u{1b}"; case .tab: "\t" } }
        var code: UInt16 { switch self { case .return: 36; case .escape: 53; case .tab: 48 } }
    }

    /// Goes through the event queue, as a real key press does. After a direct NSApp.sendEvent, NSApp.currentEvent is not
    /// this event, and Return in a text field selects the text and does not press the default button.
    static func press(_ k: Key, repeated: Bool = false, in w: NSWindow) {
        NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: w.windowNumber, context: nil, characters: k.characters, charactersIgnoringModifiers: k.characters, isARepeat: repeated, keyCode: k.code)!, atStart: false)
    }

    /// Prints the menu as built, then opens it just long enough to draw its own window into a PNG.
    static func captureMenu(_ bar: MenuBarController, device: String?, name: String, dir: String) {
        bar.menuNeedsUpdate(bar.menu)
        func dump(_ menu: NSMenu, _ indent: String) {
            for i in menu.items {
                print(indent + (i.isSeparatorItem ? "---" : i.title + (i.badge.map { " [\($0.stringValue ?? "")]" } ?? "") + (i.isEnabled ? "" : " (off)")))
                if let sub = i.submenu { dump(sub, indent + "    ") }
            }
        }
        print("MENU icon=\(bar.item.button?.toolTip ?? "")")
        dump(bar.menu, "  ")
        if let icon = bar.item.button?.image { writeSwatch(icon, "\(dir)/\(name)-icon.png") }
        var menu = bar.menu
        // A submenu only opens on its own once it is detached; the next rebuild puts it back.
        if let device, let row = bar.menu.items.first(where: { $0.title == device }), let sub = row.submenu {
            row.submenu = nil
            menu = sub
        }
        let before = Set(NSApp.windows.map(\.windowNumber))
        nonisolated(unsafe) let shown = menu
        let timer = Timer(timeInterval: 0.8, repeats: false) { _ in
            MainActor.assumeIsolated {
                for w in NSApp.windows where w.isVisible && !before.contains(w.windowNumber) {
                    captureOnScreen(w, "\(dir)/\(name).png")
                }
                shown.cancelTracking()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        menu.popUp(positioning: nil, at: NSPoint(x: screen.midX, y: screen.midY), in: nil)
    }

    /// A menu draws its rows outside its view, so it takes a picture of the window on screen. macOS asks for the
    /// Screen Recording permission for this; only this app's own window is read.
    static func captureOnScreen(_ w: NSWindow, _ path: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(w.windowNumber)", path]
        try? p.run()
        p.waitUntilExit()
    }

    /// The system hosts the status item's window, so the icon is drawn from its image: black on white, 8 times its size.
    static func writeSwatch(_ icon: NSImage, _ path: String) {
        let size = NSSize(width: 192, height: 192)
        let out = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            icon.draw(in: rect.insetBy(dx: 24, dy: 24))
            return true
        }
        guard let tiff = out.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return }
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    static func capture(name: String, dir: String) {
        // The status item has a visible window of its own, which cannot become main.
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && $0.sheetParent == nil }), let v = w.contentView else { return }
        write(v, "\(dir)/\(name).png")
        if let sheet = w.sheets.first, let sv = sheet.contentView { write(sv, "\(dir)/\(name)-sheet.png") }
        // A popover is a window of its own.
        if let popover = NSApp.windows.first(where: { $0.isVisible && $0.parent == w }), let pv = popover.contentView { write(pv, "\(dir)/\(name)-popover.png") }
    }

    static func write(_ v: NSView, _ path: String) {
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        v.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            v.bounds.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
