import AppKit
import AndroidManagerCore
import SwiftUI

struct OperationItem: Identifiable {
    let id = UUID()
    let name: String
    let detail: String
    let size: Int64?
}

/// One confirmed unit of work: what the confirm sheet lists, and what runs afterwards, streamed.
struct Operation: Identifiable {
    let id = UUID()
    let title: String
    let verb: String
    let items: [OperationItem]
    let note: String?
    let danger: Bool
    /// Licenses the run will accept, shown in full above the confirm button.
    var licenses: [SDKLicense] = []
    /// Offered next to the confirm button, such as "Always cold boot" after a snapshot delete.
    let option: OperationOption?
    /// False for a run that must not be cut halfway, such as Homebrew replacing the app's own bundle.
    var cancellable = true
    /// For a run started from the menu bar: a success leaves no dialog behind, a failure brings the window up to show it.
    var fromMenuBar = false
    /// Runs on the main actor once the work has finished without an error.
    var afterSuccess: (@MainActor () -> Void)?
    let work: @Sendable (_ log: @escaping @Sendable (String) -> Void, _ optionOn: Bool) async throws -> String
}

struct OperationOption {
    let label: String
    let initial: Bool
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase { case confirm, running, finished(String, Bool) }

    @Published var env: AMEnvironment
    @Published var sdkPathText: String
    @Published var editingSDK = false
    @Published var installed: [InstalledPackage] = []
    @Published var available: [ListedPackage] = []
    @Published var availableDate: Date?
    @Published var avds: [AVD] = []
    @Published var connected = ConnectedDevices()
    /// Nil while adb answers; otherwise why the Phones list may be missing devices.
    @Published var phonesError: String?
    @Published var scan: ScanResult?
    @Published var cleanup: [CleanupItem] = []
    @Published var loadingSDK = false
    @Published var loadingList = false
    @Published var scanning = false
    @Published var measuring = false
    @Published var statusMessage: String?
    @Published var filter = Catalog.Filter()
    @Published var pending: [String: Bool] = [:]
    @Published var pendingUpdates: Set<String> = []
    @Published var operation: Operation?
    @Published var phase: Phase = .confirm
    @Published var log: [String] = []
    @Published var optionOn = false
    @Published var engineVersion = ""
    @Published var outdatedCLI: OutdatedCLI?
    private var cliInfo: CLIInfo?
    private var publishedCLI: String?
    private var cliCheckedAt: Date?
    @Published var tab: MainTab = .platforms
    @Published var starCardVisible = false
    /// Read once: Homebrew moves its receipt while it upgrades the running app, and a read at that moment would say DMG.
    let installKind = InstallDetector.detect(bundlePath: Bundle.main.bundleURL.path, cask: .current())
    @Published var availableUpdate: Release?
    @Published var updateDialog = false
    @Published var deviceForm: DeviceForm?
    var deviceCheck: Task<Void, Never>?
    let menu = M3MenuState()
    /// Set by the main window; it keeps working after that window is closed.
    var showWindow: () -> Void = {}
    /// AM_DEFAULTS_SUITE points a screenshot run at a scratch defaults domain: a scratch HOME does not redirect UserDefaults.
    private let defaults = ProcessInfo.processInfo.environment["AM_DEFAULTS_SUITE"].flatMap { UserDefaults(suiteName: $0) } ?? .standard
    private static let successesKey = "starRequest.successes", answeredKey = "starRequest.answered"
    private var task: Task<Void, Never>?

    var catalog: [CatalogEntry] { Catalog.build(available: available, installed: installed) }
    /// The CLI is the only engine; without it SDK changes, the package list and device start/stop/delete cannot run.
    var cliMissing: Bool { !FileManager.default.isExecutableFile(atPath: env.androidBinary) }
    static let cliInstallCommand = "brew install --cask android-cli"
    var busy: Bool { operation != nil || loadingList || scanning || measuring || deviceForm?.checking == true }
    var emulatorInstalled: Bool { DeviceActions(env: env).emulatorInstalled }

    init(env: AMEnvironment = .current()) {
        self.env = env
        sdkPathText = env.sdk.path
        scan = ScanStore(supportDir: env.supportDir).load()
        loadCachedList()
    }

    private var listCache: URL { env.supportDir.appendingPathComponent("available-packages.txt") }

    private func loadCachedList() {
        guard let text = try? String(contentsOf: listCache, encoding: .utf8) else { return }
        available = SDKListParser.parse(text).available
        availableDate = (try? FileManager.default.attributesOfItem(atPath: listCache.path)[.modificationDate]) as? Date
    }

    /// Reads only the disk: package.xml files, AVD folders and the process table. It never runs the CLI,
    /// because even `android sdk list` writes into the SDK folder. (Only `info`, which leaves that folder alone, runs unasked.)
    func reload() async {
        loadingSDK = true
        let env = self.env
        let (pk, running) = await (Task.detached { SDKScanner.installed(sdk: env.sdk) }.value, RunningDetector.current())
        installed = pk
        avds = await Task.detached { AVDScanner.list(env: env, running: running) }.value
        cleanup = await Task.detached { Cleanup.scan(home: env.home) }.value
        loadingSDK = false
        // Only for the tab that shows them: listing starts the adb server when none runs.
        if tab == .devices { await refreshPhones() }
        let act = DeviceActions(env: env)
        for i in avds.indices where !avds[i].running {
            let has = await act.hasQuickBootSnapshot(avds[i])
            if i < avds.count { avds[i].hasQuickBootSnapshot = has }
        }
    }

    func version() async {
        guard !cliMissing else { return }
        let r = await Runner.run(env.androidBinary, env.androidArgs(["info"]), environment: env.childEnvironment)
        cliInfo = CLIInfo.parse(r.output)
        engineVersion = cliInfo?.version ?? "unknown"
        outdatedCLI = cliInfo.flatMap { CLIStatus.outdated($0, published: publishedCLI) }
    }

    /// Any failure is silent: offline, the launcher's version is still compared. An answer without a version (the sign-in
    /// page of a public Wi-Fi) is a failure too: it must not hide a notice the last check gave.
    func checkLatestCLI(now: Date = Date()) async {
        guard cliInfo != nil else { return }
        // AM_CLI_METADATA_URL is a test hook; a file URL works.
        let url = ProcessInfo.processInfo.environment["AM_CLI_METADATA_URL"] ?? CLIStatus.metadataURL
        guard let u = URL(string: url), let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 15)),
              let published = CLIStatus.publishedVersion(metadata: String(decoding: data, as: UTF8.self)) else { return }
        publishedCLI = published
        cliCheckedAt = now
        // Read after the wait: the CLI can have been updated from the notice meanwhile.
        outdatedCLI = cliInfo.flatMap { CLIStatus.outdated($0, published: published) }
    }

    /// For the running app. It reads the installed CLI again as well: a terminal can have updated it since the last check,
    /// and a notice made from the old number would call a current CLI out of date.
    func recheckCLI(now: Date = Date()) async {
        guard UpdateCheck.isDue(lastCheck: cliCheckedAt, now: now) else { return }
        // The run may be `android update`, which is replacing the file that would be started here.
        if case .running = phase { return }
        await version()
        await checkLatestCLI(now: now)
    }

    func updateCLI() {
        guard let old = outdatedCLI, !busy else { return }
        let env = self.env
        begin(Operation(
            title: "Update the Android CLI", verb: "Update", items: [],
            note: "Runs android update, which downloads version \(old.latest) from Google and replaces the copy of \(old.current) in ~/.android/bin. Android Studio's own tools and your SDK are not changed.",
            danger: false, option: nil,
            afterSuccess: { [weak self] in Task { await self?.version() } }
        ) { log, _ in
            let r = await Runner.run(env.androidBinary, env.androidArgs(["update"]), environment: env.childEnvironment, onLine: log)
            if r.cancelled { throw OperationFailure("Cancelled.") }
            let now = CLIInfo.parse(await Runner.run(env.androidBinary, env.androidArgs(["info"]), environment: env.childEnvironment).output)
            guard r.exitCode == 0, let now, VersionOrder.compare(now.version, old.current) == .orderedDescending else {
                throw OperationFailure("The Android CLI is still at \(now?.version ?? old.current). See the output below.")
            }
            return "The Android CLI is now \(now.version)."
        })
    }

    func fetchAvailable() {
        guard !busy, !cliMissing else { return }
        // Set before the task starts, so a second press finds the app busy.
        loadingList = true
        Task { await loadList() }
    }

    func loadList() async {
        loadingList = true
        statusMessage = nil
        let env = self.env
        let r = await Runner.run(env.androidBinary, env.androidArgs(["sdk", "list", "--all", "--all-versions"]), environment: env.childEnvironment)
        let parsed = SDKListParser.parse(r.output)
        if r.exitCode == 0, !parsed.available.isEmpty {
            try? FileManager.default.createDirectory(at: env.supportDir, withIntermediateDirectories: true)
            try? r.output.write(to: listCache, atomically: true, encoding: .utf8)
            available = parsed.available
            availableDate = Date()
        } else {
            statusMessage = "Could not load the package list: " + (r.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? "no output")
        }
        loadingList = false
    }

    func applySDKPath() {
        var saved = SavedSettings.load(supportDir: env.supportDir)
        saved.sdkPath = sdkPathText
        try? saved.save(supportDir: env.supportDir)
        env.sdk = URL(fileURLWithPath: sdkPathText)
        editingSDK = false
        pending = [:]
        Task { await reload() }
    }

    func browseSDK() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        if p.runModal() == .OK, let u = p.url { sdkPathText = u.path }
    }

    // MARK: SDK changes

    func desired(_ e: CatalogEntry) -> Bool { pending[e.id] ?? e.isInstalled }

    func toggle(_ e: CatalogEntry) {
        let want = !desired(e)
        if want == e.isInstalled { pending[e.id] = nil } else { pending[e.id] = want }
    }

    var plannedChanges: [PlannedChange] {
        let all = catalog
        var out: [PlannedChange] = []
        for e in all {
            if let want = pending[e.id], want != e.isInstalled { out.append(PlannedChange(kind: want ? .install : .remove, entry: e)) }
            else if pendingUpdates.contains(e.id) { out.append(PlannedChange(kind: .update, entry: e)) }
        }
        return out.sorted { ($0.kind == .remove ? 0 : 1) < ($1.kind == .remove ? 0 : 1) }
    }

    func reviewChanges() { reviewChanges(plannedChanges) }

    func reviewChanges(_ changes: [PlannedChange]) {
        guard !changes.isEmpty, !busy, !cliMissing else { return }
        let env = self.env
        let adding = changes.filter { $0.kind != .remove }
        var index = adding.isEmpty ? nil : LicenseIndex.load(sdk: env.sdk)
        // A newly chosen SDK folder has no index yet although the package list is cached: listing writes it.
        if index == nil, !adding.isEmpty {
            loadingList = true
            Task {
                await loadList()
                index = LicenseIndex.load(sdk: env.sdk)
                confirm(changes, index: index)
            }
        } else {
            confirm(changes, index: index)
        }
    }

    private func confirm(_ changes: [PlannedChange], index: LicenseIndex?) {
        guard !busy else { return }
        let env = self.env
        let adding = changes.filter { $0.kind != .remove }
        let licenses = index?.unaccepted(for: changes, sdk: env.sdk) ?? []
        let items = changes.map { c in
            OperationItem(name: c.entry.title.isEmpty ? c.entry.path : c.entry.title,
                          detail: "\(c.kind.rawValue.capitalized) · \(c.entry.path) · \(c.entry.version)", size: c.knownSize)
        }
        let removing = changes.contains { $0.kind == .remove }
        var note = adding.isEmpty ? nil : "Download sizes are not part of the CLI's listing; the CLI shows each one while it downloads."
        if !adding.isEmpty, index == nil {
            note = (note ?? "") + " The license texts could not be read; the Android CLI accepts a package's license when it installs it."
        }
        begin(Operation(title: "Confirm SDK changes", verb: licenses.isEmpty ? "Apply" : "Accept and apply", items: items, note: note, danger: removing, licenses: licenses, option: nil) { log, _ in
            let results = await ChangeRunner.run(changes, env: env, onLine: log)
            if let bad = results.first(where: { $0.1 != .done }) {
                switch bad.1 {
                case .cancelled: throw OperationFailure("Cancelled. Changes already finished were kept.")
                case .failed(let m): throw OperationFailure(m)
                default: break
                }
            }
            return "\(results.count) change(s) applied."
        })
    }

    func removePackages(_ pkgs: [InstalledPackage]) {
        let changes = pkgs.map { p in
            PlannedChange(kind: .remove, entry: CatalogEntry(path: p.path, version: p.version, title: p.displayName, channel: .stable, installed: p))
        }
        reviewChanges(changes)
    }

    /// Android caches and Gradle versions are plain folders, so they go to the Trash and can be put back from there.
    func trashCleanup(_ items: [CleanupItem]) {
        guard !items.isEmpty, !busy else { return }
        let home = env.home
        let hasGradle = items.contains { $0.kind == .gradle }
        let total = items.reduce(0) { $0 + $1.sizeBytes }
        begin(Operation(
            title: "Move to Trash", verb: "Move to Trash",
            items: items.map { OperationItem(name: $0.name, detail: $0.detail, size: $0.sizeBytes) },
            note: "Nothing is deleted for good: open the Trash and choose Put Back to restore a folder." + (hasGradle
                ? " A Gradle version is listed only when no build file under the projects folder names it. A project outside that folder downloads it again on its next build." : ""),
            danger: true, option: nil
        ) { _, _ in
            try Cleanup.moveToTrash(items, home: home, trash: Cleanup.trasher(home: home))
            return "Moved \(items.count) item(s) to the Trash, \(DiskSize.format(total)) to free once the Trash is emptied."
        })
    }

    func installEmulator() {
        guard let e = catalog.first(where: { $0.path == "emulator" && $0.channel == .stable && !$0.isInstalled }) else {
            statusMessage = "Load the package list first (SDK Tools tab), then install the Android Emulator."
            return
        }
        reviewChanges([PlannedChange(kind: .install, entry: e)])
    }

    var missingFromSDK: MissingPackages {
        guard !loadingSDK, let scan else { return MissingPackages() }
        return MissingPackages.find(scan.usage, installed: installed, catalog: catalog)
    }

    func installMissing() {
        reviewChanges(missingFromSDK.entries.map { PlannedChange(kind: .install, entry: $0) })
    }

    // MARK: Operation flow

    func begin(_ op: Operation) {
        operation = op
        phase = .confirm
        log = []
        optionOn = op.option?.initial ?? false
    }

    func run() {
        guard let op = operation else { return }
        phase = .running
        let on = optionOn
        task = Task {
            let box = LogBox()
            let flush = Task { @MainActor in
                while !Task.isCancelled {
                    self.log = box.lines
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            }
            do {
                let msg = try await op.work({ box.add($0) }, on)
                flush.cancel()
                log = box.lines
                phase = .finished(msg, true)
                defaults.set(defaults.integer(forKey: Self.successesKey) + 1, forKey: Self.successesKey)
                op.afterSuccess?()
                // Not closeOperation(): that also drops the package ticks the person has not applied yet.
                if op.fromMenuBar {
                    operation = nil
                    showStarCardIfDue()
                    await reload()
                }
            } catch {
                flush.cancel()
                log = box.lines
                phase = .finished((error as? OperationFailure)?.message ?? error.localizedDescription, false)
                if op.fromMenuBar { showWindow() }
            }
        }
    }

    func cancelRun() { task?.cancel() }

    private var starDue: Bool {
        StarRequest.shouldShow(successes: defaults.integer(forKey: Self.successesKey), answered: defaults.bool(forKey: Self.answeredKey))
    }

    /// Shown at launch too, so a request left unanswered at quit comes back.
    func showStarCardIfDue() { if starDue { starCardVisible = true } }

    func answerStarRequest(openRepository: Bool) {
        defaults.set(true, forKey: Self.answeredKey)
        starCardVisible = false
        if openRepository { openStarPage() }
    }

    func openStarPage() { NSWorkspace.shared.open(StarRequest.repositoryURL) }

    func closeOperation() {
        operation = nil
        showStarCardIfDue()
        pending = [:]
        pendingUpdates = []
        Task { await reload() }
    }

    func chooseProjectsRoot() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = "Choose the folder that holds your Android projects."
        p.prompt = "Choose"
        p.directoryURL = env.projectsPickerStart
        guard p.runModal() == .OK, let u = p.url else { return }
        var saved = SavedSettings.load(supportDir: env.supportDir)
        saved.projectsRoot = u.path
        try? saved.save(supportDir: env.supportDir)
        env.projectsRoot = u
    }

    func checkProjects() {
        guard !busy else { return }
        if env.projectsRoot == nil { chooseProjectsRoot() }
        guard let root = env.projectsRoot else { return }
        scanning = true
        let store = ScanStore(supportDir: env.supportDir)
        Task {
            let result = await Task.detached { ProjectScanner.scan(root: root) }.value
            try? store.save(result)
            scan = result
            scanning = false
        }
    }
}

struct OperationFailure: Error { let message: String; init(_ m: String) { message = m } }

final class LogBox: @unchecked Sendable {
    private let l = NSLock()
    private var v: [String] = []
    func add(_ s: String) { l.lock(); v.append(s); if v.count > 400 { v.removeFirst(v.count - 400) }; l.unlock() }
    var lines: [String] { l.lock(); defer { l.unlock() }; return v }
}
