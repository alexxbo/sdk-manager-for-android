import AppKit
import AndroidManagerCore
import Foundation

extension AppModel {
    private func startNow(_ op: Operation, fromMenuBar: Bool = false) {
        guard !busy, !cliMissing else { return }
        var op = op
        op.fromMenuBar = fromMenuBar
        begin(op)
        run()
    }

    func startDevice(_ a: AVD, cold: Bool, headless: Bool = false, fromMenuBar: Bool = false) {
        let env = self.env
        let headless = headless || ProcessInfo.processInfo.environment["AM_HEADLESS"] != nil
        startNow(Operation(title: cold ? "Cold boot \(a.displayName)" : "Start \(a.displayName)", verb: "Start", items: [], note: nil, danger: false, option: nil) { log, _ in
            try await DeviceActions(env: env).start(a, cold: cold, headless: headless, onLine: log)
            return "\(a.displayName) is running."
        }, fromMenuBar: fromMenuBar)
    }

    func stopDevice(_ a: AVD, fromMenuBar: Bool = false) {
        let env = self.env
        startNow(Operation(title: "Stop \(a.displayName)", verb: "Stop", items: [], note: nil, danger: false, option: nil) { log, _ in
            try await DeviceActions(env: env).stop(a, onLine: log)
            return "\(a.displayName) stopped."
        }, fromMenuBar: fromMenuBar)
    }

    func deleteSnapshot(_ a: AVD) {
        guard !busy else { return }
        let env = self.env
        statusMessage = "Measuring \(a.displayName)'s snapshot with qemu-img. This can take about 20 seconds."
        measuring = true
        Task {
            let estimate = await DeviceActions(env: env).reclaimableEstimate(a)
            measuring = false
            statusMessage = nil
            let items = [
                OperationItem(name: "Quick Boot snapshot default_boot", detail: "inside the *.qcow2 disks and snapshots/default_boot", size: estimate),
            ]
            begin(Operation(
                title: "Delete snapshot of \(a.displayName)", verb: "Delete snapshot", items: items,
                note: "The size is an estimate from qemu-img measure. Apps and data stay; the next start is a cold boot, as from a powered-off device. If the disk file does not shrink, it is compacted and keeps its backing file. Quick Boot saves a new snapshot when the device stops, unless Always cold boot is on.",
                danger: false, option: OperationOption(label: "Always cold boot (never save a snapshot on exit)", initial: a.alwaysColdBoot)
            ) { log, on in
                let act = DeviceActions(env: env)
                let r = try await act.deleteQuickBootSnapshot(a, onLine: log)
                try act.setAlwaysColdBoot(a, on)
                var msg = "Freed \(DiskSize.format(r.freedBytes))."
                if r.compacted { msg += " The disk was compacted." }
                if !r.notes.isEmpty { msg += " " + r.notes.joined(separator: " ") }
                return msg
            })
        }
    }

    func setAlwaysColdBoot(_ a: AVD, _ on: Bool) {
        try? DeviceActions(env: env).setAlwaysColdBoot(a, on)
        Task { await reload() }
    }

    func wipe(_ a: AVD) {
        let env = self.env
        let act = DeviceActions(env: env)
        let items = act.wipeCandidates(a).map {
            OperationItem(name: $0.lastPathComponent, detail: "in \(a.name).avd", size: DiskSize.allocated($0))
        }.sorted { ($0.size ?? 0) > ($1.size ?? 0) }
        begin(Operation(
            title: "Wipe data of \(a.displayName)", verb: "Wipe data", items: items,
            note: "Like the IDE's Wipe Data: everything in the device folder goes except config.ini, sdcard.img, user-settings.ini, boot.prop, environments, environment.ini and userdata.img. The device must be stopped.",
            danger: true, option: nil
        ) { _, _ in
            try await act.wipe(a)
            return "Wiped \(a.displayName)."
        })
    }

    func delete(_ a: AVD) {
        guard !cliMissing else { return }
        let env = self.env
        begin(Operation(
            title: "Delete \(a.displayName)", verb: "Delete device", items: [OperationItem(name: a.displayName, detail: a.directory.path, size: a.sizeBytes)],
            note: "Removes the device and its folder through the Android CLI. System images stay in the SDK.", danger: true, option: nil
        ) { log, _ in
            try await DeviceActions(env: env).delete(a)
            return "Deleted \(a.displayName)."
        })
    }

    func newDevice() {
        guard !busy, !cliMissing else { return }
        deviceForm = DeviceForm(kind: .create, loadingProfiles: true, name: "")
        let env = self.env
        Task {
            do {
                let list = try await DeviceActions(env: env).profiles()
                guard deviceForm?.kind == .create else { return }
                deviceForm?.profiles = list
                deviceForm?.loadingProfiles = false
                chooseProfile(list.contains("medium_phone") ? "medium_phone" : list[0])
            } catch {
                deviceForm?.loadingProfiles = false
                deviceForm?.profilesError = "Could not load the device profiles: \(error.localizedDescription)"
            }
        }
    }

    func chooseProfile(_ p: String) {
        deviceForm?.profile = p
        if deviceForm?.nameEdited == false { deviceForm?.name = DeviceNaming.profileLabel(p) }
    }

    func copyDevice(_ a: AVD) {
        guard !busy, !cliMissing else { return }
        deviceForm = DeviceForm(kind: .copy(a), name: "\(a.displayName) copy")
    }

    func cancelDeviceForm() {
        deviceCheck?.cancel()
        deviceCheck = nil
        deviceForm = nil
    }

    func submitDeviceForm() {
        guard let f = deviceForm, f.valid, !busy, !cliMissing else { return }
        switch f.kind {
        case .create:
            deviceForm?.checking = true
            deviceCheck = Task { await checkThenCreate(profile: f.profile, name: f.trimmedName) }
        case .copy(let a):
            deviceForm = nil
            let env = self.env
            let name = f.trimmedName
            startNow(Operation(title: "Copy \(a.displayName)", verb: "Copy device", items: [], note: nil, danger: false, option: nil) { log, _ in
                _ = try await DeviceActions(env: env).copy(a, displayName: name, onLine: log)
                return "Copied \(a.displayName) to \(name)."
            })
        }
    }

    private func checkThenCreate(profile: String, name: String) async {
        let env = self.env
        let staging = try? DeviceStaging(supportDir: env.supportDir)
        var downloads: DeviceDownloads?
        if let staging { downloads = try? await DeviceActions(env: env).downloads(for: profile, staging: staging) }
        guard !Task.isCancelled else { return }
        deviceForm = nil
        let known = downloads != nil, licenses = downloads?.licenses ?? []
        let op = Operation(
            title: "Create \(name)", verb: licenses.isEmpty ? "Create device" : "Accept and create",
            items: (downloads?.packages ?? []).map { OperationItem(name: $0.title, detail: "Download · \($0.path) · \($0.version)", size: $0.sizeBytes) },
            note: known ? nil : "The app could not find out which packages the Android CLI will download for this profile, so it cannot show their licenses. The CLI accepts the license of each package it downloads.",
            danger: false, licenses: licenses, option: nil
        ) { log, _ in
            do { _ = try await DeviceActions(env: env).create(profile: profile, displayName: name, staging: staging, onLine: log) }
            catch is CancellationError { throw OperationFailure("Cancelled. No device was created.") }
            return "Created \(name)."
        }
        if known, licenses.isEmpty { startNow(op) } else { begin(op) }
    }

    func showInFinder(_ a: AVD) { NSWorkspace.shared.activateFileViewerSelecting([a.directory]) }

    // MARK: Connected devices

    func refreshPhones() async {
        let act = DeviceActions(env: env)
        guard act.adbInstalled else { connected = ConnectedDevices(); phonesError = nil; return }
        do {
            connected = try await act.connectedDevices()
            phonesError = nil
        } catch {
            connected = ConnectedDevices()
            phonesError = "adb could not list devices: \(error.localizedDescription)"
        }
    }

    var canMirror: Bool { !cliMissing && MirrorSupport.supported(cliVersion: engineVersion) }

    func mirror(serial: String, name: String) {
        guard canMirror else { return }
        let env = self.env
        flash("Opening a mirror window for \(name). The first time can take a while.")
        Task {
            do { try await DeviceActions(env: env).mirror(serial: serial) }
            catch { statusMessage = "Could not mirror \(name): \(error.localizedDescription)" }
        }
    }

    /// A status message that clears itself unless something else replaced it meanwhile.
    private func flash(_ message: String) {
        statusMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if statusMessage == message { statusMessage = nil }
        }
    }

    /// Takes a drop on a device row. Returns false when nothing in it can be installed.
    @discardableResult
    func installAPKs(_ urls: [URL], serial: String, name: String) -> Bool {
        guard !busy, !cliMissing else { return false }
        let apks = urls.filter { $0.pathExtension.lowercased() == "apk" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !apks.isEmpty, apks.count == urls.count else {
            flash("Only .apk files can be installed.")
            return false
        }
        let env = self.env
        statusMessage = nil
        begin(Operation(
            title: "Install on \(name)", verb: "Install",
            items: apks.map { OperationItem(name: $0.lastPathComponent, detail: $0.deletingLastPathComponent().path, size: DiskSize.allocated($0)) },
            note: apks.count > 1
                ? "These files are installed together, as the split APKs of one app. To install several apps, drop them one at a time."
                : "An app that is already installed is updated and keeps its data.",
            danger: false, option: nil
        ) { log, _ in
            do { try await DeviceActions(env: env).install(apks: apks, serial: serial, onLine: log) }
            catch is CancellationError { throw OperationFailure("Cancelled.") }
            return "Installed on \(name)."
        })
        return true
    }
}
