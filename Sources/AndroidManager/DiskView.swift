import AndroidManagerCore
import SwiftUI

struct DiskView: View {
    @EnvironmentObject var m: AppModel
    @State private var selected: Set<String> = []

    private var rows: [DiskRow] { DiskReport.build(installed: m.installed, avds: m.avds, scan: m.scan, cleanup: m.cleanup) }
    private var packageTotal: Int64 { m.installed.reduce(0) { $0 + $1.sizeBytes } }
    private var deviceTotal: Int64 { m.avds.reduce(0) { $0 + $1.sizeBytes } }
    private var cleanupTotal: Int64 { m.cleanup.reduce(0) { $0 + $1.sizeBytes } }
    private var removable: Bool { rows.contains { selected.contains($0.id) && $0.kind == .package } }
    private var trashable: Bool { rows.contains { selected.contains($0.id) && $0.kind != .package && selectable($0) } }

    /// Caches can always go; a Gradle version only once a project scan shows that no build file names it.
    private func selectable(_ r: DiskRow) -> Bool {
        switch r.kind {
        case .package, .cache: return true
        case .gradle: return r.notFoundInProjects == true
        case .device: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                tile("SDK packages", packageTotal, M3.primaryContainer, M3.onPrimaryContainer, seed: 0.4)
                tile("Devices", deviceTotal, M3.tertiaryContainer, M3.onTertiaryContainer, seed: 1.7)
                tile("Caches and Gradle", cleanupTotal, M3.secondaryContainer, M3.onSecondaryContainer, seed: 2.1)
                tile("Total", packageTotal + deviceTotal + cleanupTotal, M3.okContainer, M3.onOkContainer, seed: 2.9)
            }
            usageBar
            projects
            missing
            HStack(spacing: 12) {
                Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                Text("Kind").frame(width: 100, alignment: .leading)
                Text("Marks").frame(width: 260, alignment: .leading)
                Text("Size").frame(width: 90, alignment: .trailing)
            }.font(M3Type.labelMedium).foregroundStyle(M3.onSurfaceVariant).padding(.leading, 112).padding(.trailing, 16)
            ScrollView {
                LazyVStack(spacing: 2) { ForEach(rows) { r in row(r) } }
            }
            HStack {
                Text("Select SDK packages to remove them, or caches and Gradle versions to move them to the Trash. Devices are managed in the Devices tab.")
                    .font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant)
                Spacer()
                Button("Move selected to Trash…", role: .destructive) {
                    let ids = Set(rows.filter { selected.contains($0.id) && selectable($0) && $0.kind != .package }.map(\.id))
                    m.trashCleanup(m.cleanup.filter { ids.contains(($0.kind == .gradle ? DiskRow.Kind.gradle : .cache).rawValue + ":" + $0.key) })
                }
                .buttonStyle(M3ButtonStyle(kind: .tonal)).focusEffectDisabled()
                .disabled(!trashable || m.busy)
                Button("Remove selected packages…", role: .destructive) {
                    let ids = selected.filter { $0.hasPrefix("SDK package:") }
                    let pk = m.installed.filter { p in ids.contains("\(DiskRow.Kind.package.rawValue):" + p.path) }
                    m.removePackages(pk)
                }
                .buttonStyle(M3ButtonStyle(kind: .tonal)).focusEffectDisabled()
                .disabled(!removable || m.busy || m.cliMissing)
            }
        }
    }

    private func tile(_ label: String, _ v: Int64, _ container: Color, _ content: Color, seed: Double) -> some View {
        let parts = DiskSize.format(v).split(separator: " ", maxSplits: 1).map(String.init)
        return VStack(alignment: .leading, spacing: 0) {
            Text(label).font(M3Type.titleSmall).foregroundStyle(content)
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(parts.first ?? "").font(M3Type.flex(64, weight: 900, width: 62)).foregroundStyle(content)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(parts.count > 1 ? parts[1] : "").font(M3Type.titleMedium).foregroundStyle(content)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 28, style: .continuous).fill(container)
                BlobShape(seed: seed).fill(content.opacity(0.22)).frame(width: 96, height: 96).offset(x: 24, y: -24)
            }.clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        )
        .accessibilityElement(children: .combine)
    }

    private var usageBar: some View {
        GeometryReader { g in
            let total = max(1, packageTotal + deviceTotal + cleanupTotal)
            let minimum: CGFloat = 8, gap: CGFloat = 4
            // Each capsule keeps a minimum width and the rest is shared by size, so the bar never outgrows the tiles.
            let spare = max(0, g.size.width - 2 * gap - 3 * minimum)
            HStack(spacing: gap) {
                Capsule().fill(M3.primary).frame(width: minimum + spare * CGFloat(packageTotal) / CGFloat(total))
                Capsule().fill(M3.tertiary).frame(width: minimum + spare * CGFloat(deviceTotal) / CGFloat(total))
                Capsule().fill(M3.secondary).frame(width: minimum + spare * CGFloat(cleanupTotal) / CGFloat(total))
            }
        }
        .frame(height: 8).accessibilityHidden(true)
    }

    private var projects: some View {
        HStack(spacing: 12) {
            M3Icon(.folderOpen, size: 28).foregroundStyle(M3.onSurfaceVariant)
            VStack(alignment: .leading, spacing: 2) {
                Text("Projects folder: \(m.env.projectsRoot?.path ?? "not chosen")").font(M3Type.mono(13)).foregroundStyle(M3.onSurface)
                    .lineLimit(1).truncationMode(.middle)
                if m.scanning, let root = m.env.projectsRoot { Text("Scanning \(root.path)…").font(M3Type.bodySmall).foregroundStyle(M3.onSurfaceVariant) }
                else if let s = m.scan {
                    Text("Checked \(AMFormat.date(s.date)) · \(s.usage.filesScanned) build files in \(s.usage.projects) projects under \(s.root)")
                        .font(M3Type.bodySmall).foregroundStyle(M3.onSurfaceVariant).lineLimit(2)
                } else {
                    Text("\"Not found in projects\" appears after you press Check projects. Nothing is scanned on launch.")
                        .font(M3Type.bodySmall).foregroundStyle(M3.onSurfaceVariant).lineLimit(2)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            M3Button(title: m.env.projectsRoot == nil ? "Choose…" : "Change…", kind: .outlined, compact: true) { m.chooseProjectsRoot() }.disabled(m.busy)
            M3Button(title: m.env.projectsRoot == nil ? "Check projects…" : "Check projects", icon: .search, kind: .tonal, compact: true) { m.checkProjects() }.disabled(m.busy)
        }
        .padding(.horizontal, 16).padding(.vertical, 12).m3Surface(M3.surfaceContainer, radius: M3Radius.l)
    }

    @ViewBuilder private var missing: some View {
        let gap = m.missingFromSDK
        if !gap.isEmpty {
            let count = gap.names.count
            HStack(spacing: 12) {
                M3Icon(.download, size: 28).foregroundStyle(M3.onSurfaceVariant)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your projects name \(count) package\(count == 1 ? "" : "s") this SDK does not have")
                        .font(M3Type.titleSmall).foregroundStyle(M3.onSurface)
                    Text(gap.names.joined(separator: ", ")).font(M3Type.mono(11)).foregroundStyle(M3.onSurfaceVariant)
                        .lineLimit(2).textSelection(.enabled).help(gap.names.joined(separator: "\n"))
                    if !gap.unlisted.isEmpty {
                        Text(m.available.isEmpty ? "Load the package list to install them."
                                                 : "Not in the package list: " + gap.unlisted.joined(separator: ", "))
                            .font(M3Type.bodySmall).foregroundStyle(M3.onSurfaceVariant).lineLimit(2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if m.available.isEmpty {
                    M3Button(title: "Load package list", kind: .tonal, compact: true) { m.fetchAvailable() }.disabled(m.busy || m.cliMissing)
                } else if !gap.entries.isEmpty {
                    M3Button(title: "Install \(gap.entries.count == count ? "them" : "\(gap.entries.count) of them")…", kind: .filled, compact: true) { m.installMissing() }
                        .disabled(m.busy || m.cliMissing)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12).m3Surface(M3.surfaceContainer, radius: M3Radius.l)
        }
    }

    private func row(_ r: DiskRow) -> some View {
        let isPackage = r.kind == .package
        let isDevice = r.kind == .device
        let on = selected.contains(r.id)
        return HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { on }, set: { v in if v { selected.insert(r.id) } else { selected.remove(r.id) } })) { Text(r.name) }
                .toggleStyle(M3CheckboxStyle()).labelsHidden().disabled(!selectable(r) || m.busy)
                .accessibilityLabel(r.name)
            M3ShapeBadge(shape: isDevice ? .clover : .flower, size: 40, container: isPackage ? M3.primaryContainer : isDevice ? M3.tertiaryContainer : M3.secondaryContainer) {
                M3Icon(isPackage ? .inventory : isDevice ? .phone : .cleaning, size: 20)
                    .foregroundStyle(isPackage ? M3.onPrimaryContainer : isDevice ? M3.onTertiaryContainer : M3.onSecondaryContainer)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(r.name).font(M3Type.bodyLarge).foregroundStyle(M3.onSurface)
                Text(r.detail).font(M3Type.mono(11)).foregroundStyle(M3.onSurfaceVariant).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(r.kind.rawValue).font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant).frame(width: 100, alignment: .leading)
            HStack(spacing: 6) {
                if r.obsolete { M3StatusChip(text: "obsolete", tone: .warn) }
                if r.unusedByDevices == true { M3StatusChip(text: "no device uses it", tone: .warn) }
                if r.notFoundInProjects == true { M3StatusChip(text: "not found in projects", tone: .error) }
            }.frame(width: 260, alignment: .leading)
            Text(DiskSize.format(r.sizeBytes)).font(M3Type.mono(13)).foregroundStyle(M3.onSurface).frame(width: 90, alignment: .trailing)
        }
        .padding(.horizontal, 8).frame(minHeight: 56)
        .background(RoundedRectangle(cornerRadius: M3Radius.m, style: .continuous).fill(on ? M3.primaryContainer.opacity(0.35) : M3.surfaceContainer))
    }
}
