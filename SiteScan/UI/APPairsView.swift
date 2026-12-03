import SwiftUI

/// AP-to-AP paths (0.18 layout, after Deepu's mockup): the selected pair drawn as a ray over the
/// floor plan with the walls it crosses, a stats strip, then every pair as a card to tap, and the
/// hand-off to export. Planning estimate: free-space loss plus wall loss.
///
/// Heat and battery: everything is drawn once with Canvas (no animation, no 3D); pairs are
/// computed once per change of the site.
struct APPairsView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    @State private var band: WiFiBand = .ghz5
    @State private var selected = 0
    @State private var showExport = false

    var body: some View {
        if let project = store.project(projectId) {
            let pairs = APAnalysis.pairs(project: project)
            let aps = project.floors.flatMap { f in f.accessPoints.map { (ap: $0, floor: f) } }
            let names = Dictionary(aps.map { ($0.ap.id, $0.ap.name) }, uniquingKeysWith: { a, _ in a })
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("AP-to-AP paths").font(Theme.display(26)).foregroundStyle(Theme.text)
                            Text(project.name).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        ValuePill(text: "\(aps.count) APs · \(pairs.count) paths")
                    }
                    .padding(.top, 8)

                    HStack(spacing: 8) {
                        ForEach(WiFiBand.allCases) { b in
                            FilterChip(text: b.label, selected: band == b) { band = b }
                        }
                    }

                    if pairs.isEmpty {
                        Text("Place at least two APs to see the paths between them.")
                            .font(Theme.body).foregroundStyle(Theme.textDim)
                            .frame(maxWidth: .infinity).softSurface(padding: 28)
                    } else {
                        let i = min(selected, pairs.count - 1)
                        let p = pairs[i]
                        let a = aps.first { $0.ap.id == p.apA }, bAP = aps.first { $0.ap.id == p.apB }
                        PathHeroCard(pair: p, nameA: names[p.apA] ?? p.apA, nameB: names[p.apB] ?? p.apB, band: band,
                                     floor: a?.floor, apA: a?.ap, apB: bAP?.ap, library: project.materials)

                        HStack(alignment: .firstTextBaseline) {
                            Text("AP-to-AP pairs").font(Theme.title(17)).foregroundStyle(Theme.text)
                            Spacer()
                            Text("Tap to inspect").font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                        ForEach(Array(pairs.enumerated()), id: \.offset) { k, pr in
                            Button { Haptics.select(); withAnimation(.easeOut(duration: 0.2)) { selected = k } } label: {
                                PairCard(pair: pr, nameA: names[pr.apA] ?? pr.apA, nameB: names[pr.apB] ?? pr.apB,
                                         band: band, library: project.materials, selected: k == i)
                            }
                            .buttonStyle(TactileStyle(scale: 0.99))
                        }
                    }

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("OpManager & BIM").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                            Text("sitemodel · DXF · IFC4 · PDF · CSV").font(Theme.mono).foregroundStyle(Theme.textDim)
                        }
                        Spacer(minLength: 8)
                        Button("Verify & export") { showExport = true }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 14).padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.accent))
                            .buttonStyle(TactileStyle(scale: 0.96))
                    }
                    .softSurface()
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("AP paths")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showExport) { ExportView(projectId: projectId) }
        }
    }
}

/// The selected pair: title with loss, the ray over the plan, and a stats strip.
private struct PathHeroCard: View {
    let pair: APPair
    let nameA: String
    let nameB: String
    let band: WiFiBand
    let floor: Floor?
    let apA: AccessPoint?
    let apB: AccessPoint?
    let library: MaterialLibrary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(nameA) ↔ \(nameB)").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text("(\(DisplayUnits.length(pair.distance3dM, digits: 1)))").font(Theme.mono).foregroundStyle(Theme.textDim)
                Spacer(minLength: 6)
                Text(String(format: "-%.1f dB loss", pair.estimatedPathLossDb[band])).font(Theme.mono).foregroundStyle(Theme.amber)
            }
            ZStack(alignment: .bottomLeading) {
                PathRayCanvas(floor: pair.floorA == pair.floorB ? floor : nil, a: apA?.position, b: apB?.position,
                              crossings: pair.crossings.map { $0.point })
                    .frame(height: 210)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.well))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(pair.floorA == pair.floorB ? "RF ray · plan view" : "RF ray · \(pair.slabsCrossed) slab(s) between floors")
                    .font(Theme.mono).foregroundStyle(Theme.text)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Theme.hud)).overlay(Capsule().strokeBorder(Theme.hairline))
                    .padding(10)
            }
            Divider().overlay(Theme.hairline)
            HStack(alignment: .top) {
                stat("\(nameA) height", apA.map { DisplayUnits.length($0.mountHeightM, digits: 2) } ?? "–")
                stat("Wall / slab loss", String(format: "%.1f dB", pair.obstructionDb[band]))
                stat("Intervening", pair.crossings.isEmpty ? "Line of sight" : "\(pair.crossings.count) wall\(pair.crossings.count == 1 ? "" : "s")",
                     tint: pair.crossings.isEmpty ? Theme.good : Theme.amber)
            }
        }
        .softSurface()
    }

    private func stat(_ label: String, _ value: String, tint: Color = Theme.text) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textDim).lineLimit(1)
            Text(value).font(Theme.mono).foregroundStyle(tint).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The floor's walls, faint, with the straight ray between two APs and an amber dot where it
/// crosses each wall. Drawn once (Canvas), north up like the plan.
private struct PathRayCanvas: View {
    let floor: Floor?
    let a: Vec2?
    let b: Vec2?
    let crossings: [Vec2]

    var body: some View {
        Canvas { ctx, size in
            var pts = [a, b].compactMap { $0 } + crossings
            if let floor { pts += floor.walls.flatMap { [$0.start, $0.end] } }
            guard let minX = pts.map(\.x).min(), let maxX = pts.map(\.x).max(),
                  let minY = pts.map(\.y).min(), let maxY = pts.map(\.y).max() else { return }
            let pad: CGFloat = 22
            let w = max(maxX - minX, 1), h = max(maxY - minY, 1)
            let scale = min((size.width - pad * 2) / CGFloat(w), (size.height - pad * 2) / CGFloat(h))
            let ox = (size.width - CGFloat(w) * scale) / 2, oy = (size.height - CGFloat(h) * scale) / 2
            func v(_ p: Vec2) -> CGPoint { CGPoint(x: ox + CGFloat(p.x - minX) * scale, y: size.height - oy - CGFloat(p.y - minY) * scale) }

            // Faint grid.
            var grid = Path()
            stride(from: 0, through: size.width, by: 18).forEach { x in grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)) }
            stride(from: 0, through: size.height, by: 18).forEach { y in grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)) }
            ctx.stroke(grid, with: .color(Theme.hairline), lineWidth: 0.5)

            if let floor {
                var walls = Path()
                for wl in floor.walls { walls.move(to: v(wl.start)); walls.addLine(to: v(wl.end)) }
                ctx.stroke(walls, with: .color(Theme.textFaint.opacity(0.7)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            if let a, let b {
                var ray = Path(); ray.move(to: v(a)); ray.addLine(to: v(b))
                ctx.stroke(ray, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                for c in crossings {
                    let p = v(c)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(Theme.amber))
                }
                for p in [v(a), v(b)] {
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)), with: .color(Theme.accent))
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(Theme.surface))
                }
            }
        }
        .accessibilityLabel("Plan view of the path between the two access points")
    }
}

/// One pair in the list: names, what it crosses, and the distance in mono.
struct PairCard: View {
    let pair: APPair
    let nameA: String
    let nameB: String
    let band: WiFiBand
    let library: MaterialLibrary
    var selected = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(nameA) ↔ \(nameB)").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textDim).lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            Text(DisplayUnits.length(pair.distance3dM, digits: 1)).font(.custom("SpaceMono-Bold", size: 16, relativeTo: .body))
                .foregroundStyle(Theme.accent)
        }
        .softSurface()
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(selected ? Theme.accent : .clear, lineWidth: 1.5))
    }

    /// "W-04 Drywall · -4.2 dB" for one wall; "2 Drywall + 1 Block · -19.6 dB" for several.
    private var detail: String {
        let loss = String(format: "-%.1f dB", pair.obstructionDb[band])
        if pair.crossings.isEmpty {
            return pair.floorA == pair.floorB ? "Line of sight · \(String(format: "-%.0f dB", pair.estimatedPathLossDb[band])) total" : "\(pair.slabsCrossed) slab(s) · \(loss)"
        }
        if pair.crossings.count == 1, let c = pair.crossings.first {
            return "\(c.wallId.uppercased()) \(library.material(c.materialId).name) · \(loss)"
        }
        var counts: [String: Int] = [:]
        for c in pair.crossings { counts[library.material(c.materialId).name, default: 0] += 1 }
        let parts = counts.sorted { $0.value > $1.value }.map { "\($0.value) \($0.key)" }
        return parts.joined(separator: " + ") + " · " + loss
    }
}

/// Wrapping row of small material chips.
struct FlowChips: View {
    let items: [(String, String)]   // (colour hex, text)

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 6) {
                    Swatch(hex: item.0, size: 9)
                    Text(item.1).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Capsule().fill(Theme.bg))
                .overlay(Capsule().strokeBorder(Theme.hairline))
            }
        }
    }
}

/// Simple wrapping layout.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

#Preview("AP pairs") {
    let store = ProjectStore.preview
    return NavigationStack { APPairsView(projectId: store.projects[0].id) }
        .environmentObject(store)
        .appColorScheme()
}
