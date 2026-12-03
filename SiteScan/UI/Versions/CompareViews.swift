import SwiftUI

// Compare two versions of a floor (or a version with the current plan): overlay, side by
// side, and a change list that links to each object.

struct CompareRoute: Hashable {
    var projectId: String
    var floorId: String
    var older: Int
    /// Nil compares with the current plan, including unsaved changes.
    var newer: Int?
}

enum DiffColors {
    static let added = Color(hex: "#47D6A0")
    static let removed = Color(hex: "#FF6B6B")
    static let changed = Color(hex: "#F2B04A")
    static let ghost = Color.white.opacity(0.35)

    static func color(_ s: DiffStatus) -> Color {
        switch s {
        case .added: return added
        case .removed: return removed
        case .moved, .changed: return changed
        case .unchanged: return Theme.textFaint
        }
    }
}

/// Paints diff highlights over a plan.
enum DiffPainter {
    enum Side { case old, new, overlay }

    static func draw(_ ctx: inout GraphicsContext, vp: BlueprintViewport, diff: PlanDiff, old: Floor, new: Floor, side: Side) {
        func line(_ a: Vec2, _ b: Vec2, _ color: Color, width: CGFloat, dash: [CGFloat] = []) {
            var p = Path(); p.move(to: vp.toView(a)); p.addLine(to: vp.toView(b))
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
        }
        func ring(_ c: Vec2, _ color: Color, r: CGFloat = 13, dash: [CGFloat] = []) {
            let v = vp.toView(c)
            ctx.stroke(Path(ellipseIn: CGRect(x: v.x - r, y: v.y - r, width: r * 2, height: r * 2)), with: .color(color),
                       style: StrokeStyle(lineWidth: 2.2, dash: dash))
        }
        func outline(_ pts: [Vec2], _ color: Color, dash: [CGFloat] = []) {
            guard pts.count >= 3 else { return }
            ctx.stroke(BlueprintRenderer.polygonPath(pts, vp), with: .color(color), style: StrokeStyle(lineWidth: 1.8, dash: dash))
        }
        let oldWalls = Dictionary(old.walls.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newWalls = Dictionary(new.walls.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let oldAPs = Dictionary(old.accessPoints.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newAPs = Dictionary(new.accessPoints.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let oldRooms = Dictionary(old.rooms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newRooms = Dictionary(new.rooms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let oldOpen = Dictionary(old.openings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newOpen = Dictionary(new.openings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let oldObj = Dictionary(old.obstacles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newObj = Dictionary(new.obstacles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let oldCl = Dictionary((old.closets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newCl = Dictionary((new.closets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        for item in diff.items where item.status != .unchanged {
            let color = DiffColors.color(item.status)
            // What to draw from the older plan, and from the newer one, on this side.
            let showOld = (side == .old && item.status != .added) || (side == .overlay && item.status != .added)
            let showNew = (side == .new || side == .overlay) && item.status != .removed
            // In the overlay, an old position of something that still exists is a faint ghost.
            let oldColor = side == .overlay && item.status != .removed ? DiffColors.ghost : color
            let oldDash: [CGFloat] = side == .overlay ? [5, 4] : []
            switch item.kind {
            case .wall:
                if showOld, let id = item.oldId, let w = oldWalls[id] { line(w.start, w.end, oldColor.opacity(0.9), width: 3.5, dash: oldDash) }
                if showNew, let id = item.newId, let w = newWalls[id] { line(w.start, w.end, color.opacity(0.55), width: max(6, CGFloat(w.thicknessM) * vp.scale + 5)) }
            case .ap:
                if showOld, let id = item.oldId, let a = oldAPs[id] { ring(a.position, oldColor, dash: oldDash) }
                if showNew, let id = item.newId, let a = newAPs[id] { ring(a.position, color, r: 15) }
                if side == .overlay, item.status == .moved, let o = item.oldId.flatMap({ oldAPs[$0] }), let n = item.newId.flatMap({ newAPs[$0] }) {
                    line(o.position, n.position, color.opacity(0.8), width: 1.2, dash: [3, 3])
                }
            case .room:
                if showOld, let id = item.oldId, let r = oldRooms[id] { outline(r.polygon, oldColor, dash: oldDash) }
                if showNew, let id = item.newId, let r = newRooms[id] { outline(r.polygon, color) }
            case .opening:
                if showOld, let id = item.oldId, let o = oldOpen[id] { ring(o.center, oldColor, r: 8, dash: oldDash) }
                if showNew, let id = item.newId, let o = newOpen[id] { ring(o.center, color, r: 9) }
            case .object:
                if showOld, let id = item.oldId, let o = oldObj[id] { outline(o.outline, oldColor, dash: oldDash) }
                if showNew, let id = item.newId, let o = newObj[id] { outline(o.outline, color) }
            case .closet:
                if showOld, let id = item.oldId, let c = oldCl[id] { ring(c.position, oldColor, r: 12, dash: oldDash) }
                if showNew, let id = item.newId, let c = newCl[id] { ring(c.position, color, r: 13) }
            case .cable:
                break   // cable routes are drawn by the plan itself
            }
        }
    }
}

struct VersionCompareView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    @State var older: Int
    @State var newer: Int?

    enum Mode: String, CaseIterable, Identifiable { case overlay = "Overlay", sideBySide = "Side by side", list = "Changes"; var id: String { rawValue } }
    @State private var mode: Mode = .overlay
    @State private var layers: BlueprintLayers = {
        var l = BlueprintLayers()
        l.labels = false; l.dimensions = false; l.grid = false
        return l
    }()
    @State private var oldLayers: BlueprintLayers = {
        var l = BlueprintLayers()
        l.labels = false; l.dimensions = false; l.grid = false
        return l
    }()
    @State private var kindFilter: DiffObjectKind?

    init(projectId: String, floorId: String, older: Int, newer: Int?) {
        self.projectId = projectId
        self.floorId = floorId
        _older = State(initialValue: older)
        _newer = State(initialValue: newer)
    }

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    private func plan(_ n: Int?) -> Floor? {
        guard let f = floor else { return nil }
        guard let n else { return f }
        return store.snapshot(projectId: projectId, floorId: floorId, number: n).map { FloorVersioning.restore($0, onto: f) }
    }

    private func title(_ n: Int?) -> String { n.map { "v\($0)" } ?? "Current plan" }

    var body: some View {
        if let project, let floor, let a = plan(older), let b = plan(newer) {
            let diff = PlanDiffer.diff(old: a, new: b, library: project.materials)
            let bounds = Bounds2D(points: a.allPoints + b.allPoints)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    pickers(floor)
                    Picker("View", selection: $mode) { ForEach(Mode.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented)
                    legend(diff)
                    switch mode {
                    case .overlay:
                        BlueprintCanvas(floor: b, library: project.materials, layers: $layers, showsMinimap: false,
                                        overlay: { ctx, vp in DiffPainter.draw(&ctx, vp: vp, diff: diff, old: a, new: b, side: .overlay) },
                                        fitBounds: bounds)
                            .frame(height: 420)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        Text("The newer plan, with removed objects in red, added in green, moved or changed in amber. Dashed grey shows where moved objects were.")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                    case .sideBySide:
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) {
                                side(title(older), floor: a, layers: $oldLayers, diff: diff, a: a, b: b, side: .old, bounds: bounds, project: project)
                                side(title(newer), floor: b, layers: $layers, diff: diff, a: a, b: b, side: .new, bounds: bounds, project: project)
                            }
                            .frame(minWidth: 700)
                            VStack(spacing: 10) {
                                side(title(older), floor: a, layers: $oldLayers, diff: diff, a: a, b: b, side: .old, bounds: bounds, project: project)
                                side(title(newer), floor: b, layers: $layers, diff: diff, a: a, b: b, side: .new, bounds: bounds, project: project)
                            }
                        }
                    case .list:
                        changeList(diff)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Compare \(floor.name)")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            Text("One of these versions can't be read on this phone.").foregroundStyle(Theme.textDim).padding()
        }
    }

    private func side(_ title: String, floor: Floor, layers: Binding<BlueprintLayers>, diff: PlanDiff, a: Floor, b: Floor,
                      side: DiffPainter.Side, bounds: Bounds2D?, project: SiteProject) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Theme.mono).foregroundStyle(Theme.accent)
            BlueprintCanvas(floor: floor, library: project.materials, layers: layers, showsControls: false, showsMinimap: false,
                            overlay: { ctx, vp in DiffPainter.draw(&ctx, vp: vp, diff: diff, old: a, new: b, side: side) },
                            fitBounds: bounds)
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func pickers(_ floor: Floor) -> some View {
        let versions = (floor.versions ?? []).sorted { $0.number > $1.number }
        return HStack(spacing: 10) {
            Menu {
                ForEach(versions) { v in Button("\(v.title) · \(v.label)") { older = v.number } }
            } label: { pickerLabel("From", title(older)) }
            Image(systemName: "arrow.right").foregroundStyle(Theme.textFaint)
            Menu {
                Button("Current plan") { newer = nil }
                ForEach(versions) { v in Button("\(v.title) · \(v.label)") { newer = v.number } }
            } label: { pickerLabel("To", title(newer)) }
        }
        .padding(.top, 8)
    }

    private func pickerLabel(_ caption: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption).font(Theme.caption).foregroundStyle(Theme.textFaint)
            HStack(spacing: 4) {
                Text(value).font(Theme.bodyBold).foregroundStyle(Theme.text)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textFaint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.glassFill))
    }

    private func legend(_ diff: PlanDiff) -> some View {
        HStack(spacing: 8) {
            Chip(text: "\(diff.count(.added)) added", color: DiffColors.added)
            Chip(text: "\(diff.count(.removed)) removed", color: DiffColors.removed)
            Chip(text: "\(diff.count(.moved) + diff.count(.changed)) moved or changed", color: DiffColors.changed)
        }
    }

    @ViewBuilder
    private func changeList(_ diff: PlanDiff) -> some View {
        let changed = diff.changed.filter { kindFilter == nil || $0.kind == kindFilter }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FilterChip(text: "All", selected: kindFilter == nil) { kindFilter = nil }
                ForEach(DiffObjectKind.allCases) { k in
                    let n = diff.changed.filter { $0.kind == k }.count
                    if n > 0 { FilterChip(text: "\(k.label) \(n)", selected: kindFilter == k) { kindFilter = k } }
                }
            }
        }
        if changed.isEmpty {
            Text("No differences between these two plans.").font(Theme.body).foregroundStyle(Theme.textDim)
                .frame(maxWidth: .infinity, alignment: .leading).softSurface()
        } else {
            VStack(spacing: 0) {
                ForEach(Array(changed.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { Divider().overlay(Theme.hairline) }
                    linkedRow(item)
                }
            }
            .softSurface(padding: 6)
            if newer != nil {
                Text("Objects open in their current state. Compare with the current plan to follow every link.")
                    .font(Theme.caption).foregroundStyle(Theme.textFaint)
            }
        }
    }

    private func changeRow(_ item: DiffItem, linked: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(DiffColors.color(item.status)).frame(width: 8, height: 8).padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                    Chip(text: item.status.label, color: DiffColors.color(item.status))
                }
                if !item.detail.isEmpty { Text(item.detail).font(Theme.caption).foregroundStyle(Theme.textDim).multilineTextAlignment(.leading) }
                Text(item.kind.singular).font(Theme.caption).foregroundStyle(Theme.textFaint)
            }
            Spacer(minLength: 0)
            if linked { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint).padding(.top, 4) }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    /// A change row that opens the object's screen in the live floor, when it still exists there.
    @ViewBuilder
    private func linkedRow(_ item: DiffItem) -> some View {
        let f = floor
        let id = item.status == .removed ? nil : item.newId
        switch item.kind {
        case .wall where id != nil && f?.walls.contains(where: { $0.id == id }) == true:
            NavigationLink(value: WallRoute(projectId: projectId, floorId: floorId, wallId: id!)) { changeRow(item, linked: true) }
                .buttonStyle(TactileStyle(scale: 0.98))
        case .ap where id != nil && f?.accessPoints.contains(where: { $0.id == id }) == true:
            NavigationLink(value: APRoute(projectId: projectId, floorId: floorId, apId: id!)) { changeRow(item, linked: true) }
                .buttonStyle(TactileStyle(scale: 0.98))
        case .room where id != nil && f?.rooms.contains(where: { $0.id == id }) == true:
            NavigationLink(value: RoomRoute(projectId: projectId, floorId: floorId, roomId: id!)) { changeRow(item, linked: true) }
                .buttonStyle(TactileStyle(scale: 0.98))
        case .opening where id != nil && f?.openings.contains(where: { $0.id == id }) == true:
            NavigationLink(value: OpeningRoute(projectId: projectId, floorId: floorId, openingId: id!)) { changeRow(item, linked: true) }
                .buttonStyle(TactileStyle(scale: 0.98))
        case .closet, .cable:
            NavigationLink(value: InfraRoute(projectId: projectId, floorId: floorId)) { changeRow(item, linked: true) }
                .buttonStyle(TactileStyle(scale: 0.98))
        default:
            changeRow(item, linked: false)
        }
    }
}
