import AndroidManagerCore
import SwiftUI

struct DevicesView: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !m.emulatorInstalled {
                M3Banner(message: "The Android Emulator package is not installed in this SDK, so devices cannot start.") {
                    M3Button(title: "Install emulator…", kind: .tonal, compact: true) { m.installEmulator() }.disabled(m.busy || m.cliMissing)
                }
            }
            Text("Devices in \(m.env.avdHome.path).")
                .font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant)
            HStack(spacing: 12) {
                Text("Device").frame(maxWidth: .infinity, alignment: .leading)
                Text("System image").frame(width: 250, alignment: .leading)
                Text("Size").frame(width: 84, alignment: .trailing)
                Text("State").frame(width: 100, alignment: .leading)
                Text("").frame(width: 140)
            }
            .font(M3Type.labelMedium).foregroundStyle(M3.onSurfaceVariant).padding(.leading, 76).padding(.trailing, 16)
            ScrollView {
                LazyVStack(spacing: 8) { ForEach(m.avds) { a in DeviceRow(avd: a) } }
            }
            HStack {
                Text("Total: \(DiskSize.format(m.avds.reduce(0) { $0 + $1.sizeBytes })) in \(m.avds.count) device(s)")
                    .font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant)
                Spacer()
                M3Button(title: "Refresh", icon: .refresh, kind: .outlined) { Task { await m.reload() } }.disabled(m.busy)
                M3Button(title: "New device", icon: .add, kind: .filled) { m.newDevice() }.disabled(m.busy || m.cliMissing)
            }
        }
    }
}

struct DeviceRow: View {
    @EnvironmentObject var m: AppModel
    let avd: AVD

    private var isTablet: Bool { (avd.displayName + avd.name).lowercased().contains("tablet") }

    private var badgeColors: (container: Color, content: Color) {
        if avd.running { return (M3.primary, M3.onPrimary) }
        let palette = [(M3.tertiaryContainer, M3.onTertiaryContainer), (M3.okContainer, M3.onOkContainer), (M3.primaryContainer, M3.onPrimaryContainer)]
        return palette[abs(avd.name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % palette.count]
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                M3ShapeBadge(shape: isTablet ? .flower : .clover, size: 52, container: badgeColors.container) {
                    M3Icon(isTablet ? .tablet : .phone, size: 24).foregroundStyle(badgeColors.content)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(avd.displayName).font(M3Type.titleMedium).foregroundStyle(M3.onSurface).lineLimit(1)
                    Text(avd.name + (avd.alwaysColdBoot ? " · always cold boot" : "")).font(M3Type.mono(11)).foregroundStyle(M3.onSurfaceVariant).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(avd.imageLabel).font(M3Type.roboto(13)).foregroundStyle(M3.onSurface).lineLimit(2).truncationMode(.middle)
                    if !avd.imageInstalled { Text("Image not installed").font(M3Type.bodySmall).foregroundStyle(M3.error) }
                }.frame(width: 250, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(DiskSize.format(avd.sizeBytes)).font(M3Type.mono(12)).foregroundStyle(M3.onSurface)
                    if avd.hasQuickBootSnapshot { Text("has snapshot").font(M3Type.bodySmall).foregroundStyle(M3.onSurfaceVariant) }
                }.frame(width: 84, alignment: .trailing)
                HStack(spacing: 6) {
                    Circle().fill(avd.running ? M3.ok : M3.outline).frame(width: 8, height: 8)
                    Text(avd.running ? "Running" : "Stopped").font(M3Type.labelMedium).foregroundStyle(avd.running ? M3.onOkContainer : M3.onSurfaceVariant)
                }
                .padding(.horizontal, 12).frame(height: 28, alignment: .leading)
                .background(Capsule().fill(avd.running ? M3.okContainer : M3.surfaceContainerHighest))
                .frame(width: 100, alignment: .leading)
                .accessibilityElement(children: .combine)
                HStack(spacing: 4) {
                    if avd.running {
                        M3Button(title: "Stop", icon: .stop, kind: .tonal, compact: true) { m.stopDevice(avd) }.disabled(m.cliMissing)
                    } else {
                        M3Button(title: "Start", icon: .play, kind: .filled, compact: true) { m.startDevice(avd, cold: false) }.disabled(m.cliMissing)
                    }
                    M3MenuButton(id: "more:\(avd.name)", symbol: .moreVert, label: "More") { menuItems }
                }.frame(width: 140, alignment: .trailing).disabled(m.operation != nil)
            }
            if avd.running {
                WaveLine(amplitude: 3, wavelength: 26).stroke(M3.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round)).frame(height: 10)
                    .padding(.horizontal, 6).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .m3Surface(avd.running ? M3.primaryContainer.opacity(0.45) : M3.surfaceContainer, radius: 20)
    }

    /// Cold boot, Delete snapshot, Always cold boot, Copy, Wipe data and Delete need a stopped device; Show in Finder never does.
    private var menuItems: [M3MenuItem] {
        let stopped = !avd.running
        return [
            M3MenuItem(title: "Cold boot", symbol: .refresh, enabled: stopped) { m.startDevice(avd, cold: true) },
            M3MenuItem(title: "Delete snapshot…", symbol: .deleteSweep, enabled: stopped) { m.deleteSnapshot(avd) },
            M3MenuItem(title: "Always cold boot", checked: avd.alwaysColdBoot, enabled: stopped) { m.setAlwaysColdBoot(avd, !avd.alwaysColdBoot) },
            M3MenuItem(title: "Copy…", symbol: .contentCopy, enabled: stopped) { m.copyDevice(avd) },
            M3MenuItem(title: "Wipe data…", symbol: .cleaning, enabled: stopped, destructive: true, dividerAbove: true) { m.wipe(avd) },
            M3MenuItem(title: "Delete…", symbol: .delete, enabled: stopped, destructive: true) { m.delete(avd) },
            M3MenuItem(title: "Show in Finder", symbol: .folderOpen, dividerAbove: true) { m.showInFinder(avd) },
        ]
    }
}
