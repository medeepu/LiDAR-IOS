import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

// AP evidence for remote identification and printable marker labels.
//
// Efficiency: the QR code is generated once per shown marker (a few ms) and the label PDF only
// when the surveyor asks for it. Images load from the site folder like other photos.

enum MarkerQR {
    /// A crisp QR code for the marker, `side` points square.
    static func image(for id: String, side: CGFloat = 160) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(MarkerID.qrPayload(id).utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let scale = max(1, (side * 3) / out.extent.width)
        let big = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(big, from: big.extent) else { return nil }
        return UIImage(cgImage: cg, scale: 3, orientation: .up)
    }
}

enum MarkerLabels {
    /// A4 sheet of labels, 3 across and 7 down: QR code, marker ID, AP name and floor.
    static func pdf(_ items: [(ap: AccessPoint, floor: String)], site: String) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let cols = 3, rows = 7
        let margin: CGFloat = 28
        let w = (page.width - 2 * margin) / CGFloat(cols), h = (page.height - 2 * margin) / CGFloat(rows)
        let r = UIGraphicsPDFRenderer(bounds: page)
        return r.pdfData { ctx in
            for (n, item) in items.enumerated() {
                if n % (cols * rows) == 0 { ctx.beginPage() }
                let k = n % (cols * rows)
                let cell = CGRect(x: margin + CGFloat(k % cols) * w, y: margin + CGFloat(k / cols) * h, width: w, height: h).insetBy(dx: 6, dy: 6)
                UIColor.lightGray.setStroke()
                UIBezierPath(roundedRect: cell, cornerRadius: 6).stroke()
                guard let id = item.ap.markerId else { continue }
                let qrSide = min(cell.height - 12, 78)
                MarkerQR.image(for: id, side: qrSide)?.draw(in: CGRect(x: cell.minX + 6, y: cell.minY + 6, width: qrSide, height: qrSide))
                let tx = cell.minX + qrSide + 14
                let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
                func draw(_ s: String, _ y: CGFloat, _ font: UIFont, _ color: UIColor = .black) {
                    (s as NSString).draw(in: CGRect(x: tx, y: cell.minY + y, width: cell.maxX - tx - 6, height: font.lineHeight + 2),
                                         withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
                }
                draw(id, 10, .monospacedSystemFont(ofSize: 11, weight: .bold))
                draw(item.ap.name, 28, .systemFont(ofSize: 10, weight: .semibold))
                draw(item.floor, 43, .systemFont(ofSize: 9), .darkGray)
                draw(site, 56, .systemFont(ofSize: 8), .gray)
            }
        }
    }

    /// Writes the sheet to a temporary file for the share sheet.
    static func file(_ items: [(ap: AccessPoint, floor: String)], site: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AP marker labels.pdf")
        do { try pdf(items, site: site).write(to: url, options: .atomic); return url } catch { return nil }
    }
}

extension ProjectStore {
    /// Gives every AP on the floor without a marker a new one (planner suggestions excluded). Returns how many were added.
    @discardableResult
    func assignMarkers(projectId: String, floorId: String, only apId: String? = nil) -> Int {
        guard let p = project(projectId) else { return 0 }
        var taken = Set(p.floors.flatMap { $0.accessPoints.compactMap { $0.markerId } })
        var added = 0
        updateFloor(projectId: projectId, floorId: floorId) { f in
            for i in f.accessPoints.indices where f.accessPoints[i].markerId == nil
                && (apId == nil ? f.accessPoints[i].planId == nil : f.accessPoints[i].id == apId) {
                let id = MarkerID.make(existing: taken)
                taken.insert(id)
                f.accessPoints[i].markerId = id
                added += 1
            }
        }
        return added
    }
}

struct IdentifiedURL: Identifiable { let url: URL; var id: String { url.path } }

/// The AP's printed marker: QR code, ID, and a label to print.
struct APMarkerCard: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    let ap: AccessPoint
    @State private var share: IdentifiedURL?

    var body: some View {
        DetailCard(title: "Marker label") {
            if let id = ap.markerId {
                HStack(alignment: .center, spacing: 16) {
                    if let img = MarkerQR.image(for: id, side: 96) {
                        Image(uiImage: img).interpolation(.none).resizable().frame(width: 96, height: 96)
                            .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(.white))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(id).font(.system(size: 17, weight: .bold, design: .monospaced)).foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                        Text("Stick the printed label on or next to the AP. A scan that reads it matches this AP wherever it is, and OpManager can match the ID to the monitored device.")
                            .font(Theme.caption).foregroundStyle(Theme.textDim).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button {
                    let floor = store.project(projectId)?.floors.first { $0.id == floorId }
                    share = MarkerLabels.file([(ap, floor?.name ?? "")], site: store.project(projectId)?.name ?? "").map(IdentifiedURL.init)
                } label: { Label("Print label", systemImage: "printer") }
                .buttonStyle(GhostButtonStyle())
            } else {
                Text("No marker yet. A printed QR label gives this AP an ID that survives re-scans and can be matched in OpManager without a site visit.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                Button {
                    Haptics.success()
                    store.assignMarkers(projectId: projectId, floorId: floorId, only: ap.id)
                } label: { Label("Create marker", systemImage: "qrcode") }
                .buttonStyle(GhostButtonStyle())
            }
        }
        .sheet(item: $share) { s in ShareSheet(items: [s.url]) }
    }
}

/// What device detection saw for this AP.
struct APEvidenceCard: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let ap: AccessPoint

    var body: some View {
        if let e = ap.evidence {
            DetailCard(title: "Detection evidence", trailing: "\(Int((e.confidence * 100).rounded()))% confident") {
                HStack(alignment: .top, spacing: 12) {
                    ForEach([e.cropFile, e.photoFile].compactMap { $0 }, id: \.self) { f in
                        if let img = UIImage(contentsOfFile: store.assetURL(projectId: projectId, file: f).path) {
                            Image(uiImage: img).resizable().scaledToFill()
                                .frame(width: f == e.cropFile ? 120 : 90, height: f == e.cropFile ? 120 : 90).clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                ValueRow(label: "Sightings", value: "\(e.observations)" + (e.sightings.map { " (\($0.count) kept)" } ?? ""))
                ValueRow(label: "Found by", value: e.sources.map { $0.label }.joined(separator: ", "))
                if let r = e.positionUncertaintyM { ValueRow(label: "Position within", value: r.metres) }
                if let h = e.heightUncertaintyM { ValueRow(label: "Height ±", value: h.metres) }
                if let m = e.mountingGuess {
                    ValueRow(label: "Looks mounted", value: m.label + (e.facingDeg.map { String(format: ", facing %.0f°", $0) } ?? ""))
                }
                if let ranges = e.sightings?.compactMap({ $0.rangeM }), let lo = ranges.min(), let hi = ranges.max() {
                    ValueRow(label: "Seen from", value: lo == hi ? lo.metres : "\(lo.metres) to \(hi.metres)")
                }
                if let t = e.labelText, !t.isEmpty {
                    Text("Label: " + t).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                }
                if let d = e.detectedAt {
                    Text("Detected \(d.formatted(date: .abbreviated, time: .shortened))").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                }
            }
        }
    }
}

/// Toolbar button: marker labels for every AP on the floor (creating the missing markers).
struct PrintMarkerLabelsButton: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    @State private var share: IdentifiedURL?

    var body: some View {
        Button {
            store.assignMarkers(projectId: projectId, floorId: floorId)
            guard let p = store.project(projectId), let f = p.floors.first(where: { $0.id == floorId }) else { return }
            let items = f.accessPoints.filter { $0.planId == nil }.map { (ap: $0, floor: f.name) }
            share = MarkerLabels.file(items, site: p.name).map(IdentifiedURL.init)
        } label: { Label("Print marker labels", systemImage: "qrcode") }
        .disabled(store.project(projectId)?.floors.first { $0.id == floorId }?.accessPoints.isEmpty ?? true)
        .sheet(item: $share) { s in ShareSheet(items: [s.url]) }
    }
}
