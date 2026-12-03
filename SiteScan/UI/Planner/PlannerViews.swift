import SwiftUI

// Phase 3 screens: coverage and the auto-planner, plan results, channel and power plan,
// no-AP zones, the floor stack (slabs, ceilings) and floor alignment.

struct PlannerRoute: Hashable { var projectId: String; var floorId: String }
struct PlanResultRoute: Hashable { var projectId: String; var floorId: String; var planId: String }
struct ChannelPlanRoute: Hashable { var projectId: String }
struct ZonesRoute: Hashable { var projectId: String; var floorId: String }
struct FloorStackRoute: Hashable { var projectId: String }
struct FloorAlignRoute: Hashable { var projectId: String; var floorId: String }

extension View {
    func plannerDestinations() -> some View {
        self
            .navigationDestination(for: PlannerRoute.self) { r in PlannerView(projectId: r.projectId, floorId: r.floorId) }
            .navigationDestination(for: PlanResultRoute.self) { r in PlanResultView(projectId: r.projectId, floorId: r.floorId, planId: r.planId) }
            .navigationDestination(for: ChannelPlanRoute.self) { r in ChannelPlanView(projectId: r.projectId) }
            .navigationDestination(for: ZonesRoute.self) { r in ZonesView(projectId: r.projectId, floorId: r.floorId) }
            .navigationDestination(for: FloorStackRoute.self) { r in FloorStackView(projectId: r.projectId) }
            .navigationDestination(for: FloorAlignRoute.self) { r in FloorAlignView(projectId: r.projectId, floorId: r.floorId) }
    }
}

/// Stop flag shared with a background planner run.
final class PlannerStop: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func stop() { lock.lock(); value = true; lock.unlock() }
}

/// Room fills (pass, near, fail), weakest spots and suggested APs over a plan.
enum PlannerPainter {
    static let pass = Color(hex: "#4ADE80"), near = Color(hex: "#FBBF24"), fail = Color(hex: "#F87171")

    static func color(_ r: RoomCoverage) -> Color { r.pass ? pass : (r.share >= 0.8 ? near : fail) }

    static func draw(_ ctx: inout GraphicsContext, vp: BlueprintViewport, floor: Floor, result: CoverageResult?,
                     suggested: [AccessPoint] = [], selectedRoomId: String? = nil) {
        if let result {
            for rc in result.rooms {
                let poly = floor.rooms.first { $0.id == rc.roomId }?.polygon ?? (rc.roomId == "floor" ? FloorOutlineBuilder.build(floor: floor).polygon : [])
                guard poly.count >= 3 else { continue }
                let path = BlueprintRenderer.polygonPath(poly, vp)
                ctx.fill(path, with: .color(color(rc).opacity(rc.roomId == selectedRoomId ? 0.32 : 0.16)))
                if rc.roomId == selectedRoomId { ctx.stroke(path, with: .color(color(rc)), lineWidth: 2) }
                for w in rc.weakest {
                    let c = vp.toView(w.position)
                    var x = Path()
                    x.move(to: CGPoint(x: c.x - 4, y: c.y - 4)); x.addLine(to: CGPoint(x: c.x + 4, y: c.y + 4))
                    x.move(to: CGPoint(x: c.x - 4, y: c.y + 4)); x.addLine(to: CGPoint(x: c.x + 4, y: c.y - 4))
                    ctx.stroke(x, with: .color(fail), lineWidth: 1.6)
                }
            }
        }
        for (i, ap) in suggested.enumerated() {
            let c = vp.toView(ap.position)
            let r: CGFloat = 9
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(Theme.accent.opacity(0.85)))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r - 4, y: c.y - r - 4, width: (r + 4) * 2, height: (r + 4) * 2)),
                       with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1.4, dash: [3, 3]))
            let t = ctx.resolve(Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundColor(Theme.onAccent))
            ctx.draw(t, at: c, anchor: .center)
        }
    }
}

// MARK: Planner home

struct PlannerView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var catalog = APCatalogStore.shared
    @ObservedObject private var app = AppSettingsStore.shared
    let projectId: String
    let floorId: String

    @State private var settings = PlannerSettings()
    @State private var configured = false
    @State private var current: CoverageResult?
    @State private var computing = false
    @State private var running = false
    @State private var progressText = ""
    @State private var stopFlag: PlannerStop?
    @State private var picking = false
    @State private var openPlan: String?
    @State private var compare: Set<String> = []
    @State private var showCompare = false
    @State private var layers: BlueprintLayers = { var l = BlueprintLayers(); l.dimensions = false; l.grid = false; return l }()
    @State private var message: String?

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        if let project, let floor {
            let _ = SiteUnits.apply(project)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    canvas(project, floor)
                    currentCard(floor)
                    setupCard(project, floor)
                    if let message { Label(message, systemImage: "info.circle").font(Theme.caption).foregroundStyle(Theme.textDim) }
                    plansCard(floor)
                    toolsCard(project, floor)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Coverage plan")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if !configured { configure(project, floor); configured = true }
                refresh()
            }
            .sheet(isPresented: $picking) {
                APModelPickerSheet(selectedId: settings.catalogId) { m in settings.catalogId = m?.id }
            }
            .sheet(isPresented: $showCompare) {
                PlanCompareSheet(plans: (floor.plans ?? []).filter { compare.contains($0.id) })
            }
            .navigationDestination(item: $openPlan) { id in PlanResultView(projectId: projectId, floorId: floorId, planId: id) }
        } else {
            Text("Floor not found").foregroundStyle(Theme.textDim)
        }
    }

    private func configure(_ p: SiteProject, _ f: Floor) {
        let s = app.settings.effective(for: p)
        if let m = APCatalog.match(vendor: s.apVendor, model: s.apModel, in: catalog.models) { settings.catalogId = m.id }
        else if let fav = s.favouriteModels.first { settings.catalogId = fav }
        settings.mounting = s.apMounting
        settings.mountHeightM = min(s.apMountHeightM, max(2, (f.ceilingHeightM ?? 30) - 0.1))
        settings.cableAware = !CablePlanner.candidateClosets(for: f, in: p).isEmpty
    }

    private func refresh() {
        guard let p = project, let f = floor, f.hasGeometry || !f.rooms.isEmpty else { return }
        computing = true
        let models = catalog.models
        Task.detached(priority: .userInitiated) {
            let r = CoverageModel(project: p, catalog: models).coverage(floor: f)
            await MainActor.run { current = r; computing = false }
        }
    }

    private func canvas(_ p: SiteProject, _ f: Floor) -> some View {
        BlueprintCanvas(floor: f, library: p.materials, layers: $layers, showsMinimap: false,
                        beamwidths: APDefaults.beamwidths(f),
                        overlay: { ctx, vp in PlannerPainter.draw(&ctx, vp: vp, floor: f, result: current) },
                        ghosts: FloorStacking.ghosts(for: f, in: p))
            .frame(height: 320)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.hairline))
            .padding(.top, 8)
    }

    private func currentCard(_ f: Floor) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow("Coverage now", color: Theme.accent)
                Spacer()
                if computing { ProgressView() }
            }
            if let c = current {
                HStack(spacing: 10) {
                    StatTile(value: "\(c.passingRooms)/\(c.rooms.count)", label: "Rooms pass", tint: c.allPass ? Theme.good : Theme.warn)
                    StatTile(value: "\(Int((c.pointShare * 100).rounded()))%", label: "Area meets target")
                    StatTile(value: "\(c.apCount)", label: "APs", tint: Theme.ap)
                }
                if let busiest = c.busiestAPDevices {
                    Label("About \(Int(busiest)) devices on the busiest AP" + (c.capacityShortRooms > 0 ? "; \(c.capacityShortRooms) room\(c.capacityShortRooms == 1 ? "" : "s") short on capacity" : ""),
                          systemImage: "person.3.fill")
                        .font(Theme.caption).foregroundStyle(c.capacityShortRooms > 0 ? Theme.warn : Theme.textDim)
                }
                ForEach(c.rooms.filter { !$0.pass }.prefix(4)) { r in
                    Label("\(r.roomName): \(Int((r.share * 100).rounded()))% meets \(Int(r.targetDbm)) dBm" + (r.mainShortfall.map { ", short on \($0)" } ?? ""),
                          systemImage: "xmark.circle.fill")
                        .font(Theme.caption).foregroundStyle(Theme.warn)
                }
                Text("Predicted from the plan, walls and antenna patterns on \(c.bands.map { $0 + " GHz" }.joined(separator: ", ")). Green rooms meet their target over \(Int(((project?.rfSettings.propagation ?? PropagationSettings()).passShare * 100).rounded()))% of their area; amber are close; red fail, with crosses on the weakest spots. The heatmap itself stays in OpManager.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            } else if !f.hasGeometry && f.rooms.isEmpty {
                Text("Scan the floor first. The planner needs walls and rooms.").font(Theme.caption).foregroundStyle(Theme.textDim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softSurface()
    }

    private func setupCard(_ p: SiteProject, _ f: Floor) -> some View {
        let rf = p.rfSettings
        let model = catalog.model(settings.catalogId)
        return VStack(alignment: .leading, spacing: 12) {
            Eyebrow("New plan")
            Button { picking = true } label: {
                HStack {
                    Text("AP model").foregroundStyle(Theme.text)
                    Spacer()
                    Text(model?.displayName ?? "Generic AP").foregroundStyle(model == nil ? Theme.accent : Theme.textDim)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textFaint)
                }
            }
            Stepper("Mount height \(DisplayUnits.length(settings.mountHeightM, digits: 1))", value: $settings.mountHeightM, in: 2...20, step: 0.1)
            if let c = f.ceilingHeightM, settings.mountHeightM > c {
                Text("Above the \(DisplayUnits.length(c, digits: 1)) ceiling: the planner uses \(DisplayUnits.length(max(2, c - 0.1), digits: 1)).")
                    .font(Theme.caption).foregroundStyle(Theme.warn)
            }
            HStack {
                Text("Bands")
                Spacer()
                ForEach(WiFiBand.allCases.filter { rf[$0].enabled && (model?.supports($0) ?? true) }) { b in
                    let on = settings.bands.isEmpty || settings.bands.contains(b)
                    Button {
                        var set = Set(settings.bands.isEmpty ? WiFiBand.allCases.filter { rf[$0].enabled } : settings.bands)
                        if on { set.remove(b) } else { set.insert(b) }
                        settings.bands = WiFiBand.allCases.filter { set.contains($0) }
                    } label: { Chip(text: b.label, color: on ? Theme.accent : Theme.textFaint, filled: on) }
                    .buttonStyle(.plain)
                }
            }
            Stepper("At most \(settings.maxAPs) new APs", value: $settings.maxAPs, in: 1...200)
            Stepper("New APs at least \(DisplayUnits.length(settings.minSpacingM, digits: 0)) apart", value: $settings.minSpacingM, in: 2...20)
            Toggle("Keep earlier planned APs", isOn: $settings.keepPlannedAPs).tint(Theme.accent)
            Toggle("Within cable reach of a closet", isOn: $settings.cableAware).tint(Theme.accent)
            Toggle("Avoid stacking over APs on the next floor", isOn: $settings.avoidStacking).tint(Theme.accent)
            Toggle("Add APs for capacity (users and devices)", isOn: Binding(get: { settings.plansCapacity }, set: { settings.capacity = $0 })).tint(Theme.accent)
            if running {
                HStack {
                    ProgressView()
                    Text(progressText).font(Theme.caption).foregroundStyle(Theme.textDim)
                    Spacer()
                    Button("Stop") { stopFlag?.stop() }.font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.bad)
                }
            } else {
                Button("Plan this floor") { run(p, f) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!f.hasGeometry && f.rooms.isEmpty)
            }
            Text("Existing APs and APs on the floors above and below count. The planner adds APs where they help most until every room meets its target, then nudges each one to a better spot nearby. Nothing changes on the floor until you accept a plan.")
                .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
        }
        .foregroundStyle(Theme.text)
        .softSurface()
    }

    private func run(_ p: SiteProject, _ f: Floor) {
        let flag = PlannerStop()
        stopFlag = flag
        running = true
        progressText = "Predicting signal…"
        message = nil
        let s = settings
        let models = catalog.models
        let author = app.settings.surveyorName
        let fid = f.id
        Task.detached(priority: .userInitiated) {
            let plan = AutoPlanner.plan(floorId: fid, project: p, settings: s, catalog: models, author: author,
                                        progress: { pr in DispatchQueue.main.async { progressText = pr.message } },
                                        shouldStop: { flag.stopped })
            await MainActor.run {
                running = false
                guard let plan else { message = "Stopped before any AP was placed."; return }
                store.updateFloor(projectId: projectId, floorId: fid) { $0.plans = ($0.plans ?? []) + [plan] }
                if plan.suggested.isEmpty {
                    message = plan.result.allPass ? "Every room already meets its target. No new APs needed."
                                                  : "No spot improved coverage. Check the rooms' targets, the zones and the AP model."
                }
                openPlan = plan.id
                Haptics.success()
            }
        }
    }

    private func plansCard(_ f: Floor) -> some View {
        let plans = (f.plans ?? []).sorted { $0.createdAt > $1.createdAt }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow("Saved plans")
                Spacer()
                if compare.count == 2 {
                    Button("Compare") { showCompare = true }.font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
                }
            }
            if plans.isEmpty {
                Text("No plans yet. Keep several (5 GHz only, with 6 GHz, another model) and compare them.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            ForEach(plans) { plan in
                HStack(spacing: 10) {
                    Button {
                        if compare.contains(plan.id) { compare.remove(plan.id) } else if compare.count < 2 { compare.insert(plan.id) }
                    } label: {
                        Image(systemName: compare.contains(plan.id) ? "checkmark.square.fill" : "square")
                            .foregroundStyle(compare.contains(plan.id) ? Theme.accent : Theme.textFaint)
                    }
                    .buttonStyle(.plain)
                    NavigationLink(value: PlanResultRoute(projectId: projectId, floorId: floorId, planId: plan.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(plan.name).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                                if plan.accepted { Chip(text: "Accepted", color: Theme.good) }
                            }
                            Text("+\(plan.suggested.count) APs · \(plan.result.passingRooms)/\(plan.result.rooms.count) rooms pass · \(DisplayDates.dateTime(plan.createdAt))")
                                .font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
                    }
                    .buttonStyle(TactileStyle(scale: 0.98))
                }
            }
            if !plans.isEmpty { Text("Tick two plans to compare them.").font(.system(size: 11)).foregroundStyle(Theme.textFaint) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softSurface()
    }

    private func toolsCard(_ p: SiteProject, _ f: Floor) -> some View {
        VStack(spacing: 0) {
            NavigationLink(value: ZonesRoute(projectId: projectId, floorId: floorId)) {
                InventoryRow(symbol: "nosign", title: "No-AP and mounting zones", value: "\((f.zones ?? []).count)")
            }
            Divider().overlay(Theme.hairline)
            NavigationLink(value: RackRowsRoute(projectId: projectId, floorId: floorId)) {
                InventoryRow(symbol: "square.stack.3d.down.right", title: "Rack rows", value: "\(f.obstacles.filter { $0.rackFill != nil }.count)")
            }
            Divider().overlay(Theme.hairline)
            NavigationLink(value: ChannelPlanRoute(projectId: projectId)) {
                InventoryRow(symbol: "dot.radiowaves.left.and.right", title: "Channel and power plan", value: "")
            }
            Divider().overlay(Theme.hairline)
            NavigationLink(value: FloorStackRoute(projectId: projectId)) {
                InventoryRow(symbol: "square.3.layers.3d", title: "Floors, slabs and alignment", value: "")
            }
            Divider().overlay(Theme.hairline)
            NavigationLink(value: RFRoute(projectId: projectId)) {
                InventoryRow(symbol: "slider.horizontal.3", title: "Targets and prediction settings", value: "")
            }
        }
        .buttonStyle(TactileStyle(scale: 0.98))
        .softSurface(padding: 6)
    }
}

// MARK: Plan result

struct PlanResultView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var app = AppSettingsStore.shared
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    let planId: String

    @State private var layers: BlueprintLayers = { var l = BlueprintLayers(); l.dimensions = false; l.grid = false; return l }()
    @State private var room: RoomCoverage?
    @State private var recomputing = false
    @State private var confirmDelete = false

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }
    private var plan: CoveragePlan? { floor?.plans?.first { $0.id == planId } }

    var body: some View {
        if let project, let floor, let plan {
            let _ = SiteUnits.apply(project)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    BlueprintCanvas(floor: floor, library: project.materials, layers: $layers, showsMinimap: false,
                                    overlay: { ctx, vp in
                                        PlannerPainter.draw(&ctx, vp: vp, floor: floor, result: plan.result,
                                                            suggested: plan.accepted ? [] : plan.suggested, selectedRoomId: room?.roomId)
                                    })
                        .frame(height: 340)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.hairline))
                        .padding(.top, 8)
                    summary(plan)
                    roomsCard(plan)
                    apsCard(plan)
                    actions(project, floor, plan)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle(plan.name)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $room) { r in RoomCoverageSheet(room: r).presentationDetents([.medium, .large]) }
            .confirmSheet(isPresented: $confirmDelete) {
                ConfirmSpec(title: "Delete this plan?", message: "APs already accepted from it stay on the floor.",
                            confirmLabel: "Delete plan") {
                    store.updateFloor(projectId: projectId, floorId: floorId) { $0.plans?.removeAll { $0.id == planId } }
                    dismiss()
                }
            }
        } else {
            Text("Plan not found").foregroundStyle(Theme.textDim)
        }
    }

    private func summary(_ plan: CoveragePlan) -> some View {
        let r = plan.result
        return VStack(alignment: .leading, spacing: 10) {
            Eyebrow(plan.accepted ? "Accepted plan" : "Suggested plan", color: Theme.accent)
            HStack(spacing: 10) {
                StatTile(value: "\(r.passingRooms)/\(r.rooms.count)", label: "Rooms pass", tint: r.allPass ? Theme.good : Theme.warn)
                StatTile(value: "+\(plan.suggested.count)", label: "New APs", tint: Theme.ap)
                StatTile(value: "\(Int(r.areaPerAPM2.rounded())) m²", label: "Area per AP")
            }
            if let b = plan.before {
                Text("Before: \(b.passingRooms) of \(b.rooms.count) rooms passed with \(b.apCount) APs, \(Int((b.pointShare * 100).rounded()))% of the area. After: \(Int((r.pointShare * 100).rounded()))% with \(r.apCount).")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            if !r.allPass {
                Text("Some rooms still fail. Add a mounting zone, raise the AP limit, try another model, or check the rooms' targets.")
                    .font(Theme.caption).foregroundStyle(Theme.warn)
            }
            if let busiest = r.busiestAPDevices {
                Text("Capacity: about \(Int(busiest)) devices on the busiest AP." + (r.capacityShortRooms > 0 ? " \(r.capacityShortRooms) room\(r.capacityShortRooms == 1 ? "" : "s") need more APs for their devices." : " Every room has enough APs for its devices."))
                    .font(Theme.caption).foregroundStyle(r.capacityShortRooms > 0 ? Theme.warn : Theme.textDim)
            }
            if recomputing { ProgressView() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softSurface()
    }

    private func roomsCard(_ plan: CoveragePlan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow("Rooms").padding(.bottom, 6)
            ForEach(plan.result.rooms) { r in
                Button { room = r } label: {
                    HStack(spacing: 10) {
                        Circle().fill(PlannerPainter.color(r)).frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.roomName).font(Theme.bodyBold).foregroundStyle(Theme.text)
                            Text("\(Int((r.share * 100).rounded()))% meets \(Int(r.targetDbm)) dBm · median \(Int(r.medianDbm)) dBm" + (r.pass ? "" : (r.mainShortfall.map { " · short on \($0)" } ?? ""))
                                 + (r.capacityOK ? "" : " · needs \(r.apsForCapacity ?? 0) APs for \(Int(r.devices ?? 0)) devices"))
                                .font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileStyle(scale: 0.98))
                if r.id != plan.result.rooms.last?.id { Divider().overlay(Theme.hairline) }
            }
        }
        .softSurface()
    }

    private func apsCard(_ plan: CoveragePlan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow("Suggested APs").padding(.bottom, 6)
            if plan.suggested.isEmpty {
                Text("No new APs.").font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            ForEach(Array(plan.suggested.enumerated()), id: \.element.id) { i, ap in
                HStack(spacing: 10) {
                    Text("\(i + 1)").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.onAccent)
                        .frame(width: 22, height: 22).background(Circle().fill(Theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(DisplayUnits.point(ap.position.x, ap.position.y)).font(Theme.bodyBold).foregroundStyle(Theme.text)
                        Text("\(ap.model.isEmpty ? "Generic AP" : ap.model) · \(DisplayUnits.length(ap.mountHeightM, digits: 1)) high")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                    Spacer()
                    if !plan.accepted {
                        Button { remove(ap.id) } label: { Image(systemName: "minus.circle").foregroundStyle(Theme.bad) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
            if !plan.accepted && !plan.suggested.isEmpty {
                Text("Remove a suggestion to see coverage without it. After accepting, move any AP on the floor plan like any other.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint).padding(.top, 6)
            }
        }
        .softSurface()
    }

    private func actions(_ p: SiteProject, _ f: Floor, _ plan: CoveragePlan) -> some View {
        VStack(spacing: 10) {
            if !plan.accepted {
                Button("Accept: add \(plan.suggested.count) planned APs") {
                    let pattern = app.settings.effective(for: p).apNamePattern
                    store.updateFloor(projectId: projectId, floorId: floorId) { fl in
                        fl = AutoPlanner.accept(plan, into: fl, namePattern: pattern, project: p)
                    }
                    Haptics.success()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(plan.suggested.isEmpty)
            } else {
                Label("Its APs are on the floor as planned APs. Edit, move or set them to To install there.", systemImage: "checkmark.seal.fill")
                    .font(Theme.caption).foregroundStyle(Theme.good)
            }
            Button("Delete plan", role: .destructive) { confirmDelete = true }.buttonStyle(GhostButtonStyle())
        }
    }

    /// Drops one suggestion and recomputes the plan's coverage.
    private func remove(_ apId: String) {
        guard let p = project, let f = floor, var plan else { return }
        plan.suggested.removeAll { $0.id == apId }
        recomputing = true
        let models = APCatalogStore.shared.models
        let updated = plan
        Task.detached(priority: .userInitiated) {
            var base = f
            if !updated.settings.keepPlannedAPs { base.accessPoints.removeAll { $0.planId != nil && $0.status == .planned } }
            let result = CoverageModel(project: p, catalog: models).coverage(floor: base, extra: updated.suggested,
                                                                             bands: updated.settings.bands.isEmpty ? nil : updated.settings.bands)
            await MainActor.run {
                var u = updated
                u.result = result
                store.updateFloor(projectId: projectId, floorId: floorId) { fl in
                    if let i = fl.plans?.firstIndex(where: { $0.id == u.id }) { fl.plans?[i] = u }
                }
                recomputing = false
            }
        }
    }
}

struct RoomCoverageSheet: View {
    @Environment(\.dismiss) private var dismiss
    let room: RoomCoverage

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Target", value: "\(Int(room.targetDbm)) dBm (\(room.profileId.replacingOccurrences(of: "_", with: " ")))")
                    LabeledContent("Meets the target", value: "\(Int((room.share * 100).rounded()))% of \(room.points) points")
                    LabeledContent("Median signal", value: "\(Int(room.medianDbm)) dBm")
                    LabeledContent("Result", value: room.pass ? "Pass" : "Fail")
                } footer: {
                    Text(explanation)
                }
                .listRowBackground(Theme.glassFill)
                if let d = room.devices {
                    Section {
                        LabeledContent("Devices (from its area type)", value: "\(Int(d))")
                        LabeledContent("APs serving it", value: "\(room.servingAPs ?? 0)")
                        if let n = room.apsForCapacity { LabeledContent("APs needed for capacity", value: "\(n)") }
                    } header: { Text("Capacity") } footer: {
                        Text(room.capacityOK ? "Enough APs for the devices expected here."
                             : "More devices than its APs should carry. The planner adds APs inside rooms like this when Capacity is on.")
                    }
                    .listRowBackground(Theme.glassFill)
                }
                if !room.weakest.isEmpty {
                    Section("Weakest spots") {
                        ForEach(Array(room.weakest.enumerated()), id: \.offset) { _, w in
                            LabeledContent(DisplayUnits.point(w.position.x, w.position.y),
                                           value: String(format: "%.0f dBm, %.1f dB short (%@ GHz)", w.signalDbm, -w.marginDb, w.band))
                        }
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
            .themedForm()
            .navigationTitle(room.roomName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var explanation: String {
        if room.pass { return "This room meets its target over enough of its area." }
        switch room.mainShortfall {
        case "second AP": return "Most failing spots hear only one AP well enough. Voice and location targets need a second AP for roaming: add an AP on the far side of the room or nearby."
        case "SNR": return "Signal is there but too close to the noise floor. A stronger signal (an AP closer, or fewer walls in the way) fixes it."
        default: return "Most failing spots are too weak. Thick walls, distance or a directional AP facing away are the usual causes: add an AP in or next to the room, or check the wall materials."
        }
    }
}

struct PlanCompareSheet: View {
    @Environment(\.dismiss) private var dismiss
    let plans: [CoveragePlan]

    var body: some View {
        NavigationStack {
            Form {
                if plans.count == 2 {
                    let a = plans[0], b = plans[1]
                    Section {
                        row("New APs", "\(a.suggested.count)", "\(b.suggested.count)")
                        row("Total APs", "\(a.result.apCount)", "\(b.result.apCount)")
                        row("Rooms pass", "\(a.result.passingRooms)/\(a.result.rooms.count)", "\(b.result.passingRooms)/\(b.result.rooms.count)")
                        row("Area meeting target", "\(Int((a.result.pointShare * 100).rounded()))%", "\(Int((b.result.pointShare * 100).rounded()))%")
                        row("Area per AP", "\(Int(a.result.areaPerAPM2.rounded())) m²", "\(Int(b.result.areaPerAPM2.rounded())) m²")
                        row("Bands", a.result.bands.joined(separator: "+"), b.result.bands.joined(separator: "+"))
                        row("Model", a.suggested.first?.model ?? "-", b.suggested.first?.model ?? "-")
                    } header: {
                        HStack { Text(a.name).lineLimit(1); Spacer(); Text("vs"); Spacer(); Text(b.name).lineLimit(1) }
                    }
                    .listRowBackground(Theme.glassFill)
                    Section("Rooms") {
                        ForEach(a.result.rooms) { r in
                            let other = b.result.rooms.first { $0.roomId == r.roomId }
                            row(r.roomName, "\(Int((r.share * 100).rounded()))%", other.map { "\(Int(($0.share * 100).rounded()))%" } ?? "-")
                        }
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
            .themedForm()
            .navigationTitle("Compare plans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func row(_ label: String, _ a: String, _ b: String) -> some View {
        HStack {
            Text(label).foregroundStyle(Theme.textDim)
            Spacer()
            Text(a).frame(width: 80, alignment: .trailing).monospacedDigit()
            Text(b).frame(width: 80, alignment: .trailing).monospacedDigit()
        }
        .font(Theme.caption)
    }
}

// MARK: Channel and power plan

struct ChannelPlanView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    @State private var list: [RadioAssignment] = []
    @State private var working = false
    @State private var applied = false

    var body: some View {
        List {
            Section {
                if working { HStack { ProgressView(); Text("Working out who hears whom…").font(Theme.caption) } }
                Text("Channels go to the most crowded APs first, each taking the channel its neighbours use least, within the site's country, widths and DFS setting. Power steps down where a same-channel neighbour is loud. Apply writes them into each AP's radios; you can still change any by hand.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                if !list.isEmpty {
                    Button(applied ? "Applied to the APs" : "Apply to \(Set(list.map { $0.apId }).count) APs") {
                        let l = list
                        store.update(projectId) { p in p = ChannelPlanner.apply(l, to: p) }
                        applied = true
                        Haptics.success()
                    }
                    .disabled(applied)
                }
            }
            .listRowBackground(Theme.glassFill)
            ForEach(WiFiBand.allCases) { band in
                let rows = list.filter { $0.band == band }
                if !rows.isEmpty {
                    Section(band.label) {
                        ForEach(rows) { a in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.apName).font(Theme.bodyBold)
                                    Text(a.coChannelAPs == 0 ? "No same-channel AP heard" : "\(a.coChannelAPs) same-channel AP(s), loudest \(Int(a.worstCoChannelDbm ?? -100)) dBm")
                                        .font(Theme.caption).foregroundStyle(a.coChannelAPs == 0 ? Theme.textDim : Theme.warn)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("ch \(a.blockLabel)").font(Theme.bodyBold).monospacedDigit()
                                    Text("\(a.widthMHz) MHz · \(Int(a.txPowerDbm)) dBm").font(Theme.caption).foregroundStyle(Theme.textDim)
                                }
                            }
                        }
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
        }
        .themedForm()
        .navigationTitle("Channel and power plan")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { compute() }
    }

    private func compute() {
        guard let p = store.project(projectId), !working else { return }
        working = true
        let models = APCatalogStore.shared.models
        Task.detached(priority: .userInitiated) {
            let l = ChannelPlanner.plan(project: p, catalog: models)
            await MainActor.run { list = l; working = false }
        }
    }
}

// MARK: Zones

struct ZonesView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    @State private var draft: [Vec2] = []
    @State private var drawing = false
    @State private var kind: ZoneKind = .noAP
    @State private var name = ""
    @State private var layers: BlueprintLayers = { var l = BlueprintLayers(); l.dimensions = false; return l }()

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        if let project, let floor {
            let _ = SiteUnits.apply(project)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    BlueprintCanvas(floor: floor, library: project.materials, layers: $layers, showsMinimap: false,
                                    onTapEmpty: drawing ? { p in draft.append(p) } : nil,
                                    overlay: { ctx, vp in
                                        guard !draft.isEmpty else { return }
                                        var path = Path()
                                        path.move(to: vp.toView(draft[0]))
                                        for p in draft.dropFirst() { path.addLine(to: vp.toView(p)) }
                                        if draft.count >= 3 { path.closeSubpath() }
                                        ctx.stroke(path, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                                        for p in draft { let c = vp.toView(p); ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(Theme.accent)) }
                                    })
                        .frame(height: 360)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.hairline))
                        .padding(.top, 8)

                    if drawing {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Tap the corners of the zone on the plan (\(draft.count) so far).").font(Theme.caption).foregroundStyle(Theme.textDim)
                            Picker("Kind", selection: $kind) { ForEach(ZoneKind.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                            TextField("Name (optional)", text: $name)
                            HStack {
                                Button("Undo point") { if !draft.isEmpty { draft.removeLast() } }.buttonStyle(GhostButtonStyle()).disabled(draft.isEmpty)
                                Button("Cancel") { drawing = false; draft = [] }.buttonStyle(GhostButtonStyle())
                                Button("Save zone") { save() }.buttonStyle(PrimaryButtonStyle()).disabled(draft.count < 3)
                            }
                        }
                        .softSurface()
                    } else {
                        Button { drawing = true; draft = []; name = "" } label: { Label("Draw a zone", systemImage: "pencil.and.outline") }
                            .buttonStyle(PrimaryButtonStyle())
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        Eyebrow("Zones").padding(.bottom, 6)
                        if (floor.zones ?? []).isEmpty {
                            Text("None. No-AP zones keep the planner out (atriums, clean rooms, over machinery). Mounting zones, when any are drawn, are the only places it may put APs (ceiling grid, beams).")
                                .font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                        ForEach(floor.zones ?? []) { z in
                            HStack {
                                Circle().fill(z.kind == .noAP ? Color(hex: "#FF6B6B") : Color(hex: "#5AC8FA")).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(z.name.isEmpty ? z.kind.label : z.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                                    Text("\(z.kind.label) · \(DisplayUnits.area(abs(polygonArea(z.polygon))))").font(Theme.caption).foregroundStyle(Theme.textDim)
                                }
                                Spacer()
                                Button { store.updateFloor(projectId: projectId, floorId: floorId) { $0.zones?.removeAll { $0.id == z.id } } } label: {
                                    Image(systemName: "trash").foregroundStyle(Theme.bad)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    .softSurface()
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Zones")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func save() {
        let zone = PlanZone(id: "zone_" + UUID().uuidString.prefix(6).lowercased(), name: name.trimmingCharacters(in: .whitespaces),
                            kind: kind, polygon: draft)
        store.updateFloor(projectId: projectId, floorId: floorId) { $0.zones = ($0.zones ?? []) + [zone] }
        drawing = false
        draft = []
        Haptics.success()
    }
}

// MARK: Floor stack and alignment

struct FloorStackView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String

    var body: some View {
        if let p = store.project(projectId) {
            let _ = SiteUnits.apply(p)
            let slabs = p.materials.materials(for: .slab)
            Form {
                ForEach(groups(p), id: \.0) { title, floors in
                    Section {
                        FloorElevationView(floors: floors, library: p.materials, slabDefault: p.rfSettings.propagation?.slabMaterialId ?? "slab")
                            .frame(height: CGFloat(min(420, 90 + floors.count * 70)))
                            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    } header: { Text(title + " · elevation") }
                    .listRowBackground(Theme.glassFill)
                    Section(title) {
                        ForEach(floors) { f in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(f.name).font(Theme.bodyBold)
                                    Chip(text: "L\(f.level)", color: Theme.accent)
                                    Spacer()
                                    Text(DisplayUnits.length(f.elevationM)).font(Theme.caption).foregroundStyle(Theme.textDim).monospacedDigit()
                                }
                                HStack {
                                    Text("Ceiling").font(Theme.caption).foregroundStyle(Theme.textDim)
                                    Text(f.ceilingHeightM.map { DisplayUnits.length($0) } ?? "not set").font(Theme.caption)
                                    if FloorStacking.isHighCeiling(f) { Chip(text: "High ceiling", color: Theme.warn) }
                                    Spacer()
                                    if f.isAligned {
                                        let o = f.alignOffset ?? .zero
                                        Text("shifted \(DisplayUnits.length(o.x, digits: 1)), \(DisplayUnits.length(o.y, digits: 1))" + ((f.alignRotationDeg ?? 0) == 0 ? "" : String(format: ", turned %.1f°", f.alignRotationDeg ?? 0)))
                                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                            // Each control gets its own row, so the menu picker doesn't take the link's taps.
                            Picker("Slab under it", selection: Binding(get: { f.slabMaterialId },
                                                                          set: { v in store.updateFloor(projectId: projectId, floorId: f.id) { $0.slabMaterialId = v } })) {
                                    Text("Site default").tag(String?.none)
                                    ForEach(slabs) { m in Text(m.name).tag(Optional(m.id)) }
                                }
                                .font(Theme.caption)
                            if FloorStacking.below(f, in: p) != nil {
                                NavigationLink(value: FloorAlignRoute(projectId: projectId, floorId: f.id)) {
                                    Text("Line up with the floor below").font(Theme.caption).foregroundStyle(Theme.accent)
                                }
                            }
                        }
                    }
                    .listRowBackground(Theme.glassFill)
                }
                Section {
                    Text("Floors stack by elevation. Signal reaches the floors directly above and below through the slab, so set each slab, and line floors up where separate scans don't share a frame (use the stair core, lift shaft or columns). Set ceiling heights over about 5 m by hand in Floor settings: LiDAR can't reach them.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                .listRowBackground(Theme.glassFill)
            }
            .themedForm()
            .navigationTitle("Floors and slabs")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func groups(_ p: SiteProject) -> [(String, [Floor])] {
        let buildings = p.buildings ?? []
        var out: [(String, [Floor])] = []
        for b in buildings {
            let fs = p.floors.filter { $0.buildingId == b.id }.sorted { $0.level > $1.level }
            if !fs.isEmpty { out.append(((b.isOutdoor == true ? "Outdoor · " : "") + b.name, fs)) }
        }
        let loose = p.floors.filter { f in !buildings.contains { $0.id == f.buildingId } }.sorted { $0.level > $1.level }
        if !loose.isEmpty { out.append(("Floors", loose)) }
        return out
    }
}

struct FloorAlignView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    @State private var offset: Vec2 = .zero
    @State private var rotation: Double = 0
    @State private var loaded = false
    @State private var step = 0.1
    @State private var layers: BlueprintLayers = { var l = BlueprintLayers(); l.dimensions = false; l.labels = false; l.ghostFloors = true; return l }()
    /// Anchor matching: tap a feature on this floor, then the same feature on the floor below.
    @State private var anchoring = false
    @State private var pendingA: Vec2?
    @State private var pairs: [AnchorPair] = []
    @State private var note: String?

    struct AnchorPair: Hashable { var mine: Vec2; var below: Vec2 }

    var body: some View {
        if let p = store.project(projectId), let f = p.floors.first(where: { $0.id == floorId }), let below = FloorStacking.below(f, in: p) {
            let _ = SiteUnits.apply(p)
            content(p, f, below)
        } else {
            Text("No floor below to line up with.").foregroundStyle(Theme.textDim)
        }
    }

    private func current(_ f: Floor) -> Floor {
        var m = f
        m.alignOffset = offset
        m.alignRotationDeg = rotation
        return m
    }

    @ViewBuilder
    private func content(_ p: SiteProject, _ f: Floor, _ below: Floor) -> some View {
        let moved = current(f)
        let ghost = FloorStacking.moved(below, into: moved)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                BlueprintCanvas(floor: f, library: p.materials, layers: $layers, showsMinimap: false,
                                onTapEmpty: anchoring ? { pt in anchorTap(pt, moved: moved, below: below) } : nil,
                                overlay: { ctx, vp in drawAnchors(&ctx, vp: vp) },
                                ghosts: [ghost])
                    .frame(height: 380)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.hairline))
                    .padding(.top, 8)
                Text("Dashed blue: \(below.name). Line up shared parts: stair core, lift shaft, columns, outer walls.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)

                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Match anchor points", isOn: $anchoring.animation()).tint(Theme.accent)
                        .onChange(of: anchoring) { _, on in if !on { pendingA = nil; pairs = [] }; note = nil }
                    if anchoring {
                        Text(pendingA == nil
                             ? "Tap a feature on this floor (a column or the stair core corner)\(pairs.isEmpty ? "" : ", or apply")."
                             : "Now tap the same feature on \(below.name) (dashed).")
                            .font(Theme.caption).foregroundStyle(Theme.text)
                        HStack {
                            Text("\(pairs.count) of 2 pairs").font(Theme.caption).foregroundStyle(Theme.textDim)
                            Spacer()
                            Button("Clear") { pairs = []; pendingA = nil }.font(Theme.caption)
                            Button("Apply") { applyAnchors(moved: moved) }.font(Theme.caption.bold()).disabled(pairs.isEmpty)
                        }
                        Text("One pair moves the floor. Two pairs, far apart, also turn it.").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                    }
                    if let note { Text(note).font(Theme.caption).foregroundStyle(Theme.warn) }
                }
                .softSurface()

                Picker("Step", selection: $step) {
                    if DisplayUnits.system == .imperial {
                        Text("3 in").tag(0.0762); Text("1 ft").tag(0.3048); Text("3 ft").tag(0.9144)
                    } else {
                        Text("10 cm").tag(0.1); Text("50 cm").tag(0.5); Text("1 m").tag(1.0)
                    }
                }
                .pickerStyle(.segmented)
                .onAppear { if DisplayUnits.system == .imperial, step == 0.1 { step = 0.0762 } }
                HStack(spacing: 12) {
                    nudge("arrow.left", Vec2(-step, 0))
                    VStack(spacing: 12) { nudge("arrow.up", Vec2(0, step)); nudge("arrow.down", Vec2(0, -step)) }
                    nudge("arrow.right", Vec2(step, 0))
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("x \(offset.x >= 0 ? "+" : "")\(DisplayUnits.length(offset.x))").monospacedDigit()
                        Text("y \(offset.y >= 0 ? "+" : "")\(DisplayUnits.length(offset.y))").monospacedDigit()
                        Text(String(format: "turn %+.1f°", rotation)).monospacedDigit()
                    }
                    .font(Theme.bodyBold).foregroundStyle(Theme.text)
                }
                HStack(spacing: 12) {
                    turn("arrow.counterclockwise", -(step >= 1 ? 5 : (step >= 0.5 ? 1 : 0.2)))
                    turn("arrow.clockwise", step >= 1 ? 5 : (step >= 0.5 ? 1 : 0.2))
                    Button("Square up") { rotation = (rotation / 90).rounded() * 90; Haptics.select() }
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
                    Spacer()
                    Button("Reset") { offset = .zero; rotation = 0; pairs = []; pendingA = nil }
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
                }
                Button("Save alignment") {
                    let o = offset, r = rotation
                    store.updateFloor(projectId: projectId, floorId: floorId) {
                        $0.alignOffset = (o.x == 0 && o.y == 0) ? nil : o
                        $0.alignRotationDeg = r == 0 ? nil : r
                    }
                    Haptics.success()
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                Text("Turns are about the plan's origin, clockwise. The planner uses the alignment for signal between floors and for stacking.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .themedBackground()
        .navigationTitle("Align \(f.name)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !loaded { offset = f.alignOffset ?? .zero; rotation = f.alignRotationDeg ?? 0; loaded = true }
        }
    }

    private func anchorTap(_ pt: Vec2, moved: Floor, below: Floor) {
        if let a = pendingA {
            guard pairs.count < 2 else { return }
            pairs.append(AnchorPair(mine: a, below: pt))
            pendingA = nil
        } else if pairs.count < 2 {
            pendingA = pt
        }
        Haptics.select()
    }

    /// The ghost tap is in the current aligned frame of this floor; its building position is where this floor's point should land.
    private func applyAnchors(moved: Floor) {
        let a = pairs.map { $0.mine }
        let b = pairs.map { moved.toBuilding($0.below) }
        guard let fit = FloorAlignment.fit(planPoints: a, targets: b, rotationDeg: rotation) else {
            note = "Those points are too close together. Pick two features far apart."
            return
        }
        rotation = (fit.rotationDeg * 10).rounded() / 10
        offset = fit.offset
        pairs = []
        pendingA = nil
        anchoring = false
        Haptics.success()
    }

    private func drawAnchors(_ ctx: inout GraphicsContext, vp: BlueprintViewport) {
        func mark(_ p: Vec2, _ color: Color, _ label: String) {
            let c = vp.toView(p)
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)), with: .color(color), lineWidth: 2)
            ctx.draw(Text(label).font(.system(size: 10, weight: .bold)).foregroundColor(color), at: CGPoint(x: c.x + 12, y: c.y - 10))
        }
        for (i, pr) in pairs.enumerated() {
            mark(pr.mine, Theme.accent, "\(i + 1)")
            mark(pr.below, Color(hex: "#6FA8FF"), "\(i + 1)′")
            var l = Path(); l.move(to: vp.toView(pr.mine)); l.addLine(to: vp.toView(pr.below))
            ctx.stroke(l, with: .color(Theme.accent.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        if let a = pendingA { mark(a, Theme.accent, "\(pairs.count + 1)") }
    }

    private func nudge(_ symbol: String, _ d: Vec2) -> some View {
        Button { offset = offset + d; Haptics.select() } label: {
            Image(systemName: symbol).font(.system(size: 18, weight: .bold)).frame(width: 48, height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surfaceHigh))
        }
        .buttonStyle(TactileStyle())
        .foregroundStyle(Theme.text)
    }

    private func turn(_ symbol: String, _ deg: Double) -> some View {
        Button { rotation = ((rotation + deg) * 10).rounded() / 10; Haptics.select() } label: {
            Image(systemName: symbol).font(.system(size: 18, weight: .bold)).frame(width: 48, height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surfaceHigh))
        }
        .buttonStyle(TactileStyle())
        .foregroundStyle(Theme.text)
    }
}


/// Floors of one building drawn in elevation: slabs (with their 5 GHz loss), floor-to-ceiling, and APs at mount height.
/// Plan x is squeezed onto the width so APs above one another line up.
struct FloorElevationView: View {
    let floors: [Floor]
    let library: MaterialLibrary
    let slabDefault: String

    var body: some View {
        Canvas { ctx, size in
            let sorted = floors.sorted { $0.elevationM < $1.elevationM }
            guard let first = sorted.first, let last = sorted.last else { return }
            let top = last.elevationM + (last.ceilingHeightM ?? 3) + 0.5
            let bottom = first.elevationM - 0.6
            let left: CGFloat = 92, right: CGFloat = size.width - 10
            func y(_ e: Double) -> CGFloat { size.height - 8 - CGFloat((e - bottom) / max(top - bottom, 1)) * (size.height - 16) }
            let xs = sorted.flatMap { f in f.accessPoints.map { f.toBuilding($0.position).x } + f.walls.flatMap { [f.toBuilding($0.start).x, f.toBuilding($0.end).x] } }
            let minX = xs.min() ?? 0, maxX = max(xs.max() ?? 1, (xs.min() ?? 0) + 1)
            func x(_ v: Double) -> CGFloat { left + CGFloat((v - minX) / (maxX - minX)) * (right - left) }
            for f in sorted {
                let slab = library.material(f.slabMaterialId ?? slabDefault)
                let slabTop = y(f.elevationM), slabH = max(3, y(f.elevationM - 0.25) - slabTop)
                ctx.fill(Path(CGRect(x: left, y: slabTop, width: right - left, height: slabH)), with: .color(Color(hex: slab.colorHex).opacity(0.7)))
                let ceil = f.ceilingHeightM ?? 3
                let room = CGRect(x: left, y: y(f.elevationM + ceil), width: right - left, height: slabTop - y(f.elevationM + ceil))
                ctx.stroke(Path(room), with: .color(FloorStacking.isHighCeiling(f) ? Theme.warn : Theme.textFaint), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                ctx.draw(Text(f.name).font(.system(size: 11, weight: .bold)).foregroundColor(Theme.text),
                         at: CGPoint(x: 6, y: y(f.elevationM + ceil / 2) - 7), anchor: .leading)
                ctx.draw(Text("L\(f.level) · \(DisplayUnits.length(ceil, digits: 1)) · " + String(format: "%.0f dB", slab.attenuation(thicknessM: nil)[.ghz5]))
                            .font(.system(size: 9, weight: .medium)).foregroundColor(Theme.textDim),
                         at: CGPoint(x: 6, y: y(f.elevationM + ceil / 2) + 7), anchor: .leading)
                for ap in f.accessPoints {
                    let c = CGPoint(x: x(f.toBuilding(ap.position).x), y: y(f.elevationM + ap.mountHeightM))
                    let col = ap.status == .planned ? Theme.accent : Theme.ap
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(col))
                }
            }
        }
        .accessibilityLabel("Floors in elevation with slabs, ceiling heights and APs")
    }
}
