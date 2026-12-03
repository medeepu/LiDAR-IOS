import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

// Screens for scanning a big floor in several sessions ("Add rooms"):
//   AddRoomsSheet     where to start (doorways into unscanned space), how it will line up, labels
//   FloorSessionsCard the floor page's list of sessions, gaps left, and removing one session
//   PlaceRoomsView    drag and turn new rooms into place when they couldn't be lined up
//   FloorMiniPlan     a small static drawing of the floor, rooms coloured by session
//
// Efficiency: every drawing here is a static Canvas redrawn only when its inputs change (or while
// a finger moves on the placement screen). No AR or camera work.

/// A small plan of the floor: rooms tinted by the session that added them, walls, gap markers,
/// and optionally new rooms on top (placement).
struct FloorMiniPlan: View {
    var floor: Floor
    var gaps: [FloorGap] = []
    var selectedGap: String?
    /// New rooms to draw on top, already moved into place.
    var overlayWalls: [Wall] = []
    var overlayRooms: [[Vec2]] = []
    /// Points the view keeps in frame besides the floor (fixed, so dragging doesn't rescale).
    var frame: [Vec2]? = nil
    var zoom: CGFloat = 1

    struct Fit {
        var scale: CGFloat
        var centre: Vec2
        var size: CGSize
        func pt(_ p: Vec2) -> CGPoint {
            CGPoint(x: size.width / 2 + CGFloat(p.x - centre.x) * scale, y: size.height / 2 - CGFloat(p.y - centre.y) * scale)
        }
    }

    static func fit(_ pts: [Vec2], size: CGSize, zoom: CGFloat = 1) -> Fit {
        guard let b = Bounds2D(points: pts), size.width > 0, size.height > 0 else { return Fit(scale: 20, centre: Vec2(0, 0), size: size) }
        let s = min(size.width / CGFloat(max(b.width, 1)), size.height / CGFloat(max(b.height, 1))) * 0.88 * zoom
        return Fit(scale: s, centre: (b.min + b.max) * 0.5, size: size)
    }

    var body: some View {
        GeometryReader { geo in
            let pts = frame ?? (floor.walls.flatMap { [$0.start, $0.end] } + overlayWalls.flatMap { [$0.start, $0.end] })
            let fit = Self.fit(pts, size: geo.size, zoom: zoom)
            Canvas { ctx, _ in
                for room in floor.rooms where room.polygon.count >= 3 {
                    var p = Path()
                    p.move(to: fit.pt(room.polygon[0]))
                    for q in room.polygon.dropFirst() { p.addLine(to: fit.pt(q)) }
                    p.closeSubpath()
                    let hex = FloorSessions.session(ofRoom: room.id, in: floor).map { FloorSessions.hex(forSession: $0.index) } ?? FloorSessions.palette[0]
                    ctx.fill(p, with: .color(Color(hex: hex).opacity(overlayRooms.isEmpty ? 0.22 : 0.10)))
                }
                var walls = Path()
                for w in floor.walls { walls.move(to: fit.pt(w.start)); walls.addLine(to: fit.pt(w.end)) }
                ctx.stroke(walls, with: .color(Theme.textDim.opacity(overlayRooms.isEmpty ? 0.9 : 0.6)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                for room in overlayRooms where room.count >= 3 {
                    var p = Path()
                    p.move(to: fit.pt(room[0]))
                    for q in room.dropFirst() { p.addLine(to: fit.pt(q)) }
                    p.closeSubpath()
                    ctx.fill(p, with: .color(Theme.accent.opacity(0.25)))
                }
                var nw = Path()
                for w in overlayWalls { nw.move(to: fit.pt(w.start)); nw.addLine(to: fit.pt(w.end)) }
                ctx.stroke(nw, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                for (i, g) in gaps.enumerated() {
                    let c = fit.pt(g.position)
                    let on = g.id == selectedGap
                    let r: CGFloat = on ? 11 : 8
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(on ? Theme.accent : Theme.warn))
                    ctx.draw(Text("\(i + 1)").font(.system(size: on ? 11 : 9, weight: .bold)).foregroundColor(on ? Theme.onAccent : .white), at: c)
                    // Arrow into the unscanned side.
                    let tip = CGPoint(x: c.x + CGFloat(g.outward.x) * 22, y: c.y - CGFloat(g.outward.y) * 22)
                    var a = Path(); a.move(to: CGPoint(x: c.x + CGFloat(g.outward.x) * (r + 2), y: c.y - CGFloat(g.outward.y) * (r + 2))); a.addLine(to: tip)
                    ctx.stroke(a, with: .color(on ? Theme.accent : Theme.warn), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 3]))
                }
            }
        }
    }
}

// MARK: Start sheet

struct AddRoomsSheet: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floor: Floor
    let hasFloorMap: Bool
    let onStart: (Vec2?) -> Void

    @State private var selected: String?
    @State private var areaMaps = 0
    @State private var share: IdentifiedURL?

    private var gaps: [FloorGap] { FloorGaps.find(floor) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Scan more of this floor and add the new rooms to its plan. The rooms already on the plan are never replaced; walls you see again are merged and keep their materials.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)

                    FloorMiniPlan(floor: floor, gaps: gaps, selectedGap: selected)
                        .frame(height: 220)
                        .softSurface(padding: 8)

                    SectionTitle(title: "Start from", trailing: gaps.isEmpty ? nil : "\(gaps.count) open doorway(s)")
                    VStack(spacing: 0) {
                        ForEach(Array(gaps.enumerated()), id: \.element.id) { i, g in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            row(number: "\(i + 1)", title: g.title, detail: String(format: "%.1f m wide · leads to unscanned space", g.widthM),
                                on: selected == g.id) { selected = g.id }
                        }
                        if !gaps.isEmpty { Divider().overlay(Theme.hairline) }
                        row(number: "…", title: "Somewhere else", detail: gaps.isEmpty
                                ? "No doorway on the plan leads to unscanned space, so start at the edge of what you scanned."
                                : "Start at another spot next to rooms already scanned.",
                            on: selected == "elsewhere") { selected = "elsewhere" }
                    }
                    .softSurface(padding: 4)

                    SectionTitle(title: "How it lines up")
                    VStack(alignment: .leading, spacing: 10) {
                        step("scope", hasFloorMap || areaMaps > 0
                             ? "First the app recognises the place from the saved map of the floor\(areaMaps > 0 ? " (\(areaMaps) area map(s) from earlier sessions)" : ""). Point the camera at the room you came from for a few seconds."
                             : "This floor has no saved map of the space, so the app matches walls instead.")
                        step("square.split.2x1", "If that doesn't work, stand in the doorway and scan a few metres of the room you came from before going in. Those walls and the door are matched with the plan when you finish.")
                        step("qrcode", (floor.anchors ?? []).isEmpty
                             ? "Optional: stick printed doorframe labels where sessions meet. Any label seen in two sessions lines them up exactly. Labels are read while device detection is on in Settings."
                             : "\((floor.anchors ?? []).count) doorframe label(s) on this floor. Look at one during the scan and it lines the session up exactly.")
                        step("hand.draw", "If none of these works, you drag and turn the new rooms into place before they're added.")
                    }
                    .softSurface()

                    Button { printLabels() } label: { Label("Print doorframe labels", systemImage: "qrcode") }
                        .buttonStyle(GhostButtonStyle())

                    Button("Start scanning") {
                        let near = gaps.first { $0.id == selected }?.position
                        onStart(near)
                        dismiss()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(selected == nil)
                    .opacity(selected == nil ? 0.45 : 1)
                    Text("Each session is saved as a new version of the floor, and can be removed on its own later.")
                        .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 30)
            }
            .themedBackground()
            .navigationTitle("Add rooms")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                areaMaps = FloorMapStore.areaRecords(for: floor, projectId: projectId, store: store).count
                if selected == nil { selected = gaps.count == 1 ? gaps[0].id : (gaps.isEmpty ? "elsewhere" : nil) }
            }
            .sheet(item: $share) { s in ShareSheet(items: [s.url]) }
        }
    }

    private func row(number: String, title: String, detail: String, on: Bool, tap: @escaping () -> Void) -> some View {
        Button { Haptics.select(); tap() } label: {
            HStack(spacing: 12) {
                Text(number).font(.system(size: 12, weight: .bold)).foregroundStyle(on ? Theme.onAccent : Theme.text)
                    .frame(width: 26, height: 26).background(Circle().fill(on ? Theme.accent : Theme.hairline))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                    Text(detail).font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                Spacer()
                if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent) }
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileStyle(scale: 0.98))
    }

    private func step(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 22)
            Text(text).font(Theme.caption).foregroundStyle(Theme.textDim)
        }
    }

    private func printLabels() {
        let existing = Set((store.project(projectId)?.floors ?? []).flatMap { ($0.anchors ?? []).map { $0.id } })
        var ids: [String] = []
        var taken = existing
        for _ in 0..<12 {
            let id = AnchorMarker.make(existing: taken)
            taken.insert(id)
            ids.append(id)
        }
        share = AnchorLabels.file(ids, floor: floor.name, site: store.project(projectId)?.name ?? "").map(IdentifiedURL.init)
    }
}

/// A4 sheet of doorframe labels: QR code, label ID, floor and site. 12 per sheet, larger than AP
/// labels so they read from a couple of metres away.
enum AnchorLabels {
    static func qr(_ id: String, side: CGFloat) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(AnchorMarker.qrPayload(id).utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let scale = max(1, (side * 3) / out.extent.width)
        let big = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(big, from: big.extent) else { return nil }
        return UIImage(cgImage: cg, scale: 3, orientation: .up)
    }

    static func pdf(_ ids: [String], floor: String, site: String) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let cols = 3, rows = 4, margin: CGFloat = 28
        let w = (page.width - 2 * margin) / CGFloat(cols), h = (page.height - 2 * margin) / CGFloat(rows)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            for (n, id) in ids.enumerated() {
                if n % (cols * rows) == 0 { ctx.beginPage() }
                let k = n % (cols * rows)
                let cell = CGRect(x: margin + CGFloat(k % cols) * w, y: margin + CGFloat(k / cols) * h, width: w, height: h).insetBy(dx: 6, dy: 6)
                UIColor.lightGray.setStroke()
                UIBezierPath(roundedRect: cell, cornerRadius: 6).stroke()
                let side = min(cell.width - 24, cell.height - 64)
                qr(id, side: side)?.draw(in: CGRect(x: cell.midX - side / 2, y: cell.minY + 10, width: side, height: side))
                let para = NSMutableParagraphStyle(); para.alignment = .center
                func draw(_ s: String, _ y: CGFloat, _ font: UIFont, _ color: UIColor = .black) {
                    (s as NSString).draw(in: CGRect(x: cell.minX + 4, y: cell.minY + y, width: cell.width - 8, height: font.lineHeight + 2),
                                         withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
                }
                draw(id, side + 16, .monospacedSystemFont(ofSize: 12, weight: .bold))
                draw("Doorframe label · \(floor)", side + 34, .systemFont(ofSize: 9), .darkGray)
                draw(site, side + 47, .systemFont(ofSize: 8), .gray)
            }
        }
    }

    static func file(_ ids: [String], floor: String, site: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Doorframe labels.pdf")
        do { try pdf(ids, floor: floor, site: site).write(to: url, options: .atomic); return url } catch { return nil }
    }
}

// MARK: Floor page card

struct FloorSessionsCard: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floor: Floor
    var onAddRooms: () -> Void

    @State private var removing: ScanSessionRecord?
    @State private var message: String?

    var body: some View {
        let sessions = floor.scanSessions ?? []
        let gaps = FloorGaps.find(floor)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow("Scan sessions")
                Spacer()
                Chip(text: gaps.isEmpty ? "No open doorways" : "\(gaps.count) open doorway(s)", color: gaps.isEmpty ? Theme.good : Theme.warn)
            }
            FloorMiniPlan(floor: floor, gaps: gaps)
                .frame(height: 150)
                .allowsHitTesting(false)
            if sessions.count > 1 {
                VStack(spacing: 0) {
                    ForEach(Array(sessions.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Divider().overlay(Theme.hairline) }
                        HStack(spacing: 10) {
                            Circle().fill(Color(hex: FloorSessions.hex(forSession: s.index))).frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(s.title) · \(FloorVersioning.plural(s.roomIds.count, "room"))").font(Theme.bodyBold).foregroundStyle(Theme.text)
                                Text("\(s.at.formatted(date: .abbreviated, time: .shortened)) · \(s.lineUp.title)"
                                     + ((s.sharedWalls ?? 0) > 0 ? " · \(s.sharedWalls!) shared wall(s)" : ""))
                                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                            }
                            Spacer()
                            if s.index > 1 {
                                Menu {
                                    Button(role: .destructive) { removing = s } label: { Label("Remove this session's rooms", systemImage: "trash") }
                                } label: {
                                    Image(systemName: "ellipsis").foregroundStyle(Theme.textDim).frame(width: 30, height: 30)
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }
            } else {
                Text(gaps.isEmpty
                     ? "Scanned in one session. Use Add rooms to scan more of a large floor later."
                     : "Doorways lead to space that isn't scanned yet. Add rooms continues from one of them, another hour or another day.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            if let message { Text(message).font(Theme.caption).foregroundStyle(Theme.textDim) }
            if ScanSupport.isSupported {
                Button { onAddRooms() } label: { Label("Add rooms", systemImage: "plus.square.dashed") }
                    .buttonStyle(GhostButtonStyle())
            }
        }
        .softSurface()
        .confirmSheet(item: $removing) { s in
            ConfirmSpec(title: "Remove \(s.title)?",
                        message: "Its \(FloorVersioning.plural(s.roomIds.count, "room")), walls, doors and objects come off the plan. Other sessions, APs and shared walls stay. The floor as it is now is kept in version history.",
                        confirmLabel: "Remove rooms") {
                remove(s)
            }
        }
    }

    private func remove(_ s: ScanSessionRecord) {
        if store.hasDraft(floor) { _ = store.saveVersion(projectId: projectId, floorId: floor.id, kind: .edit, label: "Before removing \(s.title)") }
        store.updateFloor(projectId: projectId, floorId: floor.id) { f in f = FloorSessions.removing(session: s.index, from: f) }
        let v = store.saveVersion(projectId: projectId, floorId: floor.id, kind: .edit, label: "Removed \(s.title)")
        message = "Removed \(s.title)." + (v.map { " Saved as \($0.title)." } ?? "")
    }
}

// MARK: Placing by hand

struct PlaceRoomsView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject var session: FloorScanSession
    let pending: PendingPlacement

    @State private var t: PlanTransform
    @State private var drag: CGSize = .zero
    @State private var turn: Angle = .zero
    @State private var zoom: CGFloat = 1
    @State private var confirmLeaveOut = false
    @State private var note: String?

    init(session: FloorScanSession, pending: PendingPlacement) {
        self._session = ObservedObject(wrappedValue: session)
        self.pending = pending
        self._t = State(initialValue: pending.guess)
    }

    /// Centre of the new rooms in their own coordinates (they turn about it).
    private var pivot: Vec2 {
        let pts = pending.part.walls.flatMap { [$0.start, $0.end] }
        guard let b = Bounds2D(points: pts) else { return Vec2(0, 0) }
        return (b.min + b.max) * 0.5
    }

    /// The placement with the finger's drag and turn so far.
    private func current(scale: CGFloat) -> PlanTransform {
        var x = t
        if turn != .zero { x = Self.turned(x, by: -turn.radians, about: x.apply(pivot)) }
        x.offset = x.offset + Vec2(Double(drag.width / scale), Double(-drag.height / scale))
        return x
    }

    static func turned(_ t: PlanTransform, by a: Double, about c: Vec2) -> PlanTransform {
        let r = PlanTransform(rotationRad: a)
        var step = r
        step.offset = c - r.apply(c)
        return t.then(step)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("Drag the new rooms (blue) into place with one finger and turn them with two. Line the doorway you came through up with the one on the plan, then tap Snap.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Label(String(pending.reason.prefix(1).uppercased() + pending.reason.dropFirst()) + ".", systemImage: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                GeometryReader { geo in
                    let framePts = pending.old.walls.flatMap { [$0.start, $0.end] }
                        + pending.part.walls.flatMap { [pending.guess.apply($0.start), pending.guess.apply($0.end)] }
                    let fit = FloorMiniPlan.fit(framePts, size: geo.size, zoom: zoom)
                    let live = current(scale: fit.scale)
                    FloorMiniPlan(floor: pending.old, gaps: FloorGaps.find(pending.old),
                                  overlayWalls: pending.part.walls.map { w in var x = w; x.start = live.apply(w.start); x.end = live.apply(w.end); return x },
                                  overlayRooms: pending.part.rooms.map { $0.polygon.map(live.apply) },
                                  frame: framePts, zoom: zoom)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 2)
                                .onChanged { drag = $0.translation }
                                .onEnded { _ in t = current(scale: fit.scale); drag = .zero }
                                .simultaneously(with: RotationGesture()
                                    .onChanged { turn = $0 }
                                    .onEnded { _ in t = current(scale: fit.scale); turn = .zero; drag = .zero })
                        )
                }
                .softSurface(padding: 6)

                HStack(spacing: 8) {
                    tool("rotate.left", "90°") { t = Self.turned(t, by: .pi / 2, about: t.apply(pivot)) }
                    tool("rotate.right", "90°") { t = Self.turned(t, by: -.pi / 2, about: t.apply(pivot)) }
                    tool("arrow.counterclockwise", "2°") { t = Self.turned(t, by: 2 * .pi / 180, about: t.apply(pivot)) }
                    tool("arrow.clockwise", "2°") { t = Self.turned(t, by: -2 * .pi / 180, about: t.apply(pivot)) }
                    tool("minus.magnifyingglass", "") { zoom = max(0.5, zoom / 1.4) }
                    tool("plus.magnifyingglass", "") { zoom = min(6, zoom * 1.4) }
                }
                Button {
                    let snapped = WallFit.snap(new: pending.part.walls, old: pending.old.walls, from: t)
                    note = snapped == t ? "Nothing close enough to snap to. Move the rooms nearer to matching walls first." : "Snapped onto the nearest walls."
                    withAnimation(.easeOut(duration: 0.2)) { t = snapped }
                    Haptics.select()
                } label: { Label("Snap to walls", systemImage: "square.split.2x1") }
                .buttonStyle(GhostButtonStyle())
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(Theme.textDim) }
                Button("Add the rooms here") { session.confirmPlacement(t, store: store) }
                    .buttonStyle(PrimaryButtonStyle())
                Button("Leave these rooms out", role: .destructive) { confirmLeaveOut = true }
                    .font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 16)
            .themedBackground()
            .navigationTitle("Place the new rooms")
            .navigationBarTitleDisplayMode(.inline)
            .confirmSheet(isPresented: $confirmLeaveOut) {
                ConfirmSpec(title: "Leave these rooms out?",
                            message: "The floor stays as it is and this session's scan is discarded.",
                            confirmLabel: "Leave out") { session.leaveOutPlacement(store: store) }
            }
        }
    }

    private func tool(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.select(); action() } label: {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                if !label.isEmpty { Text(label).font(.system(size: 9, weight: .bold)) }
            }
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.glassFill)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline)))
        }
        .buttonStyle(TactileStyle())
    }
}

/// Shows the placement screen for a session finished outside the scan screen, and reports back
/// once the rooms are added or left out.
struct PlaceRoomsHost: View {
    @ObservedObject var session: FloorScanSession
    var onDone: () -> Void

    var body: some View {
        Group {
            if let p = session.placement {
                PlaceRoomsView(session: session, pending: p)
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(session.finishStep ?? "Adding the rooms…").font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .themedBackground()
            }
        }
        .onChange(of: session.state) { _, s in
            switch s {
            case .finished, .failed: onDone()
            default: break
            }
        }
    }
}
