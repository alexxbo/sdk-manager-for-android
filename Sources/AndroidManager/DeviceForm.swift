import AndroidManagerCore
import SwiftUI

enum DeviceFormKind: Equatable {
    case create
    case copy(AVD)
}

/// The form of a new device or a copy. Submitting it starts the operation directly, as this form is the confirmation,
/// unless a new device needs a license that has not been accepted: that opens the confirm dialog.
struct DeviceForm {
    var kind: DeviceFormKind
    var profiles: [String] = []
    var loadingProfiles = false
    var profilesError: String?
    var profile = ""
    var name = DeviceNameField()
    /// Create was pressed and the app is finding out what the CLI will download and under which licenses.
    var checking = false

    var trimmedName: String { name.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var valid: Bool {
        guard !DeviceNaming.identifier(for: trimmedName).isEmpty else { return false }
        if case .create = kind { return !profile.isEmpty }
        return true
    }
}

struct DeviceFormDialog: View {
    @EnvironmentObject var m: AppModel
    @FocusState private var nameFocused: Bool

    /// SwiftUI can evaluate the body once more after the form is cleared and before the dialog leaves the screen.
    private var form: DeviceForm { m.deviceForm ?? DeviceForm(kind: .create) }
    private var creating: Bool { form.kind == .create }

    var body: some View {
        M3Dialog(symbol: creating ? .add : .contentCopy, title: creating ? "New device" : "Copy \(copySource?.displayName ?? "device")", width: 560) {
            VStack(alignment: .leading, spacing: 12) {
                Group {
                    if creating { profilePicker }
                    M3OutlinedField(label: "Name") {
                        TextField("Device name", text: nameBinding).textFieldStyle(.plain).focused($nameFocused)
                    }
                }.disabled(form.checking)
                Text(note).font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if form.checking {
                        M3CircularProgress(size: 16)
                        Text("Checking downloads and licenses…").font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant)
                    }
                    Spacer()
                    Button("Cancel") { m.cancelDeviceForm() }.keyboardShortcut(.cancelAction).buttonStyle(M3ButtonStyle(kind: .text)).focusEffectDisabled()
                    Button(creating ? "Create" : "Copy") { m.submitDeviceForm() }
                        .keyboardShortcut(.defaultAction).buttonStyle(M3ButtonStyle(kind: .filled)).focusEffectDisabled()
                        .disabled(!form.valid || form.checking)
                }
            }
        }
        .onAppear { nameFocused = true }
        // Selected, so typing replaces the filled name instead of adding to it. TextField(selection:) needs macOS 15.
        // Deferred, because the field shows the new text only after onChange, and that drops an earlier selection.
        .onChange(of: form.name) {
            DispatchQueue.main.async {
                if nameFocused, !form.name.typed { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
            }
        }
    }

    private var copySource: AVD? { if case .copy(let a) = form.kind { return a }; return nil }

    private var nameBinding: Binding<String> {
        Binding(get: { form.name.text }, set: { m.deviceForm?.name.edit($0) })
    }

    private var note: String {
        if let a = copySource {
            return "Copies the whole device folder, about \(DiskSize.format(a.sizeBytes)), including its apps and data. The copy starts with a cold boot, and the original is not changed."
        }
        return "The Android CLI picks the system image for the profile and downloads it, and the emulator package, when they are not installed yet. A download can be a few GB. If it needs a license you have not accepted, you see the license first."
    }

    private var profilePicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Profile").font(M3Type.labelMedium).foregroundStyle(M3.onSurfaceVariant)
            if form.loadingProfiles {
                HStack(spacing: 8) { M3CircularProgress(size: 16); Text("Loading profiles…").font(M3Type.bodyMedium).foregroundStyle(M3.onSurfaceVariant) }
            } else if let e = form.profilesError {
                Text(e).font(M3Type.bodyMedium).foregroundStyle(M3.error)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(form.profiles, id: \.self) { p in
                        let on = p == form.profile
                        Button { m.chooseProfile(p) } label: {
                            HStack(spacing: 8) {
                                M3Icon(p.contains("tablet") || p.contains("desktop") ? .tablet : .phone, size: 18)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(DeviceNaming.profileLabel(p)).font(M3Type.labelLarge)
                                    Text(p).font(M3Type.mono(10)).foregroundStyle(on ? M3.onPrimaryContainer : M3.onSurfaceVariant)
                                }
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(on ? M3.onPrimaryContainer : M3.onSurface)
                            .padding(.horizontal, 12).frame(height: 44)
                            .background(RoundedRectangle(cornerRadius: M3Radius.m).fill(on ? M3.primaryContainer : M3.surfaceContainerHigh))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).focusEffectDisabled()
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }
        }
    }
}
