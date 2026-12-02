import SwiftUI

struct RackRowsRoute: Hashable { var projectId: String; var floorId: String }

/// Rack row capture on the plan: tap one end of a row, then the other, set its depth, height and how full it is.
/// Rows become objects (racking) that the planner counts as loss by fill.
struct RackRowsView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    @State private var ends: [Vec2] = []
    @State private var drawing = false
    @State private var depthM = 1.1
    @State private var heightM = 6.0
    @State private var fill: RackFill = .half
    @State private var layers: BlueprintLayers = { var l = BlueprintLayers(); l.dimensions = false; return l }()

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    static func isRackRow(_ o: Obstacle) -> Bool { o.rackFill != nil }

    var body: some View {
        if let project, let floor {
            let _ = SiteUnits.apply(project)
            let rows = floor.obstacles.filter(Self.isRackRow)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    BlueprintCanvas(floor: floor, library: project.materials, layers: $layers, showsMinimap: false,
                                    onTapEmpty: drawing ? { p in if ends.count < 2 { ends.append(p) } } : nil,
                                    overlay: { ctx, vp in
                                        guard !ends.isEmpty else { return }
                                        if ends.count == 2 {
                                            let poly = RackRows.outline(from: ends[0], to: ends[1], depthM: depthM)
                                            ctx.fill(BlueprintRenderer.polygonPath(poly, vp), with: .color(Theme.accent.opacity(0.3)))
                                            ctx.stroke(BlueprintRenderer.polygonPath(poly, vp), with: .color(Theme.accent), lineWidth: 1.5)
                                        }
                                        for p in ends { let c = vp.toView(p); ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(Theme.accent)) }
                                    }, tapsGoToPlan: drawing)
                        .frame(height: 360)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.hairline))
                        .padding(.top, 8)

                    if drawing {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(ends.count < 2 ? "Tap \(ends.isEmpty ? "one end" : "the other end") of the rack row, along its aisle face."
                                                : "Row \(DisplayUnits.length(ends[0].distance(to: ends[1]), digits: 1)) long.")
                                .font(Theme.caption).foregroundStyle(Theme.text)
                            Stepper("Depth \(DisplayUnits.length(depthM, digits: 1))", value: $depthM, in: 0.4...3, step: 0.1)
                            Stepper("Height \(DisplayUnits.length(heightM, digits: 1))", value: $heightM, in: 1...15, step: 0.5)
                            Picker("Fill", selection: $fill) { ForEach(RackFill.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                            Text(String(format: "Planner loss through the row: %.0f dB at 5 GHz.", fill.lossDb5)).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                            HStack {
                                Button("Undo") { if !ends.isEmpty { ends.removeLast() } }.buttonStyle(GhostButtonStyle()).disabled(ends.isEmpty)
                                Button("Cancel") { drawing = false; ends = [] }.buttonStyle(GhostButtonStyle())
                                Button("Save row") { save(floor) }.buttonStyle(PrimaryButtonStyle()).disabled(ends.count < 2)
                            }
                        }
                        .softSurface()
                    } else {
                        Button { drawing = true; ends = [] } label: { Label("Add a rack row", systemImage: "plus") }
                            .buttonStyle(PrimaryButtonStyle())
                    }

                    SectionTitle(title: "Rack rows", trailing: "\(rows.count)")
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, o in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(o.notes ?? "Rack row").font(Theme.bodyBold).foregroundStyle(Theme.text)
                                    Text("\(DisplayUnits.length(o.heightM, digits: 1)) high · \(o.rackFill?.label ?? "")").font(Theme.caption).foregroundStyle(Theme.textDim)
                                }
                                Spacer()
                                Menu {
                                    ForEach(RackFill.allCases) { f in
                                        Button(f.label) { store.updateFloor(projectId: projectId, floorId: floorId) { fl in
                                            if let k = fl.obstacles.firstIndex(where: { $0.id == o.id }) { fl.obstacles[k].rackFill = f }
                                        } }
                                    }
                                    Button("Delete", role: .destructive) {
                                        store.updateFloor(projectId: projectId, floorId: floorId) { $0.obstacles.removeAll { $0.id == o.id } }
                                    }
                                } label: { Chip(text: o.rackFill?.label ?? "", color: Theme.accent) }
                            }
                            .padding(10)
                        }
                        if rows.isEmpty {
                            Text("No rack rows yet. Scanned shelving also counts once you set its fill in Objects.")
                                .font(Theme.caption).foregroundStyle(Theme.textDim).padding(12)
                        }
                    }
                    .softSurface(padding: 6)
                    Text("Tall racking is often beyond a LiDAR scan's reach, so draw rows here from the aisle. Fill changes with stock; update it before planning.")
                        .font(Theme.caption).foregroundStyle(Theme.textFaint)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Rack rows")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func save(_ floor: Floor) {
        guard ends.count == 2 else { return }
        let poly = RackRows.outline(from: ends[0], to: ends[1], depthM: depthM)
        let n = floor.obstacles.filter(Self.isRackRow).count + 1
        var o = Obstacle(id: IDMaker.next(prefix: "rack", existing: floor.obstacles.map { $0.id }), category: "storage",
                         materialId: "metal_furniture", materialSource: .confirmed, polygon: poly,
                         heightM: heightM, baseM: 0, detectionConfidence: "manual")
        o.rackFill = fill
        o.notes = "Rack row \(n)"
        o.shapeSource = "plan_drawn"
        store.updateFloor(projectId: projectId, floorId: floorId) { $0.obstacles.append(o) }
        ends = []
        drawing = false
        Haptics.success()
    }
}
