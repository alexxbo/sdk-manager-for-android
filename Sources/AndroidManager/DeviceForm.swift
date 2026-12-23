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
    /// The open tab. It can be empty: the desktop tab is, when the CLI offers no desktop profile.
    var family = DeviceModel.Family.phone
    var device: DeviceModel?
    var desktops: [DeviceModel] = []
    var loadingDesktops = false
    var desktopError: String?
    /// The image the person picked; the default applies while it is nil or the device does not take it.
    var imageChoice: String?
    var loadingImages = false
    var pickingImage = false
    var name = DeviceNameField()
    /// Create was pressed and the app is finding out what will be downloaded and under which licenses.
    var checking = false

    var trimmedName: String { name.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func devices(in family: DeviceModel.Family) -> [DeviceModel] {
        family == .desktop ? desktops : DeviceModel.table.filter { $0.family == family }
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
                    if creating {
                        familyTabs
                        devicePicker
                        imageField
                    }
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
                        .disabled(!m.canSubmitDeviceForm || form.checking)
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
        if form.family == .desktop, form.loadingDesktops { return "Loading the desktop profiles…" }
        if form.loadingImages { return "Loading the package list…" }
        guard let device = form.device else { return "" }
        if device.family == .desktop {
            return "The Android CLI picks the system image and downloads it, and the emulator package, when they are not installed yet. A download can be a few GB. If it needs a license you have not accepted, you see the license first."
        }
        guard let image = m.deviceImage else {
            return "No system image for \(device.name) is installed or listed. It needs API \(device.minimumAPI) or newer. Refresh the list on the SDK Platforms tab."
        }
        guard let missing = DeviceActions.missingPackages(image: image, installed: m.installed, available: m.available) else {
            return "The package list does not offer everything this device needs. Refresh the list on the SDK Platforms tab."
        }
        let frame = device.skin != nil && DeviceActions(env: m.env).frame(for: device) == nil ? "the \(device.name) frame from android.googlesource.com" : nil
        if missing.isEmpty {
            guard let frame else { return "Nothing to download: this system image is installed." }
            return "This system image is installed. Create downloads only \(frame)."
        }
        let names = missing.map { $0.path == image.path ? "this system image" : $0.path == "emulator" ? "the emulator" : $0.path } + [frame].compactMap { $0 }
        return "Create first downloads \(names.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))). A download can be a few GB. If it needs a license you have not accepted, you see the license first."
    }

    private var familyTabs: some View {
        M3ButtonGroup(options: DeviceModel.Family.allCases, selection: Binding(get: { form.family }, set: { m.chooseFamily($0) })) { family in
            let count = form.devices(in: family).count
            return count == 0 ? family.title : "\(family.title) \(count)"
        }
    }

    private var devicePicker: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(form.devices(in: form.family)) { tile($0) }
            }
        }
        // Shrinks with the window, so the buttons stay on screen at its smallest size.
        .frame(minHeight: 110, maxHeight: 278)
        // Each tab starts at its top.
        .id(form.family)
    }

    private func tile(_ d: DeviceModel) -> some View {
        let on = d.id == form.device?.id
        return Button { m.chooseDevice(d) } label: {
            HStack(spacing: 8) {
                DeviceOutline(device: d).frame(width: 46, height: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text(d.name).font(M3Type.labelLarge).lineLimit(1)
                    if d.width > 0 {
                        Text(d.screenLabel).font(M3Type.mono(11)).foregroundStyle(on ? M3.onPrimaryContainer : M3.onSurfaceVariant).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? M3.onPrimaryContainer : M3.onSurface)
            .padding(.horizontal, 10).frame(height: 50)
            .background(RoundedRectangle(cornerRadius: M3Radius.m).fill(on ? M3.primaryContainer : M3.surfaceContainer))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var imageField: some View {
        if form.family == .desktop {
            M3OutlinedField(label: "System image") {
                Text("Chosen by the Android CLI").foregroundStyle(M3.onSurfaceVariant).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let e = form.desktopError { Text(e).font(M3Type.bodyMedium).foregroundStyle(M3.error) }
        } else {
            let options = m.systemImages
            M3OutlinedField(label: "System image") {
                Button { m.deviceForm?.pickingImage = true } label: {
                    HStack(spacing: 8) {
                        Text(m.deviceImage.map(imageTitle) ?? (form.loadingImages ? "Loading…" : "None"))
                        Spacer(minLength: 0)
                        M3Icon(.expandMore, size: 20)
                    }
                    .frame(height: 46).contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusEffectDisabled().disabled(options.isEmpty)
                .accessibilityLabel("System image: \(m.deviceImage.map(imageTitle) ?? "none")")
                .popover(isPresented: Binding(get: { form.pickingImage }, set: { m.deviceForm?.pickingImage = $0 }), arrowEdge: .bottom) {
                    imageList(options)
                }
            }
        }
    }

    private func imageTitle(_ image: SystemImage) -> String { image.installed ? image.label + " · Installed" : image.label }

    private func imageList(_ options: [SystemImage]) -> some View {
        let chosen = m.deviceImage?.path
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(options) { image in
                    Button {
                        m.deviceForm?.imageChoice = image.path
                        m.deviceForm?.pickingImage = false
                    } label: {
                        HStack(spacing: 8) {
                            Group { if image.path == chosen { M3Icon(.check, size: 18) } else { Color.clear } }.frame(width: 18, height: 18)
                            Text(imageTitle(image)).font(M3Type.bodyMedium)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(M3.onSurface)
                        .padding(.horizontal, 12).frame(height: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(image.path == chosen ? .isSelected : [])
                }
            }.padding(.vertical, 8)
        }
        .frame(width: 440, height: min(CGFloat(options.count) * 36 + 16, 268))
        .background(M3.surfaceContainer)
    }
}

/// The screen's outline. Phones, tablets and foldables share one scale, so their sizes can be compared.
private struct DeviceOutline: View {
    let device: DeviceModel

    var body: some View {
        Canvas { context, size in
            let desktop = device.family == .desktop
            let diagonal = device.diagonal > 0 ? device.diagonal : 14
            let pixels = device.width > 0 ? CGSize(width: device.width, height: device.height) : CGSize(width: 16, height: 9)
            // Points for each inch; a monitor at the same scale would not fit.
            let scale = (desktop ? 2.4 : 4.5) * diagonal / hypot(pixels.width, pixels.height)
            let w = pixels.width * scale, h = pixels.height * scale
            let screen = CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2 - (desktop ? 1 : 0), width: w, height: h)
            let ink = GraphicsContext.Shading.foreground
            context.stroke(Path(roundedRect: screen, cornerRadius: desktop ? 1.5 : 3), with: ink, lineWidth: 1.5)
            if desktop {
                context.stroke(Path { $0.move(to: CGPoint(x: screen.minX - 3, y: screen.maxY + 2)); $0.addLine(to: CGPoint(x: screen.maxX + 3, y: screen.maxY + 2)) }, with: ink, lineWidth: 1.5)
            }
            if device.family == .foldable {
                context.stroke(Path { $0.move(to: CGPoint(x: screen.midX, y: screen.minY)); $0.addLine(to: CGPoint(x: screen.midX, y: screen.maxY)) },
                               with: ink, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
        }
        .accessibilityHidden(true)
    }
}
