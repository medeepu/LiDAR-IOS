import SwiftUI

// MARK: Access points

struct APListView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", noID = "No MAC/serial", noModel = "No model", plan = "Plan-placed", planned = "Planned", toInstall = "To install", existing = "Existing"
        var id: String { rawValue }
    }
    @State private var query = ""
    @State private var filter: Filter = .all

    var body: some View {
        if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }) {
            let m = FloorMeasurements(floor: floor, library: project.materials)
            let aps = floor.accessPoints.filter { a in
                switch filter {
                case .all: break
                case .noID: if !(a.mac.isEmpty && a.serial.isEmpty) { return false }
                case .plan: if a.placement != .planTap { return false }
                case .planned: if a.status != .planned { return false }
                case .toInstall: if a.status != .toInstall { return false }
                case .noModel: if a.catalogId != nil { return false }
                case .existing: if (a.status ?? .existing) != .existing { return false }
                }
                guard !query.isEmpty else { return true }
                return [a.name, a.mac, a.serial, a.model, a.vendor ?? "", a.assetTag ?? "", a.ipAddress ?? ""]
                    .joined(separator: " ").localizedCaseInsensitiveContains(query)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SearchField(text: $query, prompt: "Search name, MAC, serial, asset tag, IP")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(Filter.allCases) { f in FilterChip(text: f.rawValue, selected: filter == f) { filter = f } } }
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(aps.enumerated()), id: \.element.id) { i, a in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            NavigationLink(value: APRoute(projectId: projectId, floorId: floorId, apId: a.id)) {
                                apRow(a, m.aps[a.id], floor)
                            }
                            .buttonStyle(TactileStyle(scale: 0.98))
                        }
                    }
                    .softSurface(padding: 6)
                    if floor.accessPoints.isEmpty {
                        Text("No APs yet. Place them in AR (most precise) or by tapping the plan.").font(Theme.caption).foregroundStyle(Theme.textFaint)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Access points")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .primaryAction) { PrintMarkerLabelsButton(projectId: projectId, floorId: floorId) } }
        }
    }

    private func apRow(_ a: AccessPoint, _ x: APMetrics?, _ f: Floor) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Theme.ap.opacity(0.14)).frame(width: 38, height: 38)
                Image(systemName: "wifi.router.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ap)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(a.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                    if let s = a.status, s != .existing { Chip(text: s.label.uppercased(), color: Theme.accent) }
                }
                Text([a.mac.isEmpty ? "No MAC" : a.mac, a.model, x?.roomId.flatMap { id in f.rooms.first { $0.id == id }?.name } ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Theme.caption).foregroundStyle(a.mac.isEmpty && a.serial.isEmpty ? Theme.warn : Theme.textDim)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(a.mountHeightM.metres).font(Theme.mono).foregroundStyle(Theme.text)
                Text(a.placement.isLiDAR ? "LiDAR" : "plan").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textFaint)
            }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(12)
        .contentShape(Rectangle())
    }
}

struct APDetailView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    let apId: String
    @State private var editing: AccessPoint?

    var body: some View {
        if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }),
           let ap = floor.accessPoints.first(where: { $0.id == apId }) {
            let x = FloorMeasurements(floor: floor, library: project.materials).aps[ap.id]
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DetailCard(title: "Identity") {
                        ValueRow(label: "Name", value: ap.name)
                        ValueRow(label: "MAC", value: ap.mac.isEmpty ? "Missing" : ap.mac, valueColor: ap.mac.isEmpty ? Theme.warn : Theme.text)
                        ValueRow(label: "Serial", value: ap.serial.isEmpty ? "–" : ap.serial)
                        ValueRow(label: "Vendor / model", value: [ap.vendor ?? "", ap.model].filter { !$0.isEmpty }.joined(separator: " ").ifEmpty("–"))
                        ValueRow(label: "Asset tag", value: ap.assetTag ?? "–")
                        ValueRow(label: "IP address", value: ap.ipAddress ?? "–")
                        ValueRow(label: "Channels", value: ap.channels ?? "–")
                        ValueRow(label: "Status", value: (ap.status ?? .existing).label)
                        ValueRow(label: "Mount photo", value: ap.mountPhotoFile == nil ? "Missing" : "Saved",
                                 valueColor: ap.mountPhotoFile == nil ? Theme.warn : Theme.good)
                        ForEach(SiteInsights.conflicts(for: ap, in: project), id: \.self) { c in
                            Label(c, systemImage: "exclamationmark.triangle.fill").font(Theme.caption).foregroundStyle(Theme.warn)
                        }
                        Button { editing = ap } label: { Label("Edit access point", systemImage: "pencil") }
                            .buttonStyle(GhostButtonStyle())
                    }
                    APRFCard(project: project, floor: floor, ap: ap)
                    APEvidenceCard(projectId: projectId, ap: ap)
                    APMarkerCard(projectId: projectId, floorId: floorId, ap: ap)
                    if let x {
                        DetailCard(title: "Placement") {
                            MeasureRow(label: "Mount height", measure: x.mountHeight)
                            if let c = x.ceilingClearance { MeasureRow(label: "Below ceiling", measure: c) }
                            ValueRow(label: "Mounting", value: ap.mounting.label)
                            ValueRow(label: "Room", value: x.roomId.flatMap { id in floor.rooms.first { $0.id == id }?.name } ?? "Outside any room")
                            ValueRow(label: "Position", value: DisplayUnits.point(ap.position.x, ap.position.y))
                            if let d = x.nearestWallDistance {
                                MeasureRow(label: "Nearest wall (\(x.nearestWallId ?? ""))", measure: d)
                            }
                        }
                        DetailCard(title: "Where the numbers come from") {
                            let pos = Uncertainty.apPosition(ap)
                            let h = Uncertainty.apHeight(ap)
                            ValueRow(label: "Position", value: "\(pos.basis.label) · within \((pos.range?.high ?? 0).metres)",
                                     valueColor: pos.basis == .measured ? Theme.text : Theme.warn)
                            Text(pos.source).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                            ValueRow(label: "Height", value: h.range.map { "\(h.basis.label) · \($0.low.metres) to \($0.high.metres)" } ?? h.basis.label,
                                     valueColor: h.basis == .measured ? Theme.text : Theme.warn)
                            Text(h.source).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                        }
                        if let id = x.nearestAPId, let other = floor.accessPoints.first(where: { $0.id == id }) {
                            DetailCard(title: "Nearest AP") {
                                ValueRow(label: "AP", value: other.name)
                                if let d = x.nearestAPDistance { MeasureRow(label: "Distance", measure: d) }
                                ValueRow(label: "Walls between", value: "\(x.wallsToNearestAP ?? 0)")
                                if let loss = x.lossToNearestAP { BandBars(values: loss, maxDb: 40) }
                            }
                        }
                    }
                    NotesCard(text: ap.notes) { v in store.updateAP(projectId, floorId, apId) { $0.notes = v } }
                    PhotosCard(projectId: projectId, files: ap.allPhotos, prefix: "ap_\(ap.id)",
                               onAdd: { f in store.updateAP(projectId, floorId, apId) { $0.photoFiles = ($0.photoFiles ?? []) + [f] } },
                               onDelete: { f in store.updateAP(projectId, floorId, apId) { a in
                                   if a.photoFile == f { a.photoFile = nil }
                                   if a.mountPhotoFile == f { a.mountPhotoFile = nil }
                                   if a.labelPhotoFile == f { a.labelPhotoFile = nil }
                                   a.photoFiles?.removeAll { $0 == f }
                               } })
                    AuditHistoryCard(entries: (project.audit ?? []).filter { $0.floorId == floorId && $0.objectType == "ap" && $0.objectId == apId })
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 8)
            }
            .themedBackground()
            .navigationTitle(ap.name)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editing) { a in
                APEditorView(projectId: projectId, ap: a, photo: nil, onSave: { saved in
                    store.updateAP(projectId, floorId, apId) { $0 = saved }
                }, onDelete: {
                    store.updateFloor(projectId: projectId, floorId: floorId) { f in f.accessPoints.removeAll { $0.id == apId } }
                })
            }
        } else {
            Text("Access point not found").foregroundStyle(Theme.textDim)
        }
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

// MARK: Floor measurements dashboard

struct FloorMeasurementsView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String

    var body: some View {
        if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }) {
            let m = FloorMeasurements(floor: floor, library: project.materials)
            let s = m.summary!
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DetailCard(title: "Area and shape") {
                        MeasureRow(label: "Gross floor area", measure: s.grossArea)
                        MeasureRow(label: "Net room area", measure: s.netRoomArea)
                        MeasureRow(label: "Outline perimeter", measure: s.outlinePerimeter, showSource: false)
                        MeasureRow(label: "Footprint length", measure: s.footprintLength)
                        MeasureRow(label: "Footprint width", measure: s.footprintWidth, showSource: false)
                        MeasureRow(label: "Average ceiling height", measure: s.averageCeilingHeight)
                        MeasureRow(label: "Volume", measure: s.volume)
                    }
                    DetailCard(title: "Walls and openings") {
                        MeasureRow(label: "Wall length", measure: s.wallLength, showSource: false)
                        MeasureRow(label: "Exterior walls", measure: s.exteriorWallLength)
                        MeasureRow(label: "Interior walls", measure: s.interiorWallLength, showSource: false)
                        MeasureRow(label: "Net wall area", measure: s.wallArea)
                        ValueRow(label: "Doors / windows / openings", value: "\(s.doorCount) / \(s.windowCount) / \(s.openingCount)")
                        MeasureRow(label: "Window area", measure: s.windowArea, showSource: false)
                        MeasureRow(label: "Glazing ratio", measure: s.glazingRatio)
                    }
                    DetailCard(title: "Wall area by material") {
                        let total = max(1e-9, s.wallAreaByMaterial.reduce(0) { $0 + $1.areaM2 })
                        ForEach(Array(s.wallAreaByMaterial.enumerated()), id: \.offset) { _, e in
                            let mat = project.materials.material(e.materialId)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Swatch(hex: mat.colorHex)
                                    Text(mat.name).font(Theme.body).foregroundStyle(Theme.text)
                                    Spacer()
                                    Text(DisplayUnits.area(e.areaM2)).font(Theme.mono).foregroundStyle(Theme.textDim)
                                }
                                Meter(fraction: e.areaM2 / total, tint: Color(hex: mat.colorHex), height: 4)
                            }
                        }
                    }
                    DetailCard(title: "Wi-Fi planning") {
                        ValueRow(label: "Access points", value: "\(s.apCount)")
                        if let a = s.areaPerAP { MeasureRow(label: "Area per AP", measure: a) }
                        MeasureRow(label: "Thickness measured", measure: s.thicknessMeasuredShare, showSource: false)
                        MeasureRow(label: "Materials confirmed", measure: s.materialConfirmedShare, showSource: false)
                        MeasureRow(label: "Mean thickness confidence", measure: s.averageThicknessConfidence, showSource: false)
                    }
                    dimensions(floor)
                    if let st = floor.scanStats {
                        DetailCard(title: "Scan session") {
                            ValueRow(label: "Rooms scanned", value: "\(st.rooms)")
                            ValueRow(label: "Duration", value: String(format: "%d min %02d s", Int(st.durationS) / 60, Int(st.durationS) % 60))
                            ValueRow(label: "High-confidence walls", value: "\(Int((st.highConfidenceShare * 100).rounded()))%")
                            if !st.instructions.isEmpty {
                                ValueRow(label: "Coaching shown", value: st.instructions.sorted { $0.value > $1.value }
                                    .map { "\(ScanCompleteness.instructionText($0.key)?.text ?? $0.key) ×\($0.value)" }.joined(separator: ", "))
                            }
                        }
                    }
                    Text("Each value shows how much to trust it: green high, amber medium, red low. Confidence is the app's own estimate from RoomPlan's detection confidence and how the value was obtained.")
                        .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 8)
            }
            .themedBackground()
            .navigationTitle("Measurements")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private func dimensions(_ f: Floor) -> some View {
        DetailCard(title: "Measured in AR", trailing: "\(f.dimensions?.count ?? 0)") {
            if (f.dimensions ?? []).isEmpty {
                Text("Use Measure in AR to tap two points. Each line is saved here, on the plan and in every export.")
                    .font(Theme.caption).foregroundStyle(Theme.textFaint)
            }
            ForEach(f.dimensions ?? []) { d in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.label).font(Theme.bodyBold).foregroundStyle(Theme.text)
                        Text("plan \(DisplayUnits.length(d.distance2dM)) · heights \(DisplayUnits.length(d.heightA)) / \(DisplayUnits.length(d.heightB))")
                            .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                    }
                    Spacer()
                    Text(DisplayUnits.length(d.distance3dM)).font(Theme.mono).foregroundStyle(Theme.text)
                    Button {
                        store.updateFloor(projectId: projectId, floorId: floorId) { fl in fl.dimensions?.removeAll { $0.id == d.id } }
                    } label: { Image(systemName: "trash").foregroundStyle(Theme.textFaint) }
                }
            }
        }
    }
}

// MARK: Scan quality

struct ScanQualityView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String

    var body: some View {
        if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }) {
            let m = FloorMeasurements(floor: floor, library: project.materials)
            let unconfirmed = floor.walls.filter { $0.materialSource != .confirmed }
            let defaulted = floor.walls.filter { $0.thicknessSource == .materialDefault }
            let weak = floor.walls.filter { $0.detectionConfidence == "low" || $0.detectionConfidence == "medium" }
            let noID = floor.accessPoints.filter { $0.mac.isEmpty && $0.serial.isEmpty }
            let noCeiling = floor.rooms.filter { $0.ceilingHeightM == nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    let score = qualityScore(floor, m)
                    DetailCard(title: "Survey completeness") {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(Int((score * 100).rounded()))%").font(Theme.number(40)).foregroundStyle(score > 0.8 ? Theme.good : Theme.accent)
                            Text("ready for export").font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                        Meter(fraction: score, tint: score > 0.8 ? Theme.good : Theme.accent)
                    }
                    issue("Outline", m.outline.isClosed ? nil : "\(m.outline.openEnds.count) open wall end(s), \(m.outline.components) separate area(s). Re-scan the gaps (red dots while scanning).", symbol: "square.dashed")
                    issueList("Walls with unconfirmed material", unconfirmed.map { ($0.id, "Wall \($0.id)", project.materials.material($0.materialId).name) }, kind: .wall)
                    issueList("Walls with default thickness", defaulted.map { ($0.id, "Wall \($0.id)", $0.thicknessM.cm) }, kind: .wall)
                    issueList("Walls with medium or low scan confidence", weak.map { ($0.id, "Wall \($0.id)", $0.detectionConfidence) }, kind: .wall)
                    issueList("APs without MAC or serial", noID.map { ($0.id, $0.name, $0.model) }, kind: .ap)
                    issueList("Rooms without a measured ceiling", noCeiling.map { ($0.id, $0.name, "run LiDAR auto-measure") }, kind: .room)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 8)
            }
            .themedBackground()
            .navigationTitle("Scan quality")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    enum Kind { case wall, ap, room }

    private func qualityScore(_ f: Floor, _ m: FloorMeasurements) -> Double {
        guard !f.walls.isEmpty else { return 0 }
        let n = Double(f.walls.count)
        let parts = [
            Double(f.walls.filter { $0.materialSource == .confirmed }.count) / n,
            Double(f.walls.filter { $0.thicknessSource != .materialDefault }.count) / n,
            m.outline.isClosed ? 1 : 0.5,
            f.accessPoints.isEmpty ? 0 : Double(f.accessPoints.filter { !$0.mac.isEmpty || !$0.serial.isEmpty }.count) / Double(f.accessPoints.count),
        ]
        return parts.reduce(0, +) / Double(parts.count)
    }

    @ViewBuilder
    private func issue(_ title: String, _ problem: String?, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: problem == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(problem == nil ? Theme.good : Theme.warn)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                Text(problem ?? "Closed").font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
        }
        .softSurface()
    }

    @ViewBuilder
    private func issueList(_ title: String, _ items: [(String, String, String)], kind: Kind) -> some View {
        DetailCard(title: title, trailing: items.isEmpty ? "none" : "\(items.count)") {
            if items.isEmpty {
                Label("All good", systemImage: "checkmark.circle.fill").font(Theme.caption).foregroundStyle(Theme.good)
            }
            ForEach(Array(items.prefix(12).enumerated()), id: \.offset) { _, item in
                link(kind, item.0) {
                    InventoryRow(symbol: kind == .ap ? "wifi.router" : (kind == .room ? "square.dashed" : "rectangle.split.3x1"),
                                 title: item.1, value: item.2)
                }
            }
            if items.count > 12 {
                Text("and \(items.count - 12) more").font(Theme.caption).foregroundStyle(Theme.textFaint)
            }
        }
    }

    @ViewBuilder
    private func link<L: View>(_ kind: Kind, _ id: String, @ViewBuilder label: () -> L) -> some View {
        switch kind {
        case .wall: NavigationLink(value: WallRoute(projectId: projectId, floorId: floorId, wallId: id), label: label).buttonStyle(TactileStyle(scale: 0.98))
        case .ap: NavigationLink(value: APRoute(projectId: projectId, floorId: floorId, apId: id), label: label).buttonStyle(TactileStyle(scale: 0.98))
        case .room: NavigationLink(value: RoomRoute(projectId: projectId, floorId: floorId, roomId: id), label: label).buttonStyle(TactileStyle(scale: 0.98))
        }
    }
}

// MARK: Audit log

struct AuditLogView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    @State private var query = ""
    @State private var type: String?

    var body: some View {
        if let project = store.project(projectId) {
            let floors = Dictionary(project.floors.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            let all = (project.audit ?? []).reversed().filter { e in
                (type == nil || e.objectType == type) &&
                (query.isEmpty || "\(e.objectId) \(e.action) \(e.detail) \(e.user)".localizedCaseInsensitiveContains(query))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SearchField(text: $query, prompt: "Search changes, users, IDs")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            FilterChip(text: "All", selected: type == nil) { type = nil }
                            ForEach(["wall", "ap", "room", "opening", "floor", "site", "material"], id: \.self) { t in
                                FilterChip(text: t == "ap" ? "APs" : t.capitalized + "s", selected: type == t) { type = t }
                            }
                        }
                    }
                    Text("\(all.count) change(s). Every edit is recorded with the surveyor's name and time, and included in the PDF, CSV and XLSX exports.")
                        .font(Theme.caption).foregroundStyle(Theme.textFaint)
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(all.prefix(500)) { e in
                            VStack(alignment: .leading, spacing: 4) {
                                AuditRow(entry: e)
                                Text("\(e.objectType) \(e.objectId)\(e.floorId.flatMap { floors[$0] }.map { " · " + $0 } ?? "")")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.textFaint)
                                    .padding(.leading, 16)
                            }
                        }
                    }
                    .softSurface()
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 8)
            }
            .themedBackground()
            .navigationTitle("Audit log")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
