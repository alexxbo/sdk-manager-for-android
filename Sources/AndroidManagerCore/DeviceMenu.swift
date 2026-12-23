/// What the menu bar offers for one device.
public enum DeviceMenuAction: CaseIterable, Sendable {
    case start, coldBoot, headless, stop

    public var title: String {
        switch self {
        case .start: return "Start"
        case .coldBoot: return "Cold boot"
        case .headless: return "Start headless"
        case .stop: return "Stop"
        }
    }

    /// `emulator start` in Android CLI 1.0 rejects `--headless`. An unread version counts as new enough:
    /// the CLI then answers for itself.
    public func needsNewerCLI(than version: String) -> Bool {
        self == .headless && version.first?.isNumber == true && VersionOrder.compare(version, "1.1") == .orderedAscending
    }

    public func enabled(running: Bool, emulatorInstalled: Bool, cliMissing: Bool, cliVersion: String, busy: Bool) -> Bool {
        if cliMissing || busy || needsNewerCLI(than: cliVersion) { return false }
        return self == .stop ? running : !running && emulatorInstalled
    }
}
