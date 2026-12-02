import SwiftUI
import VisionKit
import PhotosUI

/// Edit an access point: name, MAC/serial (typed or scanned from the label), mounting.
/// MAC or serial is the key an NMS uses to match this AP to its live device.
struct APEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    @State var ap: AccessPoint
    var photo: UIImage?
    var onSave: (AccessPoint) -> Void
    var onDelete: (() -> Void)? = nil

    @State private var heightText = ""
    @State private var scanTarget: ScanTarget?
    @State private var scanNote: String?
    @State private var capture: PhotoRole?
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickerRole: PhotoRole?

    enum ScanTarget: String, Identifiable { case both, mac, serial; var id: String { rawValue } }
    enum PhotoRole: String, Identifiable { case mount, label; var id: String { rawValue } }

    private var conflicts: [String] {
        guard let p = store.project(projectId) else { return [] }
        return SiteInsights.conflicts(for: ap, in: p)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let photo {
                    Section { Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 180) }
                }
                Section {
                    if LabelScannerView.isAvailable {
                        Button { scanTarget = .both } label: {
                            Label("Scan the AP's label", systemImage: "qrcode.viewfinder")
                        }
                    }
                    if let scanNote { Text(scanNote).font(Theme.caption).foregroundStyle(Theme.textDim) }
                    TextField("Name", text: $ap.name)
                    HStack {
                        TextField("MAC address", text: $ap.mac)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        scanButton(.mac)
                    }
                    HStack {
                        TextField("Serial number", text: $ap.serial)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                        scanButton(.serial)
                    }
                    TextField("Model", text: $ap.model)
                    ForEach(conflicts, id: \.self) { c in
                        Label(c, systemImage: "exclamationmark.triangle.fill").font(Theme.caption).foregroundStyle(Theme.warn)
                    }
                } header: {
                    Text("Identity")
                } footer: {
                    Text("Tap a QR code or barcode on the label to fill in MAC and serial together. The NMS matches this AP to its live device by MAC or serial.")
                }
                APModelSections(ap: $ap, rf: store.project(projectId)?.rfSettings ?? RFSettings())
                Section {
                    photoRow(.mount, file: ap.mountPhotoFile, title: "Mount photo", hint: "The AP as mounted, with its surroundings")
                    photoRow(.label, file: ap.labelPhotoFile, title: "Label photo", hint: "Close-up of the serial and MAC label")
                } header: {
                    Text("Photos")
                }
                Section("Asset") {
                    TextField("Vendor", text: optional(\.vendor))
                    TextField("Asset tag", text: optional(\.assetTag))
                    TextField("IP address", text: optional(\.ipAddress))
                        .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("Status", selection: Binding(get: { ap.status ?? .existing }, set: { ap.status = $0 })) {
                        ForEach(APStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
                Section {
                    Picker("Mounting", selection: $ap.mounting) {
                        ForEach(Mounting.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    HStack {
                        Text("Mount height")
                        Spacer()
                        TextField(DisplayUnits.lengthUnit, text: $heightText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Text(DisplayUnits.lengthUnit)
                    }
                    LabeledContent("Position", value: DisplayUnits.point(ap.position.x, ap.position.y))
                    LabeledContent("Placed by", value: ap.placement == .detected ? "Device detection (LiDAR)" : (ap.placement == .arTap ? "AR tap (LiDAR)" : "Plan tap (approximate)"))
                } header: {
                    Text("Placement")
                } footer: {
                    if ap.placement.isLiDAR {
                        Text("Mount height comes from the LiDAR hit above the scanned floor. Above a false ceiling, tap where the AP is and correct the height.")
                    }
                }
                Section("Notes") {
                    TextField("Notes", text: $ap.notes, axis: .vertical)
                }
                if let onDelete {
                    Section {
                        Button("Delete access point", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                    }
                }
            }
            .themedForm()
            .navigationTitle(ap.name.isEmpty ? "Access point" : ap.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let h = Double(heightText.replacingOccurrences(of: ",", with: ".")) { ap.mountHeightM = DisplayUnits.toMetres(h) }
                        ap.mac = Self.normalizeMAC(ap.mac)
                        onSave(ap)
                        dismiss()
                    }
                }
            }
            .onAppear { heightText = String(format: "%.2f", DisplayUnits.fromMetres(ap.mountHeightM)) }
            .sheet(item: $scanTarget) { target in
                LabelScannerView { text in
                    let parsed = APLabelParser.parse(text)
                    switch target {
                    case .both:
                        var found: [String] = []
                        if let m = parsed.mac { ap.mac = m; found.append("MAC") }
                        if let s = parsed.serial { ap.serial = s; found.append("serial") }
                        scanNote = found.isEmpty ? "No MAC or serial found in “\(text.prefix(60))”. Try the other code on the label, or type it."
                                                 : "Read \(found.joined(separator: " and ")) from the label. Check them before saving."
                    case .mac: ap.mac = parsed.mac ?? Self.extractMAC(text) ?? text
                    case .serial: ap.serial = parsed.serial ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    scanTarget = nil
                }
                .ignoresSafeArea()
            }
            .fullScreenCover(item: $capture) { role in
                CameraPicker { data in
                    if let data { attach(data, role: role) }
                    capture = nil
                }
                .ignoresSafeArea()
            }
            .onChange(of: pickerItem) { _, item in
                guard let item, let role = pickerRole else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { attach(data, role: role) }
                    pickerItem = nil
                }
            }
        }
    }

    private func attach(_ data: Data, role: PhotoRole) {
        guard let name = store.savePhoto(data, projectId: projectId, prefix: "ap_\(ap.id)_\(role.rawValue)") else { return }
        switch role {
        case .mount: ap.mountPhotoFile = name
        case .label: ap.labelPhotoFile = name
        }
        Haptics.success()
    }

    @ViewBuilder
    private func photoRow(_ role: PhotoRole, file: String?, title: String, hint: String) -> some View {
        HStack(spacing: 12) {
            Group {
                if let file, let img = UIImage(contentsOfFile: store.assetURL(projectId: projectId, file: file).path) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: role == .mount ? "camera" : "barcode").foregroundStyle(Theme.textFaint)
                }
            }
            .frame(width: 54, height: 54)
            .background(Theme.surfaceHigh)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(file == nil ? hint : "Saved").font(Theme.caption).foregroundStyle(file == nil ? Theme.textDim : Theme.good)
            }
            Spacer()
            if CameraPicker.isAvailable {
                Button { capture = role } label: { Image(systemName: "camera.fill") }.buttonStyle(.borderless)
            }
            PhotosPicker(selection: Binding(get: { pickerItem }, set: { pickerRole = role; pickerItem = $0 }), matching: .images) {
                Image(systemName: "photo.on.rectangle")
            }
            .buttonStyle(.borderless)
        }
    }

    private func optional(_ key: WritableKeyPath<AccessPoint, String?>) -> Binding<String> {
        Binding(get: { ap[keyPath: key] ?? "" }, set: { ap[keyPath: key] = $0.isEmpty ? nil : $0 })
    }

    @ViewBuilder
    private func scanButton(_ target: ScanTarget) -> some View {
        if LabelScannerView.isAvailable {
            Button { scanTarget = target } label: { Image(systemName: "barcode.viewfinder") }
                .buttonStyle(.borderless)
        }
    }

    /// Finds a MAC address in scanned text ("AA:BB:CC:DD:EE:FF", "AABB.CCDD.EEFF", "AABBCCDDEEFF").
    static func extractMAC(_ text: String) -> String? {
        if let m = APLabelParser.mac(in: text) { return m }
        let hex = text.uppercased().filter { $0.isHexDigit }
        let candidates = text.uppercased().components(separatedBy: CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: ":-.")))
        for c in candidates {
            let h = c.filter { $0.isHexDigit }
            if h.count == 12 { return normalizeMAC(h) }
        }
        return hex.count == 12 ? normalizeMAC(hex) : nil
    }

    static func normalizeMAC(_ s: String) -> String {
        let h = s.lowercased().filter { $0.isHexDigit }
        guard h.count == 12 else { return s.trimmingCharacters(in: .whitespaces) }
        var out: [String] = []
        var i = h.startIndex
        while i < h.endIndex {
            let j = h.index(i, offsetBy: 2)
            out.append(String(h[i..<j]))
            i = j
        }
        return out.joined(separator: ":")
    }
}

/// The system camera for one still photo (JPEG data, or nil if cancelled).
struct CameraPicker: UIViewControllerRepresentable {
    var onDone: (Data?) -> Void

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let vc = UIImagePickerController()
        vc.sourceType = .camera
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (Data?) -> Void
        init(onDone: @escaping (Data?) -> Void) { self.onDone = onDone }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let image = info[.originalImage] as? UIImage
            onDone(image.flatMap { PhotoSizing.jpeg($0) })
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onDone(nil) }
    }
}

/// Live barcode/QR/text scanner (VisionKit DataScanner) for AP labels.
struct LabelScannerView: UIViewControllerRepresentable {
    var onResult: (String) -> Void

    static var isAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(), .text()],
            qualityLevel: .accurate,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        // Start once the view is on screen; starting earlier can fail silently.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { try? vc.startScanning() }
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onResult: onResult) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onResult: (String) -> Void
        init(onResult: @escaping (String) -> Void) { self.onResult = onResult }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            switch item {
            case .barcode(let b):
                if let s = b.payloadStringValue { dataScanner.stopScanning(); onResult(s) }
            case .text(let t):
                dataScanner.stopScanning(); onResult(t.transcript)
            @unknown default:
                break
            }
        }
    }
}

#Preview("Access point") {
    APEditorView(projectId: "demo", ap: AccessPoint(id: "ap1", name: "AP-L0-01", mac: "02:00:00:00:00:01", position: Vec2(5, 6),
                                 mountHeightM: 2.7, mounting: .ceiling, placement: .planTap),
                 photo: nil, onSave: { _ in })
        .environmentObject(ProjectStore.preview)
        .appColorScheme()
}
