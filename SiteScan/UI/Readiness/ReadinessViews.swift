import SwiftUI

// RF survey readiness: the pre-export check for a floor. A map with each room marked ready,
// needs verification or incomplete; the required actions, each opening what to fix; the score
// by category; and the scanning mode the rules come from.
//
// Efficiency: SurveyReadiness runs once per render of this screen (a few milliseconds), never
// during a scan. The map is one Canvas pass over walls, rooms, openings and APs, redrawn only
// when the floor changes.

struct ReadinessRoute: Hashable { var projectId: String; var floorId: String }
struct ReadinessTargetsRoute: Hashable { var projectId: String; var floorId: String; var actionId: String }

extension ReadinessState {
    var color: Color {
        switch self {
        case .ready: return Theme.good
        case .verify: return Theme.warn
        case .incomplete: return Theme.bad
        }
    }
}

struct FloorReadinessView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var app = AppSettingsStore.shared
    let projectId: String
    let floorId: String

    @State private var openRoom: String?

    var body: some View {
        if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }) {
            let r = SurveyReadiness.evaluate(floor: floor, project: project, requireMountPhoto: app.settings.requireMountPhoto)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header(floor, r)
                    if floor.hasGeometry {
                        mapCard(floor, r)
                    }
                    ReadinessActionsCard(projectId: projectId, floorId: floorId, readiness: r, project: project, floor: floor)
                    categoriesCard(r)
                    modeCard(floor)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("RF readiness")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $openRoom) { id in RoomDetailView(projectId: projectId, floorId: floorId, roomId: id) }
        } else {
            Text("Floor not found").foregroundStyle(Theme.textDim)
        }
    }

    private func header(_ f: Floor, _ r: FloorReadiness) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(f.name.isEmpty ? "Floor" : f.name).font(Theme.title(22)).foregroundStyle(Theme.text)
                    Text("RF survey readiness · \(r.environment.title) mode").font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                Spacer()
                Chip(text: r.state.floorBadge, color: r.state.color)
            }
            HStack(spacing: 12) {
                scoreTile("RF readiness", r.score, color: r.state.color,
                          note: "Can the RF model trust this floor?")
                scoreTile("Scan completeness", r.completeness, color: Theme.accent,
                          note: "Was the space captured?")
            }
            if r.state != .ready {
                Text(r.score < SurveyReadiness.exportWarnBelow
                     ? "Below \(SurveyReadiness.exportWarnBelow)%: export still works, but OpManager's predictions for this floor rest on assumptions. The export lists them."
                     : "Usable. Confirm the items below to make the RF prediction reliable.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
        }
        .softSurface()
        .padding(.top, 8)
    }

    private func scoreTile(_ title: String, _ value: Int, color: Color, note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(title)
            Text("\(value)%").font(Theme.number(30)).foregroundStyle(color)
            Meter(fraction: Double(value) / 100, tint: color, height: 4)
            Text(note).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetSurface()
    }

    private func mapCard(_ f: Floor, _ r: FloorReadiness) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ReadinessMap(floor: f, readiness: r) { id in Haptics.tap(); openRoom = id }
                .frame(height: 300)
            HStack(spacing: 14) {
                ForEach(ReadinessState.allCases, id: \.self) { s in
                    HStack(spacing: 6) {
                        Circle().fill(s.color).frame(width: 8, height: 8)
                        Text(s.label).font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                }
            }
            Text("Tap a room to open it.").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
        }
        .softSurface()
    }

    private func categoriesCard(_ r: FloorReadiness) -> some View {
        DetailCard(title: "Score by category") {
            ForEach(r.categories) { c in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(c.category.title).font(Theme.bodyBold).foregroundStyle(c.applies ? Theme.text : Theme.textFaint)
                        Text("\(Int(c.category.weight))%").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                        Spacer()
                        Text(c.applies ? "\(Int(c.score))" : "n/a").font(Theme.mono)
                            .foregroundStyle(c.applies ? tint(c.score) : Theme.textFaint)
                    }
                    if c.applies { Meter(fraction: c.score / 100, tint: tint(c.score), height: 4) }
                    Text(c.note).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                }
            }
            Text("The weight is each category's share of the score. Categories that don't apply to this floor are left out.")
                .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
        }
    }

    private func tint(_ s: Double) -> Color { s >= 85 ? Theme.good : (s >= 70 ? Theme.warn : Theme.bad) }

    private func modeCard(_ f: Floor) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Scanning mode")
            EnvironmentPicker(selection: f.surveyEnvironment ?? .office) { e in
                store.updateFloor(projectId: projectId, floorId: floorId) { $0.surveyEnvironment = e }
            }
            Text("The mode sets what this floor needs to be RF ready. New scans of the floor start in it.")
                .font(Theme.caption).foregroundStyle(Theme.textDim)
        }
    }
}

/// The scanning modes as a list, like the scan setup.
struct EnvironmentPicker: View {
    let selection: SurveyEnvironment
    let onSelect: (SurveyEnvironment) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(SurveyEnvironment.allCases.enumerated()), id: \.element) { i, e in
                if i > 0 { Divider().overlay(Theme.hairline) }
                Button { Haptics.select(); onSelect(e) } label: {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: e.symbol).font(.system(size: 18, weight: .medium))
                            .foregroundStyle(selection == e ? Theme.accent : Theme.textDim).frame(width: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(e.title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                            Text(e.subtitle).font(Theme.caption).foregroundStyle(Theme.textDim)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: selection == e ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selection == e ? Theme.accent : Theme.textFaint)
                    }
                    .padding(12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileStyle(scale: 0.98))
            }
        }
        .softSurface(padding: 4)
    }
}

// MARK: Map

/// The floor with each room tinted by its readiness, walls with open questions dashed, and APs.
struct ReadinessMap: View {
    let floor: Floor
    let readiness: FloorReadiness
    var onRoom: (String) -> Void = { _ in }

    private struct Fit {
        var scale: Double, ox: Double, oy: Double
        func pt(_ p: Vec2) -> CGPoint { CGPoint(x: ox + p.x * scale, y: oy - p.y * scale) }
        func plan(_ c: CGPoint) -> Vec2 { Vec2((Double(c.x) - ox) / scale, (oy - Double(c.y)) / scale) }
    }

    private func fit(_ size: CGSize) -> Fit? {
        let pts = floor.walls.flatMap { [$0.start, $0.end] } + floor.rooms.flatMap { $0.polygon }
        guard let b = Bounds2D(points: pts), b.width > 0.1 || b.height > 0.1 else { return nil }
        let pad = 14.0
        let s = min((Double(size.width) - 2 * pad) / max(b.width, 0.1), (Double(size.height) - 2 * pad) / max(b.height, 0.1))
        let ox = (Double(size.width) - b.width * s) / 2 - b.min.x * s
        let oy = (Double(size.height) + b.height * s) / 2 + b.min.y * s
        return Fit(scale: s, ox: ox, oy: oy)
    }

    var body: some View {
        GeometryReader { g in
            let flagged = flaggedWalls()
            Canvas { ctx, size in
                guard let t = fit(size) else { return }
                // Rooms, tinted by state.
                for room in floor.rooms where room.polygon.count >= 3 {
                    let state = readiness.room(room.id)?.state ?? .ready
                    var path = Path()
                    path.addLines(room.polygon.map(t.pt)); path.closeSubpath()
                    ctx.fill(path, with: .color(state.color.opacity(state == .ready ? 0.16 : 0.24)))
                }
                // Walls, with open questions dashed in their colour.
                for w in floor.walls {
                    var p = Path(); p.move(to: t.pt(w.start)); p.addLine(to: t.pt(w.end))
                    let width = max(2, min(6, w.thicknessM * t.scale))
                    ctx.stroke(p, with: .color(Theme.text.opacity(0.85)), lineWidth: width)
                    if let s = flagged[w.id] {
                        ctx.stroke(p, with: .color(s.color), style: StrokeStyle(lineWidth: width + 2, dash: [5, 4]))
                    }
                }
                // Door and window gaps.
                for o in floor.openings {
                    guard let wid = o.wallId, let w = floor.walls.first(where: { $0.id == wid }), w.length > 0 else { continue }
                    let d = (w.end - w.start) * (1 / w.length)
                    var p = Path(); p.move(to: t.pt(o.center - d * (o.widthM / 2))); p.addLine(to: t.pt(o.center + d * (o.widthM / 2)))
                    let width = max(2, min(6, w.thicknessM * t.scale)) + 1
                    ctx.stroke(p, with: .color(o.kind == .window ? Theme.accent.opacity(0.7) : Theme.surface), lineWidth: width)
                }
                // Room names and their first issue.
                for room in floor.rooms where room.polygon.count >= 3 {
                    let c = t.pt(polygonCentroid(room.polygon))
                    let rr = readiness.room(room.id)
                    ctx.draw(Text(room.name).font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.text), at: c)
                    if let issue = rr?.issues.first, let s = rr?.state, s != .ready {
                        ctx.draw(Text(issue).font(.system(size: 10, weight: .medium)).foregroundColor(s.color),
                                 at: CGPoint(x: c.x, y: c.y + 14))
                    }
                }
                // APs.
                var wifi = ctx.resolve(Image(systemName: "wifi"))
                wifi.shading = .color(Theme.accent)
                for a in floor.accessPoints {
                    let c = t.pt(a.position)
                    let r: CGFloat = 11
                    let circle = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                    ctx.fill(circle, with: .color(Theme.surface))
                    ctx.stroke(circle, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1.5, dash: a.placement == .planTap ? [3, 2] : []))
                    ctx.draw(wifi, in: CGRect(x: c.x - 7, y: c.y - 6, width: 14, height: 11))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { loc in
                guard let t = fit(g.size) else { return }
                let p = t.plan(loc)
                if let room = floor.rooms.first(where: { $0.polygon.count >= 3 && pointInPolygon(p, $0.polygon) }) { onRoom(room.id) }
            }
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.bgRaised))
        .accessibilityLabel("Readiness map of \(floor.name). \(readiness.rooms.filter { $0.state != .ready }.count) room(s) need attention.")
    }

    /// Walls named by an action, with its severity (the worst when several).
    private func flaggedWalls() -> [String: ReadinessState] {
        var out: [String: ReadinessState] = [:]
        for a in readiness.actions {
            guard case .walls(let ids) = a.target, a.category == .wallMaterials || a.category == .thickness else { continue }
            for id in ids { out[id] = max(out[id] ?? .ready, a.severity) }
        }
        return out
    }
}

// MARK: Actions

struct ReadinessActionsCard: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    let readiness: FloorReadiness
    let project: SiteProject
    let floor: Floor
    var limit: Int? = nil
    @State private var confirmMaterials = false

    var body: some View {
        card
            .sheet(isPresented: $confirmMaterials) { MaterialConfirmView(projectId: projectId, floorId: floorId) }
    }

    private var card: some View {
        DetailCard(title: "Required actions", trailing: readiness.actions.isEmpty ? "none" : "\(readiness.actions.count)") {
            if readiness.actions.isEmpty {
                Label("Nothing to do. This floor is ready for RF prediction.", systemImage: "checkmark.seal.fill")
                    .font(Theme.caption).foregroundStyle(Theme.good)
            }
            let shown = limit.map { Array(readiness.actions.prefix($0)) } ?? readiness.actions
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, a in
                if i > 0 { Divider().overlay(Theme.hairline) }
                row(a)
            }
            if let limit, readiness.actions.count > limit {
                Text("and \(readiness.actions.count - limit) more").font(Theme.caption).foregroundStyle(Theme.textFaint)
            }
        }
    }

    @ViewBuilder
    private func row(_ a: ReadinessAction) -> some View {
        switch a.target {
        case .slab:
            // Set it right here.
            Menu {
                ForEach(project.materials.materials.filter { $0.use == .slab }) { m in
                    Button(m.name) { store.updateFloor(projectId: projectId, floorId: floorId) { $0.slabMaterialId = m.id } }
                }
            } label: { label(a, chevron: "chevron.up.chevron.down") }
        case .walls(let ids) where a.category == .wallMaterials && ids.count > 1:
            // Several walls: the grouped Confirm materials screen, not a list of walls one by one.
            Button { confirmMaterials = true } label: { label(a) }
                .buttonStyle(TactileStyle(scale: 0.98))
        case .rescan, .alignment:
            if case .rescan(let room?) = a.target {
                NavigationLink(value: RoomRoute(projectId: projectId, floorId: floorId, roomId: room)) { label(a) }
                    .buttonStyle(TactileStyle(scale: 0.98))
            } else {
                label(a, chevron: nil, hint: a.target == .alignment ? "Planning › Floor stacking" : "Use New scan on the floor page")
            }
        default:
            link(a)
        }
    }

    /// Opens the one thing an action names, or the list when it names several.
    @ViewBuilder
    private func link(_ a: ReadinessAction) -> some View {
        let ids = a.target.ids
        let list = ReadinessTargetsRoute(projectId: projectId, floorId: floorId, actionId: a.id)
        Group {
            switch a.target {
            case .walls:
                if ids.count == 1 { NavigationLink(value: WallRoute(projectId: projectId, floorId: floorId, wallId: ids[0])) { label(a) } }
                else { NavigationLink(value: list) { label(a) } }
            case .openings:
                if ids.count == 1 { NavigationLink(value: OpeningRoute(projectId: projectId, floorId: floorId, openingId: ids[0])) { label(a) } }
                else { NavigationLink(value: list) { label(a) } }
            case .aps:
                if ids.count == 1 { NavigationLink(value: APRoute(projectId: projectId, floorId: floorId, apId: ids[0])) { label(a) } }
                else { NavigationLink(value: list) { label(a) } }
            case .room(let r):
                NavigationLink(value: RoomRoute(projectId: projectId, floorId: floorId, roomId: r)) { label(a) }
            case .obstacles:
                NavigationLink(value: InventoryRoute(projectId: projectId, floorId: floorId, kind: .objects)) { label(a) }
            default:
                NavigationLink(value: list) { label(a) }
            }
        }
        .buttonStyle(TactileStyle(scale: 0.98))
    }

    private func label(_ a: ReadinessAction, chevron: String? = "chevron.right", hint: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(a.severity.color).frame(width: 8, height: 8).padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(a.title).font(Theme.bodyBold).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                Text(a.detail).font(Theme.caption).foregroundStyle(Theme.textDim).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let hint { Text(hint).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent) }
            }
            Spacer(minLength: 0)
            if let chevron {
                Image(systemName: chevron).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint).padding(.top, 4)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// The walls, openings or APs one action names.
struct ReadinessTargetsView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var app = AppSettingsStore.shared
    let route: ReadinessTargetsRoute

    var body: some View {
        if let project = store.project(route.projectId), let floor = project.floors.first(where: { $0.id == route.floorId }) {
            let r = SurveyReadiness.evaluate(floor: floor, project: project, requireMountPhoto: app.settings.requireMountPhoto)
            let action = r.actions.first { $0.id == route.actionId }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let action {
                        Text(action.detail).font(Theme.caption).foregroundStyle(Theme.textDim).padding(.top, 8)
                        VStack(spacing: 0) {
                            ForEach(Array(action.target.ids.enumerated()), id: \.element) { i, id in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                item(action.target, id, floor, project)
                            }
                        }
                        .softSurface(padding: 4)
                    } else {
                        Label("Done. Nothing left for this action.", systemImage: "checkmark.seal.fill")
                            .font(Theme.body).foregroundStyle(Theme.good).padding(.top, 20)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 30)
            }
            .themedBackground()
            .navigationTitle(action?.title ?? "Done")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private func item(_ t: ReadinessTarget, _ id: String, _ f: Floor, _ p: SiteProject) -> some View {
        switch t {
        case .walls:
            if let w = f.walls.first(where: { $0.id == id }) {
                NavigationLink(value: WallRoute(projectId: route.projectId, floorId: route.floorId, wallId: id)) {
                    InventoryRow(symbol: "rectangle.split.3x1", title: "Wall \(id)",
                                 value: "\(p.materials.material(w.materialId).name) · \(w.thicknessM.cm)")
                }.buttonStyle(TactileStyle(scale: 0.98))
            }
        case .openings:
            if let o = f.openings.first(where: { $0.id == id }) {
                NavigationLink(value: OpeningRoute(projectId: route.projectId, floorId: route.floorId, openingId: id)) {
                    InventoryRow(symbol: o.kind == .window ? "window.vertical.closed" : "door.left.hand.open",
                                 title: "\(o.kind.rawValue.capitalized) \(id)", value: p.materials.material(o.materialId).name)
                }.buttonStyle(TactileStyle(scale: 0.98))
            }
        case .aps:
            if let a = f.accessPoints.first(where: { $0.id == id }) {
                NavigationLink(value: APRoute(projectId: route.projectId, floorId: route.floorId, apId: id)) {
                    InventoryRow(symbol: "wifi.router", title: a.name, value: a.mountHeightM.metres)
                }.buttonStyle(TactileStyle(scale: 0.98))
            }
        default:
            EmptyView()
        }
    }
}

// MARK: Floor page and export summaries

/// One-line readiness on the floor page, opening the full check.
struct ReadinessSummaryRow: View {
    let readiness: FloorReadiness

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Theme.surfaceHigh, lineWidth: 4)
                Circle().trim(from: 0, to: CGFloat(readiness.score) / 100)
                    .stroke(readiness.state.color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(readiness.score)").font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundStyle(Theme.text)
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("RF readiness").font(Theme.bodyBold).foregroundStyle(Theme.text)
                    Chip(text: readiness.state.floorBadge, color: readiness.state.color)
                }
                Text(readiness.actions.isEmpty ? "Ready for RF prediction"
                     : "\(readiness.actions.count) action(s) · scan \(readiness.completeness)% complete")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(12)
        .contentShape(Rectangle())
    }
}

// MARK: Wall provenance

/// Where a wall's numbers come from, and the loss range per band.
struct WallProvenanceCard: View {
    let wall: Wall
    let library: MaterialLibrary

    var body: some View {
        let th = Uncertainty.thickness(wall)
        let mat = Uncertainty.material(wall, library: library)
        let loss = Uncertainty.attenuation(wall, library: library)
        let nominal = library.wallLoss(wall)
        let asm = library.assembly(wall.assemblyId)
        let maxDb = max(30, WiFiBand.allCases.map { loss.high[$0] }.max() ?? 30)
        DetailCard(title: "Where the numbers come from") {
            ValueRow(label: "Length", value: wall.length.metres)
            provenanceRow("Thickness", value: wall.thicknessM.cm, p: th,
                          range: th.range.map { "\($0.low.cm) to \($0.high.cm)" })
            provenanceRow(asm == nil ? "Material" : "Construction", value: asm?.name ?? library.material(wall.materialId).name, p: mat,
                          range: asm.map { $0.summary })
            if let asm { AssemblyCrossSection(assembly: asm).frame(height: 56) }
            Divider().overlay(Theme.hairline)
            Eyebrow("Predicted attenuation")
            ForEach(WiFiBand.allCases) { b in
                LossRangeBar(band: b, nominal: nominal[b], range: loss.range(b), maxDb: maxDb)
            }
            Text(mat.basis.isFirm && th.basis.isFirm
                 ? "From the material table at this thickness. Planning estimates, not measured RF losses."
                 : "The shaded span is what the wall could lose given what is assumed. Confirm the material or measure the thickness to narrow it.")
                .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
        }
    }

    private func provenanceRow(_ label: String, value: String, p: Provenance, range: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(Theme.body).foregroundStyle(Theme.textDim)
                Spacer()
                Text(value).font(Theme.bodyBold).foregroundStyle(Theme.text).multilineTextAlignment(.trailing)
            }
            HStack(spacing: 6) {
                Chip(text: p.basis.label, color: p.basis.isFirm ? Theme.good : (p.basis == .estimated ? Theme.warn : Theme.bad))
                Text(p.source + (range.map { " · \($0)" } ?? "")).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
        }
    }
}

/// One band's loss: a bar to the nominal value, and the possible range shaded behind it.
struct LossRangeBar: View {
    let band: WiFiBand
    let nominal: Double
    let range: ValueRange
    let maxDb: Double

    var body: some View {
        HStack(spacing: 10) {
            Text(band.label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textDim).frame(width: 56, alignment: .leading)
            GeometryReader { g in
                let w = Double(g.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surfaceHigh)
                    Capsule().fill(Theme.textFaint.opacity(0.35))
                        .frame(width: max(4, w * (range.high - range.low) / maxDb))
                        .offset(x: w * range.low / maxDb)
                    Capsule().fill(Theme.textDim)
                        .frame(width: max(4, w * min(1, nominal / maxDb)), height: 4)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(height: 8)
            Text(range.width >= 1 ? String(format: "%.0f dB (%.0f–%.0f)", nominal, range.low, range.high)
                                  : String(format: "%.0f dB", nominal))
                .font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.text)
                .frame(minWidth: 64, alignment: .trailing)
        }
    }
}
