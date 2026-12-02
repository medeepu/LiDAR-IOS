import SwiftUI

// MARK: Rooms

struct RoomListView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    @State private var query = ""
    @State private var sortByArea = true

    var body: some View {
        if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }) {
            let m = FloorMeasurements(floor: floor, library: project.materials)
            let rooms = floor.rooms
                .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || ($0.category ?? "").localizedCaseInsensitiveContains(query) }
                .sorted { sortByArea ? (m.rooms[$0.id]?.area.value ?? 0) > (m.rooms[$1.id]?.area.value ?? 0)
                                     : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SearchField(text: $query, prompt: "Search rooms")
                    HStack {
                        Text("\(rooms.count) rooms · \(DisplayUnits.area(rooms.reduce(0) { $0 + (m.rooms[$1.id]?.area.value ?? 0) }))")
                            .font(Theme.caption).foregroundStyle(Theme.textFaint)
                        Spacer()
                        Button(sortByArea ? "By area" : "By name") { sortByArea.toggle() }
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textDim)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(rooms.enumerated()), id: \.element.id) { i, r in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            NavigationLink(value: RoomRoute(projectId: projectId, floorId: floorId, roomId: r.id)) {
                                roomRow(r, m.rooms[r.id])
                            }
                            .buttonStyle(TactileStyle(scale: 0.98))
                        }
                    }
                    .softSurface(padding: 6)
                    if floor.rooms.isEmpty {
                        Text("No rooms yet. Rooms come from the scan, one per scanned room.").font(Theme.caption).foregroundStyle(Theme.textFaint)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Rooms")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func roomRow(_ r: Room, _ x: RoomMetrics?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(r.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                Text("\(x?.length.formatted ?? "–") × \(x?.width.formatted ?? "–") · ceiling \(x?.ceilingHeight.formatted ?? "–")")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(x?.area.formatted ?? "–").font(Theme.mono).foregroundStyle(Theme.text)
                if let n = x?.apIds.count, n > 0 { Chip(text: "\(n) AP", color: Theme.ap) }
            }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(12)
        .contentShape(Rectangle())
    }
}

struct RoomDetailView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    let roomId: String

    @State private var ceilingText = ""
    static let uses = ["office", "open_plan", "meeting", "corridor", "lobby", "kitchen", "bathroom", "storage",
                       "server_room", "warehouse", "classroom", "ward", "retail", "other"]

    var body: some View {
        if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }),
           let room = floor.rooms.first(where: { $0.id == roomId }) {
            let m = FloorMeasurements(floor: floor, library: project.materials)
            let x = m.rooms[room.id]
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DetailCard(title: "Room") {
                        TextField("Name", text: Binding(get: { room.name },
                                                        set: { v in store.updateRoom(projectId, floorId, roomId) { $0.name = v } }))
                            .font(Theme.title(20)).foregroundStyle(Theme.text)
                        Picker("Use", selection: Binding(get: { room.category ?? "other" },
                                                         set: { v in store.updateRoom(projectId, floorId, roomId) { $0.category = v } })) {
                            ForEach(Self.uses, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ").capitalized).tag($0) }
                            if let c = room.category, !Self.uses.contains(c) { Text(c.capitalized).tag(c) }
                        }
                        .tint(Theme.accent)
                    }
                    RoomTargetCard(projectId: projectId, floorId: floorId, room: room)
                    if let x {
                        DetailCard(title: "Measurements") {
                            MeasureRow(label: "Floor area", measure: x.area)
                            MeasureRow(label: "Perimeter", measure: x.perimeter, showSource: false)
                            MeasureRow(label: "Length", measure: x.length)
                            MeasureRow(label: "Width", measure: x.width, showSource: false)
                            MeasureRow(label: "Ceiling height", measure: x.ceilingHeight)
                            let ceil = Uncertainty.ceiling(room, floor: floor).provenance
                            Text("Ceiling: \(ceil.basis.label.lowercased()) · \(ceil.source)")
                                .font(.system(size: 11)).foregroundStyle(ceil.basis.isFirm ? Theme.textFaint : Theme.warn)
                            MeasureRow(label: "Volume", measure: x.volume)
                            MeasureRow(label: "Wall area", measure: x.wallArea)
                            MeasureRow(label: "Window area", measure: x.windowArea, showSource: false)
                            MeasureRow(label: "Glazing ratio", measure: x.glazingRatio)
                        }
                        DetailCard(title: "Ceiling height") {
                            HStack {
                                TextField("Measured height in m", text: $ceilingText).keyboardType(.decimalPad)
                                    .font(Theme.body).foregroundStyle(Theme.text)
                                Button("Set") {
                                    guard let v = Double(ceilingText.replacingOccurrences(of: ",", with: ".")), v > 1.5, v < 15 else { return }
                                    store.updateRoom(projectId, floorId, roomId) { $0.ceilingHeightM = v; $0.ceilingSource = "manual" }
                                    ceilingText = ""
                                }
                                .font(Theme.bodyBold).foregroundStyle(Theme.accent)
                            }
                            Text("Best: run LiDAR auto-measure in AR, which reads the ceiling from the mesh. A typed value overrides it.")
                                .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                        }
                        DetailCard(title: "Ceiling construction") {
                            Picker("Ceiling type", selection: Binding<CeilingType?>(
                                get: { room.ceilingType },
                                set: { v in store.updateRoom(projectId, floorId, roomId) { $0.ceilingType = v; if v?.hasPlenum == false { $0.plenumDepthM = nil } } })) {
                                Text("Not recorded").tag(CeilingType?.none)
                                ForEach(CeilingType.allCases) { t in Text(t.label).tag(Optional(t)) }
                            }
                            .tint(Theme.accent)
                            if let t = room.ceilingType {
                                ValueRow(label: "Loss through it", value: WiFiBand.allCases.map { "\($0.rawValue): \(t.lossDb[$0].dB)" }.joined(separator: "  "))
                                if t.hasPlenum {
                                    HStack {
                                        Text("Plenum depth").font(Theme.body).foregroundStyle(Theme.textDim)
                                        Spacer()
                                        TextField("not set", value: Binding(
                                            get: { room.plenumDepthM.map { DisplayUnits.fromMetres($0) } },
                                            set: { v in store.updateRoom(projectId, floorId, roomId) { r in
                                                r.plenumDepthM = v.map { DisplayUnits.toMetres($0) }.flatMap { $0 > 0 && $0 < 10 ? $0 : nil }
                                            } }),
                                                  format: .number.precision(.fractionLength(2)))
                                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                                        Text(DisplayUnits.lengthUnit).foregroundStyle(Theme.textDim)
                                    }
                                }
                            }
                            Text("Lift a tile or look at the drawings. APs above the ceiling lose this much on the way down, and the plenum depth says how much room there is above it.")
                                .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                        }
                        contents(floor, x)
                    }
                    NotesCard(text: room.notes ?? "") { v in store.updateRoom(projectId, floorId, roomId) { $0.notes = v.isEmpty ? nil : v } }
                    PhotosCard(projectId: projectId, files: room.photoFiles ?? [], prefix: "room_\(room.id)",
                               onAdd: { f in store.updateRoom(projectId, floorId, roomId) { $0.photoFiles = ($0.photoFiles ?? []) + [f] } },
                               onDelete: { f in store.updateRoom(projectId, floorId, roomId) { $0.photoFiles?.removeAll { $0 == f } } })
                    AuditHistoryCard(entries: (project.audit ?? []).filter { $0.floorId == floorId && $0.objectType == "room" && $0.objectId == roomId })
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 8)
            }
            .themedBackground()
            .navigationTitle(room.name)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            Text("Room not found").foregroundStyle(Theme.textDim)
        }
    }

    @ViewBuilder
    private func contents(_ f: Floor, _ x: RoomMetrics) -> some View {
        DetailCard(title: "In this room") {
            ValueRow(label: "Walls", value: "\(x.wallIds.count)")
            ValueRow(label: "Doors / windows", value: "\(x.doorIds.count) / \(x.windowIds.count)")
            ValueRow(label: "Objects", value: "\(x.objectIds.count)")
            ForEach(x.apIds, id: \.self) { id in
                if let ap = f.accessPoints.first(where: { $0.id == id }) {
                    NavigationLink(value: APRoute(projectId: projectId, floorId: floorId, apId: id)) {
                        InventoryRow(symbol: "wifi.router", title: ap.name, value: ap.mountHeightM.metres)
                    }
                    .buttonStyle(TactileStyle(scale: 0.98))
                }
            }
            ForEach(x.wallIds, id: \.self) { id in
                if let w = f.wall(id) {
                    NavigationLink(value: WallRoute(projectId: projectId, floorId: floorId, wallId: id)) {
                        InventoryRow(symbol: "rectangle.split.3x1", title: "Wall \(id)", value: w.length.metres)
                    }
                    .buttonStyle(TactileStyle(scale: 0.98))
                }
            }
        }
    }
}

// MARK: Doors, windows and openings

struct OpeningListView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    @State private var kind: OpeningKind?
    @State private var query = ""

    var body: some View {
        if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }) {
            let list = floor.openings.filter { o in
                (kind == nil || o.kind == kind) &&
                (query.isEmpty || o.id.localizedCaseInsensitiveContains(query) || project.materials.material(o.materialId).name.localizedCaseInsensitiveContains(query))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SearchField(text: $query, prompt: "Search ID or material")
                    HStack(spacing: 8) {
                        FilterChip(text: "All", selected: kind == nil) { kind = nil }
                        FilterChip(text: "Doors", selected: kind == .door) { kind = .door }
                        FilterChip(text: "Windows", selected: kind == .window) { kind = .window }
                        FilterChip(text: "Openings", selected: kind == .opening) { kind = .opening }
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, o in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            NavigationLink(value: OpeningRoute(projectId: projectId, floorId: floorId, openingId: o.id)) {
                                InventoryRow(symbol: OpeningDetailView.symbol(o.kind),
                                             title: "\(o.id) · \(project.materials.material(o.materialId).name)",
                                             value: "\(o.widthM.metres) × \(o.heightM.metres)",
                                             warning: o.materialSource == .confirmed || o.kind == .opening ? nil : "Material not confirmed")
                            }
                            .buttonStyle(TactileStyle(scale: 0.98))
                        }
                    }
                    .softSurface(padding: 6)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Doors and windows")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct OpeningDetailView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    let openingId: String
    @State private var showPicker = false

    static func symbol(_ k: OpeningKind) -> String {
        switch k {
        case .door: return "door.left.hand.open"
        case .window: return "window.vertical.closed"
        case .opening: return "rectangle.portrait"
        }
    }

    var body: some View {
        if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }),
           let o = floor.openings.first(where: { $0.id == openingId }) {
            let x = FloorMeasurements(floor: floor, library: project.materials).openings[o.id]
            let mat = project.materials.material(o.materialId)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let x {
                        DetailCard(title: o.kind.rawValue.capitalized) {
                            MeasureRow(label: "Width", measure: x.width)
                            MeasureRow(label: "Height", measure: x.height, showSource: false)
                            MeasureRow(label: "Area", measure: x.area, showSource: false)
                            MeasureRow(label: "Sill", measure: x.sill)
                            MeasureRow(label: "Head", measure: x.head, showSource: false)
                            MeasureRow(label: "Reveal depth (wall thickness)", measure: x.revealDepth)
                            if let open = o.isOpen { ValueRow(label: "State when scanned", value: open ? "Open" : "Closed") }
                            ValueRow(label: "Connects", value: x.connectsRoomIds.compactMap { id in floor.rooms.first { $0.id == id }?.name }.joined(separator: " ↔ "))
                        }
                    }
                    if o.kind != .opening {
                        DetailCard(title: "Material") {
                            ValueRow(label: "Material", value: mat.name)
                            BandBars(values: mat.attenuation(thicknessM: nil))
                            Button { showPicker = true } label: { Label("Change material", systemImage: "square.stack.3d.up") }
                                .buttonStyle(GhostButtonStyle())
                        }
                    }
                    if let wallId = o.wallId {
                        NavigationLink(value: WallRoute(projectId: projectId, floorId: floorId, wallId: wallId)) {
                            InventoryRow(symbol: "rectangle.split.3x1", title: "In wall \(wallId)", value: "")
                        }
                        .buttonStyle(TactileStyle(scale: 0.98))
                        .softSurface(padding: 6)
                    }
                    NotesCard(text: o.notes ?? "") { v in store.updateOpening(projectId, floorId, openingId) { $0.notes = v.isEmpty ? nil : v } }
                    PhotosCard(projectId: projectId, files: o.photoFiles ?? [], prefix: "opening_\(o.id)",
                               onAdd: { f in store.updateOpening(projectId, floorId, openingId) { $0.photoFiles = ($0.photoFiles ?? []) + [f] } },
                               onDelete: { f in store.updateOpening(projectId, floorId, openingId) { $0.photoFiles?.removeAll { $0 == f } } })
                    AuditHistoryCard(entries: (project.audit ?? []).filter { $0.floorId == floorId && $0.objectType == "opening" && $0.objectId == openingId })
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 8)
            }
            .themedBackground()
            .navigationTitle("\(o.kind.rawValue.capitalized) \(o.id)")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showPicker) {
                MaterialPickerSheet(library: project.materials, use: o.kind == .door ? .door : .window) { id in
                    store.updateOpening(projectId, floorId, openingId) { $0.materialId = id; $0.materialSource = .confirmed }
                }
            }
        } else {
            Text("Not found").foregroundStyle(Theme.textDim)
        }
    }
}

// MARK: Objects

struct ObjectListView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    @ObservedObject private var filters = ObjectFilters.shared

    var body: some View {
        if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Objects RoomPlan recognised. Large metal objects (racks, fridges, cabinets) block Wi-Fi like a wall. \"Traced\" objects have their real outline from the LiDAR mesh, not just a box.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                    let filter = filters.byFloor[floorId] ?? ObjectFilter()
                    let counts = Dictionary(grouping: floor.obstacles, by: { $0.group }).mapValues { $0.count }
                    let shown = floor.obstacles.filter { filter.shows($0) }
                    // Wrapping grid of tap targets (no nested horizontal scroll view).
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(ObjectGroup.allCases.filter { (counts[$0] ?? 0) > 0 }) { g in
                            groupChip(g, count: counts[g] ?? 0, on: filter.shows(g))
                        }
                    }
                    HStack {
                        Text("Showing \(shown.count) of \(floor.obstacles.count)").font(Theme.caption).foregroundStyle(Theme.textDim)
                        Spacer()
                        if !filter.hidden.isEmpty {
                            Button("Show all") { filters.byFloor[floorId] = ObjectFilter() }
                                .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent)
                        }
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, o in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            objectRow(o, project.materials)
                        }
                    }
                    .softSurface(padding: 6)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 8)
            }
            .themedBackground()
            .navigationTitle("Objects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(ObjectGroup.allCases) { g in
                            Toggle(g.title, isOn: Binding(
                                get: { (filters.byFloor[floorId] ?? ObjectFilter()).shows(g) },
                                set: { _ in toggle(g) }))
                        }
                    } label: {
                        Image(systemName: (filters.byFloor[floorId]?.hidden.isEmpty ?? true)
                              ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                }
            }
        }
    }

    private func toggle(_ g: ObjectGroup) {
        var f = filters.byFloor[floorId] ?? ObjectFilter()
        f.toggle(g)
        filters.byFloor[floorId] = f
        Haptics.select()
    }

    private func groupChip(_ g: ObjectGroup, count: Int, on: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: on ? "checkmark" : g.symbol).font(.system(size: 10, weight: .bold))
            Text(g.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text("\(count)").font(.system(size: 10, weight: .bold)).opacity(0.7)
        }
        .foregroundStyle(on ? Theme.onAccent : Theme.textDim)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(Capsule().fill(on ? Theme.accent.opacity(0.9) : Theme.surfaceHigh))
        .contentShape(Capsule())
        .onTapGesture { toggle(g) }
        .accessibilityAddTraits(.isButton)
    }

    /// Racking and shelving: how full it is sets the loss the planner gives each rack row.
    private func setRackFill(_ id: String, _ fill: RackFill?) {
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            if let i = f.obstacles.firstIndex(where: { $0.id == id }) { f.obstacles[i].rackFill = fill }
        }
    }

    private func objectRow(_ o: Obstacle, _ lib: MaterialLibrary) -> some View {
        let dims = FloorMeasurements.minAreaRect(o.outline)
        let mat = lib.material(o.materialId)
        return HStack(spacing: 12) {
            Swatch(hex: mat.colorHex, size: 14)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(o.id) · \(o.category.replacingOccurrences(of: "_", with: " ").capitalized)").font(Theme.bodyBold).foregroundStyle(Theme.text)
                Text("\(dims.length.metres) × \(dims.width.metres) × \((o.measuredHeightM ?? o.heightM).metres) · \(mat.name)")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                HStack(spacing: 6) {
                    Chip(text: o.group.title)
                    if o.shapeSource == "lidar_mesh" {
                        Chip(text: "Traced · " + DisplayUnits.area(abs(polygonArea(o.outline))), color: Theme.good)
                    } else {
                        Chip(text: "Box")
                    }
                    if let fill = o.rackFill { Chip(text: "Rack · " + fill.label, color: Theme.accent) }
                }
            }
            Spacer()
            Menu {
                Section("Racking (planner loss)") {
                    ForEach(RackFill.allCases) { fill in
                        Button(fill.label + (o.rackFill == fill ? " ✓" : "")) { setRackFill(o.id, fill) }
                    }
                    if o.rackFill != nil { Button("Not racking") { setRackFill(o.id, nil) } }
                }
                ForEach(lib.materials(for: .obstacle)) { m in
                    Button(m.name) {
                        store.updateFloor(projectId: projectId, floorId: floorId) { f in
                            if let i = f.obstacles.firstIndex(where: { $0.id == o.id }) {
                                f.obstacles[i].materialId = m.id
                                f.obstacles[i].materialSource = .confirmed
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(Theme.textDim)
            }
        }
        .padding(12)
    }
}
