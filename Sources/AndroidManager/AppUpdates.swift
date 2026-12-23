import AppKit
import AndroidManagerCore
import SwiftUI

extension AppModel {
    /// Nil when the app runs without an Info.plist (`swift run`): there is no version to compare, so no check is made.
    /// Read once: Homebrew replaces the bundle under the running process, and the process must keep showing what it is.
    static let bundleVersion: SemVer? = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap { SemVer($0) }

    var appVersionLabel: String { Self.bundleVersion.map { "v\($0)" } ?? "dev" }

    private var releasesURL: URL {
        let hook = ProcessInfo.processInfo.environment["AM_RELEASES_URL"]
        return URL(string: hook ?? UpdateCheck.releasesURL)!
    }

    /// Shows what the last check found at once, and asks GitHub again only when the interval has passed. Any failure is silent:
    /// the next look tries again, and a missing network is no reason to tell the person anything.
    func checkForUpdate() async {
        guard let current = Self.bundleVersion else { return }
        let stored = UpdateStore.load(supportDir: env.supportDir)
        availableUpdate = UpdateCheck.newest(above: current, in: stored?.releases ?? [])
        guard UpdateCheck.isDue(lastCheck: stored?.checkedAt) else { return }
        var request = URLRequest(url: releasesURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SDK-Manager-for-Android/\(current)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse).map({ $0.statusCode == 200 }) ?? response.url?.isFileURL == true,
              let releases = UpdateCheck.parse(data) else { return }
        try? UpdateStore(checkedAt: Date(), releases: releases).save(supportDir: env.supportDir)
        availableUpdate = UpdateCheck.newest(above: current, in: releases)
    }

    /// For the life of the app: closing the window leaves it in the menu bar, so launches can be weeks apart.
    func keepCheckingForUpdate() async {
        // The continuous clock also counts the time a Mac sleeps, so a check that came due meanwhile runs soon after it wakes.
        while (try? await Task.sleep(for: .seconds(UpdateCheck.pollInterval), tolerance: .seconds(30), clock: .continuous)) != nil {
            // The open dialog names one release and acts on it; it must not change under the person.
            if !updateDialog { await checkForUpdate() }
            await recheckCLI()
        }
    }

    /// For the menu bar, which stays reachable while the window is closed or has one of its own menus open.
    func showUpdateDialog() {
        menu.close()
        updateDialog = true
        showWindow()
    }

    func openReleasePage() {
        if let u = availableUpdate, let url = URL(string: u.url) { NSWorkspace.shared.open(url) }
    }

    /// Homebrew replaces the bundle, then the app starts the new copy and quits.
    func updateAndRestart() {
        guard case .tap(let brew) = installKind, let u = availableUpdate, let current = Self.bundleVersion, !busy else { return }
        updateDialog = false
        let bundle = Bundle.main.bundleURL
        let cask = BrewCask.current()
        let environment = env.childEnvironment
        let target = u.version?.description ?? u.tag
        begin(Operation(title: "Update to \(target)", verb: "Update and restart", items: [], note: nil, danger: false, option: nil,
                        cancellable: false, afterSuccess: { Self.relaunch(bundle) }) { log, _ in
            do {
                let now = try await BrewUpdate.run(brew: brew, cask: cask, bundle: bundle, running: current, environment: environment, onLine: log)
                return "Updated to \(now). Restarting…"
            } catch BrewUpdate.Failure.failed(let message) {
                throw OperationFailure(message)
            } catch BrewUpdate.Failure.notYetPublished {
                throw OperationFailure("Homebrew has no newer version of the app yet. The tap is updated a few minutes after a release; try again later.")
            }
        })
        run()
    }

    /// The helper waits for this process to exit before it opens the bundle, so the new copy is not mistaken for the running one.
    private static func relaunch(_ bundle: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "n=0; while kill -0 \"$0\" 2>/dev/null && [ $n -lt 100 ]; do sleep 0.2; n=$((n+1)); done; exec /usr/bin/open \"$1\"",
                       String(ProcessInfo.processInfo.processIdentifier), bundle.path]
        // `open` hands this environment to the new app; the screenshot hooks must not make it replay the caller's script.
        p.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("AM_SNAPSHOT") && $0.key != "AM_SHOTS" }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            NSApp.terminate(nil)
        }
    }
}

/// "Version X is available": release notes, Later, and the one action this install can take.
struct UpdateDialog: View {
    @EnvironmentObject var m: AppModel

    private var release: Release? { m.availableUpdate }
    private var isTap: Bool { if case .tap = m.installKind { return true } else { return false } }

    var body: some View {
        M3Dialog(symbol: .upgrade, tone: .primary, title: "Version \(release?.version?.description ?? release?.tag ?? "") is available") {
            VStack(alignment: .leading, spacing: 16) {
                Text(isTap
                     ? "You have \(m.appVersionLabel.dropFirst(m.appVersionLabel.hasPrefix("v") ? 1 : 0)). Installed with Homebrew. Update and restart runs brew update and brew upgrade, then opens the new version."
                     : "You have \(m.appVersionLabel.dropFirst(m.appVersionLabel.hasPrefix("v") ? 1 : 0)). Installed from a DMG. Download the new DMG from the release page and drag the app to Applications.")
                    .font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    M3Button(title: "Release notes", kind: .text) { m.openReleasePage() }
                    Spacer()
                    Button("Later") { m.updateDialog = false }.keyboardShortcut(.cancelAction).buttonStyle(M3ButtonStyle(kind: .text)).focusEffectDisabled()
                    if isTap {
                        Button("Update and restart") { m.updateAndRestart() }
                            .keyboardShortcut(.defaultAction).buttonStyle(M3ButtonStyle(kind: .filled)).focusEffectDisabled()
                            .disabled(m.busy)
                    } else {
                        Button("Download") { m.openReleasePage(); m.updateDialog = false }
                            .keyboardShortcut(.defaultAction).buttonStyle(M3ButtonStyle(kind: .filled)).focusEffectDisabled()
                    }
                }
            }
        }
    }
}
