/// What the menu bar says about updates: the ones for installed SDK packages, and a newer version of the app itself.
public struct MenuBarUpdates: Sendable, Equatable {
    public let sdk: Int
    public let app: Release?

    public init(sdk: Int, app: Release?) { self.sdk = sdk; self.app = app }

    private var appVersion: String? { app.map { $0.version?.description ?? $0.tag } }

    public var marked: Bool { sdk > 0 || app != nil }

    public var iconLabel: String {
        (["SDK Manager"] + [appVersion.map { "version \($0) available" }, sdk > 0 ? "SDK updates available" : nil].compactMap { $0 })
            .joined(separator: ", ")
    }

    public var sdkTitle: String? {
        switch sdk {
        case 0: return nil
        case 1: return "1 SDK update available…"
        default: return "\(sdk) SDK updates available…"
        }
    }

    public var appTitle: String? { appVersion.map { "Update SDK Manager to \($0)…" } }
}
