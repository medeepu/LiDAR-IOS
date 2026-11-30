import SwiftUI

/// All walls of a floor: search, filters, sort, multi-select and bulk edit.
struct WallListView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", unconfirmed = "Unconfirmed", defaultThickness = "Not measured", exterior = "Exterior",
             interior = "Interior", lowConfidence = "Low scan confidence", notes = "With notes"
        var id: String { rawValue }
    }
    enum Sort: String, CaseIterable, Identifiable {
        case id = "ID", length = "Length", loss = "5 GHz loss", thickness = "Thickness", confidence = "Thickness confidence"
        var id: String { rawValue }
    }

    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var materialFilter: String?
    @State private var sort: Sort = .id
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var showMaterialPicker = false
    @State private var showThickness = false
    @State private var showTag = false
    @State private var thicknessText = ""
    @State private var tagText = ""

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        if let project, let floor {
            let m = FloorMeasurements(floor: floor, library: project.materials)
            let walls = filtered(floor, project.materials, m)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SearchField(text: $query, prompt: "Search ID, material, tag, note")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Filter.allCases) { f in
                                FilterChip(text: f.rawValue, selected: filter == f) { filter = f }
                            }
                        }
                    }
                    HStack {
                        Menu {
                            Button("All materials") { materialFilter = nil }
                            ForEach(Array(Set(floor.walls.map { $0.materialId })).sorted(), id: \.self) { id in
                                Button(project.materials.material(id).name) { materialFilter = id }
                            }
                        } label: {
                            Label(materialFilter.map { project.materials.material($0).name } ?? "All materials", systemImage: "square.stack.3d.up")
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                        }
                        Spacer()
                        Menu {
                            Picker("Sort", selection: $sort) { ForEach(Sort.allCases) { Text($0.rawValue).tag($0) } }
                        } label: {
                            Label(sort.rawValue, systemImage: "arrow.up.arrow.down").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.textDim)
                        }
                    }
                    Text("\(walls.count) of \(floor.walls.count) walls · \(String(format: "%.1f", walls.reduce(0) { $0 + $1.length })) m")
                        .font(Theme.caption).foregroundStyle(Theme.textFaint)

                    VStack(spacing: 0) {
                        ForEach(Array(walls.enumerated()), id: \.element.id) { i, w in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            row(w, project.materials, m.walls[w.id])
                        }
                    }
                    .softSurface(padding: 6)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, selecting ? 110 : 40)
            }
            .themedBackground()
            .navigationTitle("Walls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(selecting ? "Cancel" : "Select") {
                        withAnimation { selecting.toggle(); selection = [] }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { if selecting { bulkBar(walls) } }
            .sheet(isPresented: $showMaterialPicker) {
                MaterialPickerSheet(library: project.materials, use: .wall) { id in bulkSetMaterial(id, project.materials) }
            }
            .alert("Set thickness", isPresented: $showThickness) {
                TextField("Thickness in cm", text: $thicknessText).keyboardType(.decimalPad)
                Button("Apply to \(selection.count)") { bulkThickness() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Marks the thickness as entered by the surveyor.") }
            .alert("Add tag", isPresented: $showTag) {
                TextField("e.g. fire-rated", text: $tagText)
                Button("Add to \(selection.count)") { bulkTag() }
                Button("Cancel", role: .cancel) {}
            }
        } else {
            Text("Floor not found").foregroundStyle(Theme.textDim)
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ w: Wall, _ lib: MaterialLibrary, _ x: WallMetrics?) -> some View {
        let content = WallRow(wall: w, material: lib.material(w.materialId), metrics: x,
                              selecting: selecting, selected: selection.contains(w.id))
        if selecting {
            Button {
                Haptics.select()
                if selection.contains(w.id) { selection.remove(w.id) } else { selection.insert(w.id) }
            } label: { content }
            .buttonStyle(TactileStyle(scale: 0.98))
        } else {
            NavigationLink(value: WallRoute(projectId: projectId, floorId: floorId, wallId: w.id)) { content }
                .buttonStyle(TactileStyle(scale: 0.98))
        }
    }

    private func bulkBar(_ visible: [Wall]) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text("\(selection.count) selected").font(Theme.bodyBold).foregroundStyle(Theme.text)
                Spacer()
                Button(selection.count == visible.count ? "Select none" : "Select all \(visible.count)") {
                    selection = selection.count == visible.count ? [] : Set(visible.map { $0.id })
                }
                .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
            }
            HStack(spacing: 8) {
                bulkButton("Material", "square.stack.3d.up") { showMaterialPicker = true }
                bulkButton("Confirm", "checkmark.seal") { bulkConfirm() }
                bulkButton("Thickness", "ruler") { showThickness = true }
                bulkButton("Tag", "tag") { showTag = true }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surfaceHigh))
        .padding(.horizontal, Theme.gutter)
        .padding(.bottom, 6)
    }

    private func bulkButton(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: { Haptics.tap(); action() }) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(selection.isEmpty ? Theme.textFaint : Theme.text)
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surface))
        }
        .disabled(selection.isEmpty)
    }

    // MARK: Filtering

    private func filtered(_ f: Floor, _ lib: MaterialLibrary, _ m: FloorMeasurements) -> [Wall] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        var out = f.walls.filter { w in
            if let mf = materialFilter, w.materialId != mf { return false }
            switch filter {
            case .all: break
            case .unconfirmed: if w.materialSource == .confirmed { return false }
            case .defaultThickness: if w.thicknessSource != .materialDefault { return false }
            case .exterior: if !(m.walls[w.id]?.isExterior ?? false) { return false }
            case .interior: if m.walls[w.id]?.isExterior ?? false { return false }
            case .lowConfidence: if w.detectionConfidence == "high" { return false }
            case .notes: if (w.notes ?? "").isEmpty { return false }
            }
            guard !q.isEmpty else { return true }
            let hay = [w.id, lib.material(w.materialId).name, w.notes ?? "", (w.tags ?? []).joined(separator: " ")]
                .joined(separator: " ").lowercased()
            return hay.contains(q)
        }
        switch sort {
        case .id: out.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        case .length: out.sort { $0.length > $1.length }
        case .loss: out.sort { (m.walls[$0.id]?.lossDb.ghz5 ?? 0) > (m.walls[$1.id]?.lossDb.ghz5 ?? 0) }
        case .thickness: out.sort { $0.thicknessM > $1.thicknessM }
        case .confidence: out.sort { $0.thicknessConfidence < $1.thicknessConfidence }
        }
        return out
    }

    // MARK: Bulk edits

    private func bulkSetMaterial(_ id: String, _ lib: MaterialLibrary) {
        let ids = selection
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            for i in f.walls.indices where ids.contains(f.walls[i].id) {
                f.walls[i].materialId = id
                f.walls[i].materialSource = .confirmed
                f.walls[i].materialConfidence = 1
            }
            var defaults = f.walls.filter { ids.contains($0.id) && $0.thicknessSource == .materialDefault }
            WallThicknessEstimator.applyMaterialDefaults(&defaults, library: lib)
            for d in defaults { if let i = f.walls.firstIndex(where: { $0.id == d.id }) { f.walls[i] = d } }
        }
        Haptics.success()
    }

    private func bulkConfirm() {
        let ids = selection
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            for i in f.walls.indices where ids.contains(f.walls[i].id) && f.walls[i].materialId != MaterialLibrary.unknownId {
                f.walls[i].materialSource = .confirmed
            }
        }
        Haptics.success()
    }

    private func bulkThickness() {
        guard let cm = Double(thicknessText.replacingOccurrences(of: ",", with: ".")), cm > 0, cm < 200 else { return }
        let ids = selection
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            for i in f.walls.indices where ids.contains(f.walls[i].id) {
                f.walls[i].thicknessM = cm / 100
                f.walls[i].thicknessSource = .manual
                f.walls[i].thicknessConfidence = 0.7
            }
        }
        thicknessText = ""
        Haptics.success()
    }

    private func bulkTag() {
        let tag = tagText.trimmingCharacters(in: .whitespaces)
        guard !tag.isEmpty else { return }
        let ids = selection
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            for i in f.walls.indices where ids.contains(f.walls[i].id) {
                var tags = f.walls[i].tags ?? []
                if !tags.contains(tag) { tags.append(tag) }
                f.walls[i].tags = tags
            }
        }
        tagText = ""
        Haptics.success()
    }
}

struct WallRow: View {
    let wall: Wall
    let material: Material
    let metrics: WallMetrics?
    var selecting = false
    var selected = false

    var body: some View {
        HStack(spacing: 12) {
            if selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20)).foregroundStyle(selected ? Theme.accent : Theme.textFaint)
            }
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: material.colorHex)).frame(width: 6, height: 40)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(wall.id).font(Theme.mono).foregroundStyle(Theme.textDim)
                    Text(material.name).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text("\(wall.length.metres) · \(wall.thicknessM.cm)").font(Theme.caption).foregroundStyle(Theme.textDim)
                    if metrics?.isExterior == true { Chip(text: "EXT", color: Theme.textDim) }
                    if wall.thicknessSource != .materialDefault { Chip(text: "MEASURED", color: Theme.accent) }
                    if wall.materialSource != .confirmed { Chip(text: "UNCONFIRMED", color: Theme.warn) }
                    if !(wall.notes ?? "").isEmpty { Image(systemName: "note.text").font(.system(size: 11)).foregroundStyle(Theme.textFaint) }
                }
            }
            Spacer()
            if let x = metrics {
                Text(String(format: "%.0f dB", x.lossDb.ghz5)).font(Theme.mono).foregroundStyle(Theme.textDim)
            }
            if !selecting {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
            }
        }
        .padding(12)
        .contentShape(Rectangle())
    }
}

/// Full detail of one wall: geometry and derived measurements with confidence, material,
/// thickness, openings, adjacent rooms, tags, notes, photos and history.
struct WallDetailView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    let wallId: String

    @State private var showInspector = false

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        if let project, let floor, let wall = floor.wall(wallId) {
            let m = FloorMeasurements(floor: floor, library: project.materials)
            let x = m.walls[wall.id]
            let mat = project.materials.material(wall.materialId)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header(wall, mat, x)
                    if let x {
                        DetailCard(title: "Geometry") {
                            MeasureRow(label: "Length", measure: x.length)
                            MeasureRow(label: "Height", measure: x.height)
                            MeasureRow(label: "Thickness", measure: x.thickness)
                            MeasureRow(label: "Gross area", measure: x.grossArea, showSource: false)
                            MeasureRow(label: "Openings", measure: x.openingArea, showSource: false)
                            MeasureRow(label: "Net area", measure: x.netArea, showSource: false)
                            MeasureRow(label: "Volume", measure: x.volume)
                            ValueRow(label: "Plan angle / faces", value: "\(Int(x.planAngleDeg.rounded()))° · \(x.facing)")
                            ValueRow(label: "Base above floor", value: wall.baseM.metres)
                            ValueRow(label: "Scan confidence", value: wall.detectionConfidence.capitalized)
                        }
                        DetailCard(title: "RF loss per pass") {
                            BandBars(values: x.lossDb)
                            Text("\(mat.name) at \(wall.thicknessM.cm). Planning values; edit in the material library.")
                                .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                        }
                    }
                    DetailCard(title: "Material and thickness") {
                        ValueRow(label: "Material", value: mat.name)
                        ValueRow(label: "Status", value: wall.materialSource == .confirmed ? "Confirmed" : "Not confirmed",
                                 valueColor: wall.materialSource == .confirmed ? Theme.good : Theme.warn)
                        ValueRow(label: "Thickness source", value: wall.thicknessSource.label)
                        Button { showInspector = true } label: {
                            Label("Edit material and thickness", systemImage: "slider.horizontal.3")
                        }
                        .buttonStyle(GhostButtonStyle())
                    }
                    relations(floor, wall, x)
                    tags(wall)
                    NotesCard(text: wall.notes ?? "") { v in store.updateWall(projectId, floorId, wallId) { $0.notes = v.isEmpty ? nil : v } }
                    PhotosCard(projectId: projectId, files: wall.photoFiles ?? [], prefix: "wall_\(wall.id)",
                               onAdd: { f in store.updateWall(projectId, floorId, wallId) { $0.photoFiles = ($0.photoFiles ?? []) + [f] } },
                               onDelete: { f in store.updateWall(projectId, floorId, wallId) { $0.photoFiles?.removeAll { $0 == f } } })
                    AuditHistoryCard(entries: (project.audit ?? []).filter { $0.floorId == floorId && $0.objectType == "wall" && $0.objectId == wallId })
                    DetailCard(title: "Identifiers") {
                        ValueRow(label: "RoomPlan surfaces", value: "\(wall.sourceIds.count)")
                        if let g = wall.pairGroup { ValueRow(label: "Pair group", value: g) }
                        ValueRow(label: "Start", value: String(format: "%.2f, %.2f", wall.start.x, wall.start.y))
                        ValueRow(label: "End", value: String(format: "%.2f, %.2f", wall.end.x, wall.end.y))
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Wall \(wall.id)")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showInspector) { WallInspectorView(projectId: projectId, floorId: floorId, wallId: wallId) }
        } else {
            Text("Wall not found").foregroundStyle(Theme.textDim)
        }
    }

    private func header(_ w: Wall, _ mat: Material, _ x: WallMetrics?) -> some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 6).fill(Color(hex: mat.colorHex)).frame(width: 12, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(x?.isExterior == true ? "Exterior wall" : "Interior wall", color: Theme.accent)
                Text(mat.name).font(Theme.title(22)).foregroundStyle(Theme.text)
                Text("\(w.length.metres) × \(w.heightM.metres) · \(w.thicknessM.cm)").font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
        }
        .softSurface()
        .padding(.top, 8)
    }

    @ViewBuilder
    private func relations(_ f: Floor, _ w: Wall, _ x: WallMetrics?) -> some View {
        let openings = f.openings.filter { $0.wallId == w.id }
        let rooms = (x?.adjacentRoomIds ?? []).compactMap { id in f.rooms.first { $0.id == id } }
        if !openings.isEmpty || !rooms.isEmpty {
            DetailCard(title: "Connected") {
                ForEach(openings) { o in
                    NavigationLink(value: OpeningRoute(projectId: projectId, floorId: floorId, openingId: o.id)) {
                        InventoryRow(symbol: o.kind == .door ? "door.left.hand.open" : (o.kind == .window ? "window.vertical.closed" : "rectangle.portrait"),
                                     title: "\(o.kind.rawValue.capitalized) \(o.id)", value: "\(o.widthM.metres) × \(o.heightM.metres)")
                    }
                    .buttonStyle(TactileStyle(scale: 0.98))
                }
                ForEach(rooms) { r in
                    NavigationLink(value: RoomRoute(projectId: projectId, floorId: floorId, roomId: r.id)) {
                        InventoryRow(symbol: "square.dashed", title: r.name, value: String(format: "%.1f m²", abs(polygonArea(r.polygon))))
                    }
                    .buttonStyle(TactileStyle(scale: 0.98))
                }
            }
        }
    }

    private func tags(_ w: Wall) -> some View {
        DetailCard(title: "Tags") {
            TagEditor(tags: w.tags ?? []) { new in store.updateWall(projectId, floorId, wallId) { $0.tags = new.isEmpty ? nil : new } }
        }
    }
}

/// Chips with remove, plus an add field.
struct TagEditor: View {
    let tags: [String]
    let onChange: ([String]) -> Void
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.self) { t in
                        Button { onChange(tags.filter { $0 != t }) } label: {
                            HStack(spacing: 4) { Text(t); Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(Theme.surfaceHigh))
                        }
                    }
                }
            }
            HStack {
                TextField("Add tag (fire-rated, lead-lined, glazed…)", text: $draft).font(Theme.body).foregroundStyle(Theme.text)
                    .onSubmit(add)
                Button("Add", action: add).font(Theme.bodyBold).foregroundStyle(Theme.accent).disabled(draft.isEmpty)
            }
        }
    }

    private func add() {
        let t = draft.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !tags.contains(t) else { draft = ""; return }
        onChange(tags + [t])
        draft = ""
    }
}

/// Material list grouped by category, with search, for bulk edits and openings.
struct MaterialPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let library: MaterialLibrary
    let use: MaterialUse
    let onPick: (String) -> Void
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(MaterialCategory.allCases) { c in
                    let items = library.materials(for: use).filter {
                        $0.categoryValue == c && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
                    }
                    if !items.isEmpty {
                        Section(c.label) {
                            ForEach(items) { m in
                                Button {
                                    onPick(m.id)
                                    dismiss()
                                } label: {
                                    HStack {
                                        Swatch(hex: m.colorHex)
                                        Text(m.name).foregroundStyle(Theme.text)
                                        Spacer()
                                        Text(String(format: "%.0f dB", m.attenuationDb.ghz5)).font(Theme.mono).foregroundStyle(Theme.textDim)
                                    }
                                }
                            }
                        }
                        .listRowBackground(Theme.surface)
                    }
                }
            }
            .searchable(text: $query)
            .themedForm()
            .navigationTitle("Choose material")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
