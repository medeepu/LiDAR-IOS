import SwiftUI
import VisionKit

/// Edit an access point: name, MAC/serial (typed or scanned from the label), mounting.
/// MAC or serial is the key an NMS uses to match this AP to its live device.
struct APEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State var ap: AccessPoint
    var photo: UIImage?
    var onSave: (AccessPoint) -> Void
    var onDelete: (() -> Void)? = nil

    @State private var heightText = ""
    @State private var scanTarget: ScanTarget?

    enum ScanTarget: String, Identifiable { case mac, serial; var id: String { rawValue } }

    var body: some View {
        NavigationStack {
            Form {
                if let photo {
                    Section { Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 180) }
                }
                Section("Identity") {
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
                }
                Section("Asset") {
                    TextField("Vendor", text: optional(\.vendor))
                    TextField("Asset tag", text: optional(\.assetTag))
                    TextField("IP address", text: optional(\.ipAddress))
                        .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Channels (e.g. 1 / 36 / 37)", text: optional(\.channels))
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
                        TextField("m", text: $heightText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Text("m")
                    }
                    LabeledContent("Position", value: String(format: "x %.2f, y %.2f m", ap.position.x, ap.position.y))
                    LabeledContent("Placed by", value: ap.placement == .arTap ? "AR tap (LiDAR)" : "Plan tap (approximate)")
                } header: {
                    Text("Placement")
                } footer: {
                    if ap.placement == .arTap {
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
                        if let h = Double(heightText.replacingOccurrences(of: ",", with: ".")) { ap.mountHeightM = h }
                        ap.mac = Self.normalizeMAC(ap.mac)
                        onSave(ap)
                        dismiss()
                    }
                }
            }
            .onAppear { heightText = String(format: "%.2f", ap.mountHeightM) }
            .sheet(item: $scanTarget) { target in
                LabelScannerView { text in
                    switch target {
                    case .mac: ap.mac = Self.extractMAC(text) ?? text
                    case .serial: ap.serial = text
                    }
                    scanTarget = nil
                }
                .ignoresSafeArea()
            }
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
    APEditorView(ap: AccessPoint(id: "ap1", name: "AP-L0-01", mac: "02:00:00:00:00:01", position: Vec2(5, 6),
                                 mountHeightM: 2.7, mounting: .ceiling, placement: .planTap),
                 photo: nil, onSave: { _ in })
        .preferredColorScheme(.dark)
}
