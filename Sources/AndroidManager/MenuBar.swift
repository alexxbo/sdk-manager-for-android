import AndroidManagerCore
import AppKit
import Combine

/// The menu bar icon. It is AppKit rather than MenuBarExtra so the menu can be rebuilt from the disk and the process
/// table at the moment it opens: devices are also started, stopped and created outside this app.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let model: AppModel
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    private var watch: AnyCancellable?

    init(model: AppModel) {
        self.model = model
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        watch = model.$installed.combineLatest(model.$available, model.$availableUpdate)
            .sink { [weak self] installed, available, app in
                self?.mark(MenuBarUpdates(sdk: Catalog.updates(available: available, installed: installed).count, app: app))
            }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let env = model.env
        let avds = AVDScanner.list(env: env, running: RunningDetector.currentNow(), withSizes: false)
        let updates = Catalog.updates(available: model.available, installed: SDKScanner.installed(sdk: env.sdk, withSizes: false))
        let news = MenuBarUpdates(sdk: updates.count, app: model.availableUpdate)
        mark(news)
        menu.removeAllItems()

        if let op = model.operation {
            let text: String
            switch model.phase {
            case .confirm, .finished: text = "A dialog is open in the window"
            case .running: text = "\(op.title)…"
            }
            menu.addItem(disabled(text))
            menu.addItem(.separator())
        }
        if model.cliMissing { menu.addItem(disabled("The Android CLI is not installed")) }
        else if !model.emulatorInstalled { menu.addItem(disabled("The Android Emulator is not installed")) }

        if avds.isEmpty { menu.addItem(disabled("No devices")) }
        // A dialog waiting in the window holds the one operation slot too.
        let busy = model.busy
        for avd in avds {
            let row = NSMenuItem(title: avd.displayName, action: nil, keyEquivalent: "")
            if avd.running { row.badge = NSMenuItemBadge(string: "Running") }
            let actions = NSMenu()
            actions.autoenablesItems = false
            for action in DeviceMenuAction.allCases {
                if action == .stop { actions.addItem(.separator()) }
                let entry = ClosureItem(action.title) { [weak self] in self?.perform(action, avd) }
                entry.isEnabled = action.enabled(running: avd.running, emulatorInstalled: model.emulatorInstalled, cliMissing: model.cliMissing, cliVersion: model.engineVersion, busy: busy)
                if action.needsNewerCLI(than: model.engineVersion) { entry.title += " (needs Android CLI 1.1)" }
                actions.addItem(entry)
            }
            row.submenu = actions
            menu.addItem(row)
        }

        menu.addItem(.separator())
        if let title = news.sdkTitle {
            let row = ClosureItem(title) { [weak self] in
                self?.model.tab = updates.contains { Catalog.tab(of: $0.path) == .tools } ? .tools : .platforms
                self?.model.showWindow()
            }
            if let date = model.availableDate { row.toolTip = "From the package list loaded \(AMFormat.date(date))" }
            menu.addItem(row)
        }
        if let title = news.appTitle {
            let row = ClosureItem(title) { [weak self] in self?.model.showUpdateDialog() }
            // The window holds one dialog at a time: over an open one, Return and Escape would answer both.
            row.isEnabled = model.operation == nil && model.deviceForm == nil
            menu.addItem(row)
        }
        menu.addItem(ClosureItem("Open SDK Manager") { [weak self] in self?.model.showWindow() })
        let quit = ClosureItem("Quit SDK Manager") { NSApp.terminate(nil) }
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func perform(_ action: DeviceMenuAction, _ avd: AVD) {
        switch action {
        case .start: model.startDevice(avd, cold: false, fromMenuBar: true)
        case .coldBoot: model.startDevice(avd, cold: true, fromMenuBar: true)
        case .headless: model.startDevice(avd, cold: false, headless: true, fromMenuBar: true)
        case .stop: model.stopDevice(avd, fromMenuBar: true)
        }
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func mark(_ updates: MenuBarUpdates) {
        item.button?.image = Self.icon(marked: updates.marked)
        item.button?.toolTip = updates.iconLabel
        item.button?.setAccessibilityLabel(updates.iconLabel)
    }

    /// The Android robot's head, as a template image so the menu bar tints it; a dot in the corner means updates.
    static func icon(marked: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let head = NSBezierPath()
            head.appendArc(withCenter: NSPoint(x: 9, y: 4), radius: 8, startAngle: 0, endAngle: 180)
            head.close()
            head.fill()
            for (from, to) in [(NSPoint(x: 5.5, y: 10), NSPoint(x: 3.5, y: 14)), (NSPoint(x: 12.5, y: 10), NSPoint(x: 14.5, y: 14))] {
                let antenna = NSBezierPath()
                antenna.move(to: from)
                antenna.line(to: to)
                antenna.lineWidth = 1.3
                antenna.lineCapStyle = .round
                antenna.stroke()
            }
            NSGraphicsContext.current?.compositingOperation = .clear
            for x in [5.5, 12.5] { NSBezierPath(ovalIn: NSRect(x: x - 1.2, y: 6.3, width: 2.4, height: 2.4)).fill() }
            if marked {
                NSBezierPath(ovalIn: NSRect(x: 10, y: 9.5, width: 9, height: 9)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: NSRect(x: 11.5, y: 11, width: 6, height: 6)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

private final class ClosureItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}
