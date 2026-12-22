import AndroidManagerCore
import AppKit
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case platforms = "SDK Platforms", devices = "Devices", tools = "SDK Tools", disk = "Disk", sites = "SDK Update Sites"
    var id: String { rawValue }

    /// The rail shows the short name; VoiceOver and the page headline use the full one.
    var railLabel: String {
        switch self {
        case .platforms: return "Platforms"
        case .tools: return "Tools"
        case .sites: return "Sites"
        case .devices: return "Devices"
        case .disk: return "Disk"
        }
    }

    var symbol: M3Symbol {
        switch self {
        case .platforms: return .layers
        case .tools: return .build
        case .sites: return .cloud
        case .devices: return .phone
        case .disk: return .hardDrive
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject var menu: M3MenuState

    private var modal: Bool { m.operation != nil || m.deviceForm != nil || menu.presented != nil || m.updateDialog }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                HStack(spacing: 0) {
                    NavigationRail()
                    pane
                }
                .disabled(modal)
                .accessibilityHidden(modal)

                // Drawn before the menu overlay so an open menu is never hidden behind the card.
                if m.operation == nil && m.starCardVisible {
                    StarRequestCard()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        // Every tab keeps its main action (Apply, Remove, Refresh) in the bottom-right footer row:
                        // 12 pt window margin + 20 pt pane padding + 56 pt button, plus a 12 pt gap. A one-line status
                        // message under the footer (44 pt + 12 pt stack spacing) lifts the footer by 56 pt more.
                        .padding(.trailing, 24).padding(.bottom, m.statusMessage == nil ? 100 : 156)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                if let p = menu.presented {
                    M3MenuOverlay(state: menu, presented: p, rootSize: geo.size)
                }
                if m.updateDialog { UpdateDialog() }
                if m.operation == nil, m.deviceForm != nil { DeviceFormDialog() }
                if let op = m.operation {
                    OperationDialog(op: op)
                }
            }
            .animation(.easeOut(duration: 0.2), value: m.operation?.id)
            .animation(.easeOut(duration: 0.2), value: m.starCardVisible)
            .animation(.easeOut(duration: 0.15), value: menu.presented?.items.count)
        }
        .coordinateSpace(name: "m3root")
        .background(M3.surface)
        .environmentObject(menu)
    }

    private var pane: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if m.cliMissing { cliBanner }
            else if let old = m.outdatedCLI { outdatedBanner(old) }
            sdkLocation
            Group {
                switch m.tab {
                case .platforms: SDKTabView(tab: .platforms)
                case .tools: SDKTabView(tab: .tools)
                case .sites: UpdateSitesView()
                case .devices: DevicesView()
                case .disk: DiskView()
                }
            }
            if let s = m.statusMessage {
                HStack(spacing: 8) {
                    M3Icon(.info, size: 20)
                    Text(s).font(M3Type.bodyMedium)
                }
                .foregroundStyle(M3.inverseOnSurface)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .m3Surface(M3.inverseSurface, radius: M3Radius.xs)
            }
        }
        .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: M3Radius.xl, style: .continuous).fill(M3.surfaceContainerLow))
        .padding([.top, .trailing, .bottom], 12)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Manager for the Android SDK and Devices").font(M3Type.labelMedium).foregroundStyle(M3.onSurfaceVariant)
                Text(m.tab.rawValue).font(M3Type.headline).foregroundStyle(M3.onSurface)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if m.loadingSDK || m.loadingList || m.scanning { M3CircularProgress(size: 24) }
        }
    }

    private var cliBanner: some View {
        M3Banner(message: "The Android CLI is not installed, so SDK changes and device start, stop and delete are off. Install it with:") {
            HStack(spacing: 8) {
                Text(AppModel.cliInstallCommand).font(M3Type.mono(13)).textSelection(.enabled)
                    .foregroundStyle(M3.onWarnContainer)
                M3Button(title: "Copy", kind: .tonal, compact: true) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AppModel.cliInstallCommand, forType: .string)
                }
            }
        }
    }

    private func outdatedBanner(_ old: OutdatedCLI) -> some View {
        let message = old.shadowed.map {
            "Android CLI \(old.current) runs, although \($0) is installed: the installed launcher starts the older copy in ~/.android/bin."
        } ?? "Android CLI \(old.current) is out of date. Version \(old.latest) is available."
        return M3Banner(message: message) {
            M3Button(title: "Update CLI…", kind: .tonal, compact: true) { m.updateCLI() }.disabled(m.busy)
        }
    }

    private var sdkLocation: some View {
        HStack(alignment: .center, spacing: 12) {
            M3OutlinedField(label: "Android SDK Location:") {
                if m.editingSDK {
                    TextField("SDK path", text: $m.sdkPathText).textFieldStyle(.plain)
                } else {
                    Text(m.env.sdk.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: 620)
            if m.editingSDK {
                M3Button(title: "Browse…", kind: .outlined, compact: true) { m.browseSDK() }
                M3Button(title: "Save", kind: .filled, compact: true) { m.applySDKPath() }.disabled(m.sdkPathText.isEmpty)
                M3Button(title: "Cancel", kind: .text, compact: true) { m.sdkPathText = m.env.sdk.path; m.editingSDK = false }
            } else {
                M3Button(title: "Edit", icon: .edit, kind: .text, compact: true) { m.editingSDK = true }
            }
            Spacer(minLength: 0)
            if !m.engineVersion.isEmpty {
                Text("Android CLI \(m.engineVersion)").font(M3Type.mono(12)).foregroundStyle(M3.onSurfaceVariant)
            }
        }
    }
}

/// The 88 pt navigation rail: one place for all five screens. Its top clears the window's traffic lights.
struct NavigationRail: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        VStack(spacing: 12) {
            M3ShapeBadge(shape: .cookie, size: 52, container: M3.primaryContainer) {
                M3Icon(.android, size: 28, fill: true).foregroundStyle(M3.onPrimaryContainer)
            }
            .padding(.top, 40).padding(.bottom, 20)
            .accessibilityHidden(true)
            ForEach(MainTab.allCases) { t in
                let on = m.tab == t
                Button { m.tab = t } label: {
                    VStack(spacing: 4) {
                        M3Icon(t.symbol, size: 24, fill: on)
                            .foregroundStyle(on ? M3.onSecondaryContainer : M3.onSurfaceVariant)
                            .frame(width: 56, height: 32)
                            .background(Capsule().fill(on ? M3.secondaryContainer : .clear))
                        Text(t.railLabel).font(on ? M3Type.roboto(12, 700) : M3Type.labelMedium)
                            .foregroundStyle(on ? M3.onSurface : M3.onSurfaceVariant)
                    }
                    .frame(width: 80).contentShape(Rectangle())
                }
                .buttonStyle(RailItemStyle()).focusEffectDisabled()
                .accessibilityLabel(t.rawValue)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
            Spacer()
            if let u = m.availableUpdate { updateItem(u) }
            Button { m.openStarPage() } label: {
                VStack(spacing: 4) {
                    StarShape().stroke(M3.onSurfaceVariant, style: StrokeStyle(lineWidth: 2, lineJoin: .round)).frame(width: 22, height: 22).frame(width: 56, height: 32)
                    Text("Star on\nGitHub").font(M3Type.labelMedium).foregroundStyle(M3.onSurfaceVariant)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 80).contentShape(Rectangle())
            }
            .buttonStyle(RailItemStyle()).focusEffectDisabled()
            .accessibilityLabel("Star on GitHub")
            .help("Open the project on GitHub")
            .padding(.bottom, 8)
            Text(m.appVersionLabel).font(M3Type.roboto(11, 500)).foregroundStyle(M3.onSurfaceVariant)
                .lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 4).padding(.bottom, 16)
                .accessibilityLabel("Version \(m.appVersionLabel.hasPrefix("v") ? String(m.appVersionLabel.dropFirst()) : m.appVersionLabel)")
        }
        .frame(width: 88)
    }

    /// Looks like a tab, but opens the update dialog. The dot marks it as something new.
    private func updateItem(_ release: Release) -> some View {
        Button { m.updateDialog = true } label: {
            VStack(spacing: 4) {
                M3Icon(.upgrade, size: 24).foregroundStyle(M3.onTertiaryContainer)
                    .frame(width: 56, height: 32)
                    .background(Capsule().fill(M3.tertiaryContainer))
                    .overlay(alignment: .topTrailing) { Circle().fill(M3.error).frame(width: 6, height: 6).offset(x: -6, y: 4) }
                Text("Update").font(M3Type.labelMedium).foregroundStyle(M3.onSurfaceVariant)
            }
            .frame(width: 80).contentShape(Rectangle())
        }
        .buttonStyle(RailItemStyle()).focusEffectDisabled()
        .accessibilityLabel("Update available: version \(release.version?.description ?? release.tag)")
    }

    private struct RailItemStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { StyledBody(configuration: configuration) }
        struct StyledBody: View {
            let configuration: ButtonStyleConfiguration
            @Environment(\.isFocused) private var focused
            var body: some View {
                configuration.label
                    .opacity(configuration.isPressed ? 0.7 : 1)
                    .overlay(RoundedRectangle(cornerRadius: M3Radius.m).stroke(focused ? M3.secondary : .clear, lineWidth: 3))
            }
        }
    }
}

/// The one-time star request: a card over the content in the bottom-right corner, with no scrim so the app stays usable.
struct StarRequestCard: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                StarShape().fill(M3.primary).frame(width: 22, height: 22).frame(width: 24, height: 40)
                Text("Star SDK Manager on GitHub").font(M3Type.titleMedium).foregroundStyle(M3.onSurface)
                    .fixedSize(horizontal: false, vertical: true).frame(minHeight: 40, alignment: .leading)
                Spacer(minLength: 0)
                M3IconButton(symbol: .close, label: "Close") { m.answerStarRequest(openRepository: false) }
            }
            Text("A star helps other Android developers find this app.").font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                M3Button(title: "No thanks", kind: .text, compact: true) { m.answerStarRequest(openRepository: false) }
                M3Button(title: "Star on GitHub", kind: .filled, compact: true) { m.answerStarRequest(openRepository: true) }
            }
        }
        .padding(16)
        .frame(width: 380)
        .m3Surface(M3.surfaceContainerHigh, radius: M3Radius.l)
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Star SDK Manager on GitHub")
    }
}
