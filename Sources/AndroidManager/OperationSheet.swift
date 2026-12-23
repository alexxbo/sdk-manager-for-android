import AndroidManagerCore
import SwiftUI

/// The confirm, running and finished dialog. Return runs the default button and Escape cancels, as the sheet did.
/// Escape does nothing while a run is going: the sheet blocked it too, so a stray key never stops an install.
struct OperationDialog: View {
    @EnvironmentObject var m: AppModel
    let op: Operation

    var body: some View {
        M3Dialog(symbol: heroSymbol, tone: heroTone, title: op.title, width: 640) {
            switch m.phase {
            case .confirm: confirm
            case .running: running
            case .finished(let msg, let ok): finished(msg, ok)
            }
        }
    }

    private var heroSymbol: M3Symbol {
        switch m.phase {
        case .finished(_, let ok): return ok ? .checkCircle : .warning
        default:
            if op.danger { return .warning }
            switch op.verb {
            case "Start": return .play
            case "Stop": return .stop
            case "Delete snapshot": return .deleteSweep
            case "Create device", "Accept and create": return .add
            case "Copy device": return .contentCopy
            case "Update", "Update and restart": return .upgrade
            default: return .download
            }
        }
    }

    private var heroTone: M3Tone {
        switch m.phase {
        case .finished(_, let ok): return ok ? .ok : .error
        default: return op.danger ? .error : .primary
        }
    }

    private var confirm: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !op.items.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(op.items) { i in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(i.name).font(M3Type.bodyLarge).foregroundStyle(M3.onSurface).lineLimit(1)
                                    Text(i.detail).font(M3Type.mono(11)).foregroundStyle(M3.onSurfaceVariant).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                Text(i.size.map { DiskSize.format($0) } ?? "size unknown").font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant)
                            }
                            .padding(.vertical, 8)
                            Rectangle().fill(M3.outlineVariant).frame(height: 1)
                        }
                    }
                    // Room for an always-visible scroll bar, which would otherwise cover the sizes.
                    .padding(.trailing, op.items.count > (op.licenses.isEmpty ? 5 : 3) ? 16 : 0)
                }
                // Licenses take the room a long list would, so the buttons stay inside the smallest window.
                .frame(height: min(op.licenses.isEmpty ? 260 : 160, CGFloat(op.items.count) * 52 + 4))
                let known = op.items.compactMap(\.size).reduce(0, +)
                if known > 0 { Text("Total: \(DiskSize.format(known))").font(M3Type.titleSmall).foregroundStyle(M3.onSurface) }
            }
            if !op.licenses.isEmpty { LicenseList(licenses: op.licenses, verb: op.verb) }
            if let n = op.note { Text(n).font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant).fixedSize(horizontal: false, vertical: true) }
            if let o = op.option { Toggle(o.label, isOn: $m.optionOn).toggleStyle(M3SwitchStyle()) }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { m.closeOperation() }.keyboardShortcut(.cancelAction).buttonStyle(M3ButtonStyle(kind: .text)).focusEffectDisabled()
                Button(op.verb, role: op.danger ? .destructive : nil) { if !pressedByKeyRepeat { m.run() } }
                    .keyboardShortcut(.defaultAction).buttonStyle(M3ButtonStyle(kind: .filled)).focusEffectDisabled()
            }
        }
    }

    /// A Return still held down from the step before repeats into the default button that replaces it: it would accept a
    /// license unread, or close a result unread.
    private var pressedByKeyRepeat: Bool {
        // isARepeat raises an exception on an event that is not a key event.
        guard let e = NSApp.currentEvent, e.type == .keyDown else { return false }
        return e.isARepeat
    }

    private var running: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) { M3CircularProgress(size: 20); Text("Running…").font(M3Type.bodyLarge).foregroundStyle(M3.onSurface) }
            M3WaveProgress()
            LogView()
            if op.cancellable { HStack { Spacer(); M3Button(title: "Cancel", kind: .text) { m.cancelRun() } } }
        }
    }

    private func finished(_ msg: String, _ ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(msg).font(M3Type.bodyLarge).foregroundStyle(ok ? M3.ok : M3.error).fixedSize(horizontal: false, vertical: true)
            if !m.log.isEmpty { LogView() }
            HStack {
                Spacer()
                Button("Close") { if !pressedByKeyRepeat { m.closeOperation() } }.keyboardShortcut(.defaultAction).buttonStyle(M3ButtonStyle(kind: .filled)).focusEffectDisabled()
                Button("Dismiss") { m.closeOperation() }.keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }
}

struct LicenseList: View {
    let licenses: [SDKLicense]
    let verb: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(licenses.count == 1 ? "You have not accepted this license yet. \(verb) accepts it."
                                     : "You have not accepted these \(licenses.count) licenses yet. \(verb) accepts them.")
                .font(M3Type.titleSmall).foregroundStyle(M3.onSurface).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(licenses) { l in
                        Text(l.id).font(M3Type.mono(13)).foregroundStyle(M3.primary).accessibilityAddTraits(.isHeader)
                        if l.installedOnly {
                            Text("Needed by a package that is already in the SDK. The Android CLI accepts it in the same run.")
                                .font(M3Type.bodySmall).foregroundStyle(M3.onSurfaceVariant).fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(Array(l.text.split(separator: "\n").enumerated()), id: \.offset) { _, p in
                            Text(String(p)).font(M3Type.bodySmall).foregroundStyle(M3.onSurface)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 168)
            .background(RoundedRectangle(cornerRadius: M3Radius.s).fill(M3.surfaceContainerLowest))
        }
    }
}

struct LogView: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(m.log.enumerated()), id: \.offset) { i, l in
                        Text(l).font(M3Type.mono(11)).foregroundStyle(M3.onSurface).frame(maxWidth: .infinity, alignment: .leading).id(i)
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 200)
            .background(RoundedRectangle(cornerRadius: M3Radius.s).fill(M3.surfaceContainerLowest))
            .onChange(of: m.log.count) { _, c in proxy.scrollTo(c - 1) }
        }
    }
}
