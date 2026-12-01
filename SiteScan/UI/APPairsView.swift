import SwiftUI

/// AP-to-AP distances and the walls on the straight line between each pair.
struct APPairsView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    @State private var band: WiFiBand = .ghz5

    var body: some View {
        if let project = store.project(projectId) {
            let pairs = APAnalysis.pairs(project: project)
            let names = Dictionary(project.floors.flatMap { $0.accessPoints }.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("\(pairs.count) pairs", color: Theme.accent)
                        Text("Distances & walls between").font(Theme.serif(24)).foregroundStyle(Theme.text)
                        Text("Straight-line geometry between APs. Estimated path loss is free-space loss plus wall loss, a planning estimate rather than a measurement.")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                    .padding(.top, 8)

                    HStack(spacing: 8) {
                        ForEach(WiFiBand.allCases) { b in
                            FilterChip(text: b.label, selected: band == b) { band = b }
                        }
                    }

                    if pairs.isEmpty {
                        Text("Place at least two APs to see distances.")
                            .font(Theme.body).foregroundStyle(Theme.textDim)
                            .frame(maxWidth: .infinity).softSurface(padding: 28)
                    }

                    ForEach(Array(pairs.enumerated()), id: \.offset) { _, p in
                        PairCard(pair: p, nameA: names[p.apA] ?? p.apA, nameB: names[p.apB] ?? p.apB,
                                 band: band, library: project.materials)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("AP pairs")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct PairCard: View {
    let pair: APPair
    let nameA: String
    let nameB: String
    let band: WiFiBand
    let library: MaterialLibrary

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                apBadge(nameA)
                Rectangle().fill(LinearGradient(colors: [Theme.ap.opacity(0.6), Theme.accent.opacity(0.6)],
                                                startPoint: .leading, endPoint: .trailing))
                    .frame(height: 1.5)
                apBadge(nameB)
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "%.1f", DisplayUnits.fromMetres(pair.distance3dM))).font(Theme.number(34)).foregroundColor(Theme.text)
                        + Text(" " + DisplayUnits.lengthUnit).font(Theme.title(16)).foregroundColor(Theme.textDim)
                    Text(pair.floorA == pair.floorB ? "3D distance, same floor" : "3D distance, \(pair.slabsCrossed) slab(s) between")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.0f dB", pair.estimatedPathLossDb[band])).font(Theme.number(22)).foregroundStyle(Theme.accent)
                    Text("est. path loss").font(Theme.caption).foregroundStyle(Theme.textDim)
                }
            }
            HStack {
                ValueRow(label: "Wall / slab loss", value: String(format: "%.1f dB", pair.obstructionDb[band]))
            }
            if !pair.crossings.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow("\(pair.crossings.count) crossing(s)")
                    FlowChips(items: pair.crossings.map { c -> (String, String) in
                        let m = library.material(c.materialId)
                        let what = c.openingId != nil ? " (\(c.through.rawValue))" : ""
                        return (m.colorHex, "\(m.name)\(what) · \(String(format: "%.1f", c.attenuationDb[band]))")
                    })
                }
            } else if pair.floorA == pair.floorB {
                Chip(text: "LINE OF SIGHT", color: Theme.good)
            }
        }
        .softSurface()
    }

    private func apBadge(_ name: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.ap).frame(width: 8, height: 8)
            Text(name).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Theme.surfaceHigh))
        .fixedSize()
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
        .preferredColorScheme(.dark)
}
