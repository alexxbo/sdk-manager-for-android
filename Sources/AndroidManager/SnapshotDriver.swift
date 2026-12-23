import AppKit
import AndroidManagerCore
import SwiftUI

/// Test hook: when AM_SNAPSHOT_DIR is set, the app writes a PNG of each tab (and of any sheet) from its own
/// window, so screenshots need no screen-recording permission. AM_SHOTS picks the steps.
@MainActor
enum SnapshotDriver {
    static func run(model m: AppModel, dir: String) async {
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
            case "new-device": m.newDevice(); while m.deviceForm?.loadingProfiles ?? false { try? await Task.sleep(nanoseconds: 300_000_000) }
            case "profile": if let arg { m.chooseProfile(arg) }
            case "device-name": if let arg { m.deviceForm?.name = arg; m.deviceForm?.nameEdited = true }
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
                // Posts the key through the real window's event path, so key equivalents and focus behave as for a person.
                if let w = NSApp.windows.first(where: { $0.isVisible }), let k = Key(rawValue: arg ?? "") {
                    w.makeKeyAndOrderFront(nil)
                    NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: w.windowNumber, context: nil, characters: k.characters, charactersIgnoringModifiers: k.characters, isARepeat: false, keyCode: k.code)!)
                    try? await Task.sleep(nanoseconds: 700_000_000)
                }
            case "star": m.starCardVisible = true
            case "star-no": m.answerStarRequest(openRepository: false)
            case "star-yes": m.answerStarRequest(openRepository: true)
            case "star-link": m.openStarPage()
            case "status": m.statusMessage = arg ?? "Status message"
            case "state": break
            case "wait-done":
                while true { if case .finished = m.phase { break }; try? await Task.sleep(nanoseconds: 500_000_000) }
            default: break
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if ["key", "state", "slow", "run", "close"].contains(verb) || verb.hasPrefix("confirm") {
                print("STATE after \(s): operation=\(m.operation?.title ?? "none") phase=\(m.phase) menuOpen=\(m.menu.presented != nil)")
            }
            if !["nodetails", "beta", "close", "run", "reload", "appearance", "closemenu", "closeupdate", "key", "state"].contains(verb) { counter += 1; capture(name: String(format: "%02d-", counter) + s.replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "/", with: "_"), dir: dir) }
        }
        if ProcessInfo.processInfo.environment["AM_SNAPSHOT_QUIT"] != nil { NSApp.terminate(nil) }
    }

    private enum Key: String {
        case `return`, escape, tab
        var characters: String { switch self { case .return: "\r"; case .escape: "\u{1b}"; case .tab: "\t" } }
        var code: UInt16 { switch self { case .return: 36; case .escape: 53; case .tab: 48 } }
    }

    static func capture(name: String, dir: String) {
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil }), let v = w.contentView else { return }
        write(v, "\(dir)/\(name).png")
        if let sheet = w.sheets.first, let sv = sheet.contentView { write(sv, "\(dir)/\(name)-sheet.png") }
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
