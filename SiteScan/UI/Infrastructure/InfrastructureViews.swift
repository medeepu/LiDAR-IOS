import SwiftUI

// Wiring screens: closets and cable runs on one floor, and the site's cable schedule with
// port and PoE checks.

struct InfraRoute: Hashable { var projectId: String; var floorId: String }
struct CableScheduleRoute: Hashable { var projectId: String }

struct InfrastructureView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var app = AppSettingsStore.shared
    let projectId: String
    let floorId: String

    enum Mode: Equatable { case idle, placeCloset, moveCloset(String), drawRoute(String), drawTray }
    @State private var mode: Mode = .idle
    @State private var layers: BlueprintLayers = {
        var l = BlueprintLayers()
        l.dimensions = false
        return l
    }()
    @State private var selectedId: String?
    @State private var editCloset: Closet?
    @State private var editRun: CableRun?
    @State private var message: String?
    /// Waypoints of the route being drawn.
    @State private var draft: [Vec2] = []

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        if let project, let floor {
            let _ = SiteUnits.apply(project)
            let status = CablePlanner.statuses(project: project, floorId: floorId)
            let runs = floor.cableRuns ?? []
            let unwired = floor.accessPoints.filter { a in !runs.contains { $0.apId == a.id } && (a.status ?? .existing) != .toRemove }
            let orphans = CablePlanner.orphanedRuns(floor: floor, in: project)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    canvas(project, floor, status: status)
                    if mode != .idle { modeBanner }
                    if let message { Label(message, systemImage: "info.circle").font(Theme.caption).foregroundStyle(Theme.textDim) }

                    HStack(spacing: 10) {
                        Button { mode = .placeCloset; message = nil } label: { Label("Add closet", systemImage: "plus.square") }
                            .buttonStyle(GhostButtonStyle())
                        Button { mode = .drawTray; draft = []; message = nil } label: { Label("Add tray", systemImage: "line.diagonal") }
                            .buttonStyle(GhostButtonStyle())
                        Button { connectAll(project, floor) } label: { Label("Connect APs", systemImage: "cable.connector") }
                            .buttonStyle(GhostButtonStyle())
                            .disabled(unwired.isEmpty)
                            .opacity(unwired.isEmpty ? 0.45 : 1)
                    }
                    if !unwired.isEmpty {
                        Text("\(FloorVersioning.plural(unwired.count, "AP")) without a cable run. Connect APs links each to the closet that gives the shortest cable, on this floor or another floor of the building.")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                    if !orphans.isEmpty {
                        HStack {
                            Label("\(FloorVersioning.plural(orphans.count, "cable run")) point at a deleted AP or closet.", systemImage: "exclamationmark.triangle.fill")
                                .font(Theme.caption).foregroundStyle(Theme.warn)
                            Spacer()
                            Button("Remove") {
                                let ids = Set(orphans.map { $0.id })
                                store.updateFloor(projectId: projectId, floorId: floorId) { $0.cableRuns?.removeAll { ids.contains($0.id) } }
                            }
                            .font(Theme.caption).foregroundStyle(Theme.accent)
                        }
                    }

                    SectionTitle(title: "Closets", trailing: "\((floor.closets ?? []).count)")
                    VStack(spacing: 0) {
                        ForEach(Array((floor.closets ?? []).enumerated()), id: \.element.id) { i, c in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            Button { editCloset = c } label: { closetRow(c, project: project) }.buttonStyle(TactileStyle(scale: 0.98))
                        }
                        if (floor.closets ?? []).isEmpty {
                            Text("No closets on this floor. Tap Add closet, then tap its spot on the plan. APs can also use a closet on another floor.")
                                .font(Theme.caption).foregroundStyle(Theme.textDim).padding(12)
                        }
                    }
                    .softSurface(padding: 6)

                    if !(floor.trays ?? []).isEmpty {
                        SectionTitle(title: "Trays", trailing: "\((floor.trays ?? []).count)")
                        VStack(spacing: 0) {
                            ForEach(Array((floor.trays ?? []).enumerated()), id: \.element.id) { i, t in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                let users = runs.filter { $0.routing == .tray }.count
                                HStack {
                                    Image(systemName: "line.diagonal").foregroundStyle(Color(hex: "#6FA8FF"))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(t.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                                        Text("\(DisplayUnits.length(t.length, digits: 1)) · \(users) run\(users == 1 ? "" : "s") follow the trays")
                                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                                    }
                                    Spacer()
                                    Button(role: .destructive) {
                                        store.updateFloor(projectId: projectId, floorId: floorId) { f in
                                            f.trays?.removeAll { $0.id == t.id }
                                            if (f.trays ?? []).isEmpty {
                                                f.trays = nil
                                                for k in (f.cableRuns ?? []).indices where f.cableRuns?[k].routing == .tray { f.cableRuns?[k].routing = .auto }
                                            }
                                        }
                                    } label: { Image(systemName: "trash") }
                                    .foregroundStyle(Theme.bad)
                                }
                                .padding(10)
                                .contentShape(Rectangle())
                                .onTapGesture { selectedId = t.id }
                            }
                        }
                        .softSurface(padding: 6)
                    }

                    SectionTitle(title: "Cable runs", trailing: "\(runs.count)")
                    VStack(spacing: 0) {
                        ForEach(Array(runs.enumerated()), id: \.element.id) { i, r in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            Button { editRun = r; selectedId = r.id } label: { runRow(r, project: project, floor: floor) }
                                .buttonStyle(TactileStyle(scale: 0.98))
                        }
                        if runs.isEmpty {
                            Text("No cable runs yet.").font(Theme.caption).foregroundStyle(Theme.textDim).padding(12)
                        }
                    }
                    .softSurface(padding: 6)
                    NavigationLink(value: CableScheduleRoute(projectId: projectId)) {
                        InventoryRow(symbol: "tablecells", title: "Cable schedule for the whole site", value: "")
                    }
                    .buttonStyle(TactileStyle(scale: 0.98))
                    .softSurface(padding: 6)
                    Text("Lengths: route along the plan (right angles unless drawn), up from the rack to the tray, down to the AP, risers between floors, and the service loop. Warned at \(Int(CablePlanner.nearLimitM)) m and over \(Int(CablePlanner.permanentLinkLimitM)) m permanent link or \(Int(CablePlanner.channelLimitM)) m channel (set in Settings › Cabling).")
                        .font(Theme.caption).foregroundStyle(Theme.textFaint)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Closets and cables")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editCloset) { c in
                ClosetEditorSheet(closet: c, isNew: !(floor.closets ?? []).contains { $0.id == c.id }, projectId: projectId,
                                  onSave: { saved in saveCloset(saved) },
                                  onMove: { mode = .moveCloset(c.id) },
                                  onDelete: { deleteCloset(c.id) })
            }
            .sheet(item: $editRun) { r in
                CableRunSheet(projectId: projectId, floorId: floorId, run: r,
                              onDraw: { draft = r.waypoints; mode = .drawRoute(r.id); layers.infrastructure = true })
            }
        } else {
            Text("Floor not found").foregroundStyle(Theme.textDim)
        }
    }

    private func canvas(_ project: SiteProject, _ floor: Floor, status: [String: CableStatus]) -> some View {
        let beams = APDefaults.beamwidths(floor)
        let drawing: [Vec2]? = {
            switch mode {
            case .drawRoute, .drawTray: return draft
            default: return nil
            }
        }()
        let tapEmpty: ((Vec2) -> Void)? = mode == .idle ? nil : { p in handlePlanTap(p) }
        return BlueprintCanvas(floor: floor, library: project.materials, selectedId: selectedId, layers: $layers,
                               onTapAP: { id in
                                   if let r = (floor.cableRuns ?? []).first(where: { $0.apId == id }) { selectedId = r.id; editRun = r }
                               },
                               onTapEmpty: tapEmpty,
                               underlayImage: BlueprintImporter.image(for: floor.underlay, store: store, projectId: projectId),
                               cableStatus: status, beamwidths: beams,
                               overlay: drawing.map { pts in
                                   { ctx, vp in
                                       guard !pts.isEmpty else { return }
                                       var p = Path(); p.move(to: vp.toView(pts[0]))
                                       for q in pts.dropFirst() { p.addLine(to: vp.toView(q)) }
                                       ctx.stroke(p, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                                       for q in pts {
                                           let c = vp.toView(q)
                                           ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(Theme.accent))
                                       }
                                   }
                               },
                               onTapCloset: { id in if let c = (floor.closets ?? []).first(where: { $0.id == id }) { selectedId = id; editCloset = c } },
                               tapsGoToPlan: mode != .idle)
            .frame(height: 380)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .padding(.top, 8)
    }

    private var modeBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.tap").foregroundStyle(Theme.accent)
            Text(modeText).font(Theme.caption).foregroundStyle(Theme.text)
            Spacer()
            if mode != .placeCloset, !draft.isEmpty {
                Button("Undo") { draft.removeLast() }.font(Theme.caption)
            }
            if case .drawRoute(let id) = mode {
                Button("Done") { finishRoute(id) }.font(Theme.caption.bold())
            }
            if mode == .drawTray {
                Button("Done") { finishTray() }.font(Theme.caption.bold()).disabled(draft.count < 2)
            }
            Button("Cancel") { mode = .idle; draft = [] }.font(Theme.caption)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surfaceHigh))
    }

    private var modeText: String {
        switch mode {
        case .idle: return ""
        case .placeCloset: return "Tap where the closet is."
        case .moveCloset: return "Tap the closet's new spot."
        case .drawRoute: return "Tap the route's corners from the closet toward the AP, along the tray."
        case .drawTray: return "Tap the tray's corners along its run. Cables set to follow trays take the shortest way along it."
        }
    }

    private func handlePlanTap(_ p: Vec2) {
        switch mode {
        case .idle: break
        case .placeCloset:
            let used = (project?.floors ?? []).flatMap { ($0.closets ?? []).map { $0.id } }
            let n = (floor?.closets ?? []).count + 1
            let kind: ClosetKind = (project?.floors ?? []).contains { !($0.closets ?? []).isEmpty } ? .idf : .mdf
            editCloset = Closet(id: IDMaker.next(prefix: "cl", existing: used), name: "\(kind.short) \(floor?.level ?? 0)-\(n)",
                                kind: kind, position: p)
            mode = .idle
        case .moveCloset(let id):
            store.updateFloor(projectId: projectId, floorId: floorId) { f in
                if let i = f.closets?.firstIndex(where: { $0.id == id }) { f.closets?[i].position = p }
            }
            mode = .idle
            Haptics.success()
        case .drawRoute, .drawTray:
            draft.append(p)
        }
    }

    private func finishTray() {
        let pts = draft
        guard pts.count >= 2 else { return }
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            let used = (f.trays ?? []).map { $0.id }
            let t = CableTray(id: IDMaker.next(prefix: "tray", existing: used), name: "Tray \((f.trays ?? []).count + 1)", points: pts)
            f.trays = (f.trays ?? []) + [t]
            // Runs on automatic routes now follow the trays.
            for i in (f.cableRuns ?? []).indices where f.cableRuns?[i].routing == .auto { f.cableRuns?[i].routing = .tray }
        }
        draft = []
        mode = .idle
        layers.trays = true
        Haptics.success()
    }

    private func finishRoute(_ runId: String) {
        let pts = draft
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            if let i = f.cableRuns?.firstIndex(where: { $0.id == runId }) {
                f.cableRuns?[i].waypoints = pts
                f.cableRuns?[i].routing = pts.isEmpty ? .auto : .drawn
            }
        }
        draft = []
        mode = .idle
        Haptics.success()
    }

    private func connectAll(_ project: SiteProject, _ floor: Floor) {
        var defaults = app.settings.effective(for: project).cableDefaults()
        if floor.ceilingHeightM == nil { defaults.trayHeightM = app.settings.cableTrayHeightM }
        let new = CablePlanner.autoAssign(floor: floor, in: project, defaults: defaults)
        guard !new.isEmpty else {
            message = CablePlanner.candidateClosets(for: floor, in: project).isEmpty
                ? "Add a closet first, on this floor or another floor of the building."
                : "Every AP already has a cable run."
            return
        }
        store.updateFloor(projectId: projectId, floorId: floorId) { $0.cableRuns = ($0.cableRuns ?? []) + new }
        message = "Connected \(FloorVersioning.plural(new.count, "AP")) to their nearest closets."
        Haptics.success()
    }

    private func saveCloset(_ c: Closet) {
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            var list = f.closets ?? []
            if let i = list.firstIndex(where: { $0.id == c.id }) { list[i] = c } else { list.append(c) }
            f.closets = list
        }
        // Runs from other floors draw their riser at the closet's spot.
        store.update(projectId) { p in
            for i in p.floors.indices {
                for j in (p.floors[i].cableRuns ?? []).indices where p.floors[i].cableRuns?[j].closetId == c.id && p.floors[i].id != floorId {
                    p.floors[i].cableRuns?[j].riserPoint = c.position
                }
            }
        }
    }

    private func deleteCloset(_ id: String) {
        store.updateFloor(projectId: projectId, floorId: floorId) { $0.closets?.removeAll { $0.id == id } }
    }

    private func closetRow(_ c: Closet, project: SiteProject) -> some View {
        let served = project.floors.reduce(0) { $0 + ($1.cableRuns ?? []).filter { $0.closetId == c.id }.count }
        return HStack(spacing: 12) {
            Text(c.kind.short).font(.system(size: 11, weight: .bold)).foregroundStyle(Color(hex: "#141414"))
                .frame(width: 34, height: 26).background(RoundedRectangle(cornerRadius: 6).fill(c.kind == .mdf ? Color(hex: "#B48CFF") : Color(hex: "#6FA8FF")))
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                Text("\(FloorVersioning.plural(served, "cable run")) · \(FloorVersioning.plural((c.switches ?? []).count, "switch", "switches"))")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func runRow(_ r: CableRun, project: SiteProject, floor: Floor) -> some View {
        let ap = floor.accessPoints.first { $0.id == r.apId }
        let closet = CablePlanner.closet(for: r, floor: floor, in: project)
        let e = CablePlanner.estimate(r, floor: floor, in: project)
        return HStack(spacing: 12) {
            Circle().fill(BlueprintRenderer.cableColor(e?.status)).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(ap?.name ?? "Missing AP").font(Theme.bodyBold).foregroundStyle(Theme.text)
                Text("from \(closet.map { $0.0.name + ($0.1.id == floor.id ? "" : " (\($0.1.name))") } ?? "missing closet") · \(r.routing == .drawn ? "drawn route" : (r.routing == .tray ? "along trays" : "auto route"))")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
            if let e {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.0f m", e.channelM)).font(Theme.bodyBold).foregroundStyle(BlueprintRenderer.cableColor(e.status))
                    if e.status != .ok { Text(e.status.label).font(Theme.caption).foregroundStyle(BlueprintRenderer.cableColor(e.status)) }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: Closet editor

struct ClosetEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var closet: Closet
    let isNew: Bool
    var projectId: String = ""
    var onSave: (Closet) -> Void
    var onMove: () -> Void
    var onDelete: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $closet.name)
                    Picker("Kind", selection: $closet.kind) { ForEach(ClosetKind.allCases) { Text($0.label).tag($0) } }
                    Stepper(value: $closet.racks, in: 1...20) { ValueRow(label: "Racks", value: "\(closet.racks)") }
                    Stepper(value: $closet.rackHeightM, in: 0.2...2.5, step: 0.1) {
                        ValueRow(label: "Patch panel height", value: DisplayUnits.length(closet.rackHeightM))
                    }
                }
                .listRowBackground(Theme.glassFill)
                Section {
                    ForEach($closet.switches.withDefault([])) { $sw in
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Switch name", text: $sw.name).font(Theme.bodyBold)
                            TextField("Model", text: $sw.model)
                            Stepper(value: $sw.ports, in: 4...96, step: 4) { ValueRow(label: "Ports", value: "\(sw.ports)") }
                            Stepper(value: $sw.poeBudgetW, in: 0...2000, step: 10) { ValueRow(label: "PoE budget", value: "\(Int(sw.poeBudgetW)) W") }
                        }
                    }
                    .onDelete { idx in closet.switches?.remove(atOffsets: idx) }
                    Button {
                        let n = (closet.switches ?? []).count + 1
                        closet.switches = (closet.switches ?? []) + [ClosetSwitch(id: "\(closet.id)-sw\(n)-\(UUID().uuidString.prefix(4))", name: "\(closet.name) SW\(n)")]
                    } label: { Label("Add switch", systemImage: "plus") }
                } header: {
                    Text("Switches")
                } footer: {
                    Text("Ports and PoE budget are checked against the APs cabled to each switch.")
                }
                .listRowBackground(Theme.glassFill)
                Section("Notes") {
                    TextField("Location, access, labels", text: Binding(get: { closet.notes ?? "" }, set: { closet.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
                }
                .listRowBackground(Theme.glassFill)
                Section {
                    PhotosCard(projectId: projectId, files: closet.photoFiles ?? [], prefix: "closet_\(closet.id)",
                               onAdd: { f in closet.photoFiles = (closet.photoFiles ?? []) + [f] },
                               onDelete: { f in closet.photoFiles?.removeAll { $0 == f } })
                } footer: {
                    Text("Rack fronts, patch panels and the door label. Saved with the closet when you tap Save.")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if !isNew {
                    Section {
                        Button("Move on the plan") { onSave(closet); dismiss(); onMove() }
                        Button("Delete closet", role: .destructive) { onDelete(); dismiss() }
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
            .themedForm()
            .navigationTitle(isNew ? "New closet" : closet.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(closet); Haptics.success(); dismiss() }.bold() }
            }
        }
    }
}

extension Binding {
    /// A binding to an optional array that reads as empty when nil.
    func withDefault<T>(_ fallback: [T]) -> Binding<[T]> where Value == [T]? {
        Binding<[T]>(get: { self.wrappedValue ?? fallback }, set: { self.wrappedValue = $0 })
    }
}

// MARK: Cable run

struct CableRunSheet: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    @State var run: CableRun
    var onDraw: () -> Void

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        NavigationStack {
            Form {
                if let project, let floor {
                    let candidates = CablePlanner.candidateClosets(for: floor, in: project)
                    let ap = floor.accessPoints.first { $0.id == run.apId }
                    Section {
                        LabeledContent("Access point", value: ap?.name ?? "Missing")
                        Picker("Closet", selection: Binding(get: { run.closetId }, set: { id in
                            run.closetId = id
                            let pair = candidates.first { $0.0.id == id }
                            run.closetFloorId = pair.map { $0.1.id == floorId ? nil : $0.1.id } ?? nil
                            run.riserPoint = pair.flatMap { $0.1.id == floorId ? nil : $0.0.position }
                            run.switchId = nil
                        })) {
                            ForEach(candidates, id: \.0.id) { c, f in
                                Text(f.id == floorId ? c.name : "\(c.name) (\(f.name))").tag(c.id)
                            }
                        }
                        Picker("Route", selection: $run.routing) { ForEach(CableRouting.allCases) { Text($0.label).tag($0) } }
                        if run.routing == .drawn {
                            Button(run.waypoints.isEmpty ? "Draw the route on the plan" : "Redraw the route (\(run.waypoints.count) points)") {
                                save(); dismiss(); onDraw()
                            }
                        }
                    }
                    .listRowBackground(Theme.glassFill)

                    if let e = estimate(project, floor) {
                        Section {
                            ValueRow(label: "Along the plan", value: String(format: "%.1f m", e.horizontalM))
                            ValueRow(label: "Up and down", value: String(format: "%.1f m", e.verticalM))
                            if e.riserM > 0 { ValueRow(label: "Riser", value: String(format: "%.1f m", e.riserM)) }
                            ValueRow(label: "Service loops", value: String(format: "%.1f m", e.slackM))
                            ValueRow(label: "Permanent link", value: String(format: "%.1f m", e.permanentLinkM),
                                     valueColor: e.permanentLinkM > CablePlanner.permanentLinkLimitM ? Theme.bad : Theme.text)
                            ValueRow(label: "Channel with patch cords", value: String(format: "%.1f m", e.channelM),
                                     valueColor: BlueprintRenderer.cableColor(e.status))
                            if let w = e.warning { Text(w).font(Theme.caption).foregroundStyle(e.status == .over ? Theme.bad : Theme.warn) }
                        } header: {
                            Text("Length")
                        }
                        .listRowBackground(Theme.glassFill)
                    }

                    Section("Allowances") {
                        Stepper(value: Binding(get: { run.trayHeightM ?? floor.ceilingHeightM ?? CablePlanner.defaultTrayHeightM },
                                               set: { run.trayHeightM = $0 }), in: 2...15, step: 0.1) {
                            ValueRow(label: "Tray height", value: DisplayUnits.length(run.trayHeightM ?? floor.ceilingHeightM ?? CablePlanner.defaultTrayHeightM))
                        }
                        Stepper(value: $run.slackM, in: 0...20, step: 0.5) { ValueRow(label: "Service loops", value: String(format: "%.1f m", run.slackM)) }
                        Stepper(value: $run.patchAllowanceM, in: 0...10, step: 0.5) { ValueRow(label: "Patch cords", value: String(format: "%.1f m", run.patchAllowanceM)) }
                        TextField("Cable type", text: $run.cableType)
                    }
                    .listRowBackground(Theme.glassFill)

                    let switches = candidates.first { $0.0.id == run.closetId }?.0.switches ?? []
                    Section("Switch port") {
                        Picker("Switch", selection: Binding(get: { run.switchId ?? "" }, set: { run.switchId = $0.isEmpty ? nil : $0 })) {
                            Text("Not set").tag("")
                            ForEach(switches) { Text($0.name).tag($0.id) }
                        }
                        TextField("Port (e.g. Gi1/0/12)", text: Binding(get: { run.port ?? "" }, set: { run.port = $0.isEmpty ? nil : $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Picker("PoE", selection: Binding(get: { run.poeW ?? 30 }, set: { run.poeW = $0 })) {
                            Text("802.3af, 15.4 W").tag(15.4)
                            Text("802.3at, 30 W").tag(30.0)
                            Text("802.3bt type 3, 60 W").tag(60.0)
                            Text("802.3bt type 4, 90 W").tag(90.0)
                        }
                    }
                    .listRowBackground(Theme.glassFill)

                    Section {
                        Button("Delete cable run", role: .destructive) {
                            store.updateFloor(projectId: projectId, floorId: floorId) { $0.cableRuns?.removeAll { $0.id == run.id } }
                            dismiss()
                        }
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
            .themedForm()
            .navigationTitle("Cable run")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); Haptics.success(); dismiss() }.bold() }
            }
        }
    }

    private func estimate(_ project: SiteProject, _ floor: Floor) -> CableEstimate? {
        var f = floor
        if let i = f.cableRuns?.firstIndex(where: { $0.id == run.id }) { f.cableRuns?[i] = run }
        guard let pair = CablePlanner.closet(for: run, floor: f, in: project) else { return nil }
        return CablePlanner.estimate(run, floor: f, closet: pair.0, closetFloor: pair.1.id == f.id ? nil : pair.1)
    }

    private func save() {
        let r = run
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            var list = f.cableRuns ?? []
            if let i = list.firstIndex(where: { $0.id == r.id }) { list[i] = r } else { list.append(r) }
            f.cableRuns = list
        }
    }
}

// MARK: Site cable schedule

struct CableScheduleView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String

    var body: some View {
        if let project = store.project(projectId) {
            let rows = CablePlanner.schedule(project)
            let poe = CablePlanner.poeChecks(project, catalog: APCatalogStore.shared.models)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Chip(text: "\(rows.count) runs")
                        let over = rows.filter { $0.status == .over }.count, near = rows.filter { $0.status == .near }.count
                        if over > 0 { Chip(text: "\(over) over limit", color: Theme.bad) }
                        if near > 0 { Chip(text: "\(near) near limit", color: Theme.warn) }
                        let total = rows.reduce(0) { $0 + $1.permanentLinkM }
                        Chip(text: String(format: "%.0f m of cable", total))
                    }
                    .padding(.top, 8)
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            HStack(alignment: .top, spacing: 10) {
                                Circle().fill(BlueprintRenderer.cableColor(r.status)).frame(width: 8, height: 8).padding(.top, 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(r.ap) ← \(r.closet)").font(Theme.bodyBold).foregroundStyle(Theme.text)
                                    Text([r.floor, r.switchName, r.port].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                                }
                                Spacer()
                                Text(String(format: "%.0f m", r.channelM)).font(Theme.bodyBold).foregroundStyle(BlueprintRenderer.cableColor(r.status))
                            }
                            .padding(.horizontal, 10).padding(.vertical, 9)
                        }
                        if rows.isEmpty { Text("No cable runs in this site yet.").font(Theme.caption).foregroundStyle(Theme.textDim).padding(12) }
                    }
                    .softSurface(padding: 6)
                    if !poe.isEmpty {
                        SectionTitle(title: "Switches")
                        VStack(spacing: 0) {
                            ForEach(Array(poe.enumerated()), id: \.offset) { i, c in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(c.switchName) · \(c.closetName)").font(Theme.bodyBold).foregroundStyle(Theme.text)
                                    Text("\(c.portsUsed) of \(c.ports) ports · \(Int(c.drawW)) of \(Int(c.budgetW)) W PoE")
                                        .font(Theme.caption).foregroundStyle(c.overBudget || c.overPorts ? Theme.bad : Theme.textDim)
                                    if c.overBudget { Text("Over the PoE budget.").font(Theme.caption).foregroundStyle(Theme.bad) }
                                    if c.overPorts { Text("More runs than ports.").font(Theme.caption).foregroundStyle(Theme.bad) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 9)
                            }
                        }
                        .softSurface(padding: 6)
                    }
                    Text("The cable schedule also goes into the CSV and Excel exports.").font(Theme.caption).foregroundStyle(Theme.textFaint)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Cable schedule")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
