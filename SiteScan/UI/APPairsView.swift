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
            List {
                Section {
                    Picker("Band", selection: $band) {
                        ForEach(WiFiBand.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("Wall loss uses the material library. Estimated path loss = free-space loss + wall loss, a planning estimate, not a measurement. Height is ignored when finding walls.")
                }
                if pairs.isEmpty {
                    Text("Place at least two APs to see distances.").foregroundStyle(.secondary)
                }
                ForEach(Array(pairs.enumerated()), id: \.offset) { _, p in
                    Section("\(names[p.apA] ?? p.apA)  ↔  \(names[p.apB] ?? p.apB)") {
                        LabeledContent("Distance (plan / 3D)", value: "\(p.distance2dM.metres) / \(p.distance3dM.metres)")
                        if p.floorA == p.floorB {
                            LabeledContent("Walls crossed", value: "\(p.crossings.count)")
                            ForEach(Array(p.crossings.enumerated()), id: \.offset) { _, c in
                                HStack {
                                    Text("\(c.wallId)\(c.openingId.map { " (\(c.through.rawValue) \($0))" } ?? "")")
                                    Spacer()
                                    Text("\(project.materials.material(c.materialId).name) · \(c.attenuationDb[band].dB)")
                                        .foregroundStyle(.secondary)
                                }
                                .font(.caption)
                            }
                        } else {
                            LabeledContent("Floor slabs between", value: "\(p.slabsCrossed)")
                        }
                        LabeledContent("Wall/slab loss", value: p.obstructionDb[band].dB)
                        LabeledContent("Est. path loss", value: p.estimatedPathLossDb[band].dB)
                    }
                }
            }
            .navigationTitle("AP pairs")
        }
    }
}
