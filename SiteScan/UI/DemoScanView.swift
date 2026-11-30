import SwiftUI

/// Demo mode: plays back a simulated room-by-room scan of the sample office, then runs the
/// same face pairing as a real scan to measure wall thickness. For the Simulator and
/// devices without LiDAR. Nothing here comes from a camera.
struct DemoScanView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String

    enum Phase: Equatable { case scanning, merging, done(String) }

    @State private var groups: [[Wall]] = []
    @State private var shown = 0
    @State private var phase: Phase = .scanning

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let floor, let project {
                    BlueprintCanvas(floor: phase == .scanning || phase == .merging ? preview(of: floor) : floor,
                                    library: project.materials, layers: .constant(BlueprintLayers()),
                                    showsControls: phase != .scanning && phase != .merging, showsMinimap: false)
                        .frame(height: 380)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.hairline))
                }

                switch phase {
                case .scanning:
                    if let floor {
                        let faces = Array(groups.prefix(shown).joined())
                        HStack(alignment: .top, spacing: 12) {
                            LiveScanMap(finished: Array(groups.prefix(max(0, shown - 1)).joined()),
                                        live: shown > 0 ? groups[shown - 1] : [],
                                        outline: shown > 1 ? FloorOutlineBuilder.build(floor: previewPaired(floor, faces)).polygon : [])
                                .frame(width: 130, height: 110)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.bg))
                            ScanChecklistView(items: ScanCompleteness.floor(previewPaired(floor, faces), roomsScanned: shown), compact: true)
                        }
                        .softSurface(padding: 12)
                    }
                    ProgressView(value: Double(shown), total: Double(max(groups.count, 1)))
                    Text("Scanning room \(min(shown + 1, max(groups.count, 1))) of \(max(groups.count, 1))…")
                        .font(.headline)
                    Text("Each room reports its own wall faces with no thickness. Interior walls show up twice, a few centimetres apart (dashed grey: material still unknown).")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                case .merging:
                    ProgressView()
                    Text("Merging rooms and pairing wall faces…").font(.headline)
                case .done(let summary):
                    Label("Floor saved", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green)
                    Text(summary).font(.footnote).multilineTextAlignment(.center)
                    Text("Next: tap walls on the plan to confirm materials, turn on \"Place APs by tapping the plan\", then check AP pairs and Export.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                Spacer()
            }
            .padding()
            .themedBackground()
            .navigationTitle("Simulated scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(phaseIsDone ? "Done" : "Cancel") { dismiss() }
                }
            }
            .task { await run() }
        }
    }

    private var phaseIsDone: Bool { if case .done = phase { return true } else { return false } }

    /// Floor showing only the faces "scanned" so far.
    private func preview(of floor: Floor) -> Floor {
        var f = floor
        f.walls = groups.prefix(shown).flatMap { $0 }
        f.openings = []
        f.obstacles = []
        f.rooms = []
        if f.walls.isEmpty {
            // Keep the canvas framed on the building while nothing is visible yet.
            f.rooms = [Room(id: "frame", name: "", polygon: DemoSite.rect(0, 0, 20, 12))]
        }
        return f
    }

    /// The faces shown so far, paired the way the real scan pairs them, for the live checklist.
    private func previewPaired(_ floor: Floor, _ faces: [Wall]) -> Floor {
        var f = floor
        f.walls = WallThicknessEstimator.pairFaces(faces).walls
        f.rooms = []
        return f
    }

    private func run() async {
        guard let floor, groups.isEmpty else { return }
        groups = DemoSite.simulatedScanFaces(level: floor.level >= 1 ? 1 : 0)
        for i in 1...groups.count {
            do { try await Task.sleep(nanoseconds: 650_000_000) } catch { return }
            withAnimation { shown = i }
        }
        phase = .merging
        do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }

        let faces = groups.flatMap { $0 }
        var pairs = 0
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            pairs = DemoSite.applySimulatedScan(to: &f, faces: faces)
        }
        let wallCount = self.floor?.walls.count ?? 0
        phase = .done("\(faces.count) faces became \(wallCount) walls. Thickness measured on \(pairs) wall(s) from both faces; the rest use a default until you measure or confirm them.")
    }
}

#Preview("Simulated scan") {
    let store = ProjectStore.preview
    let p = store.projects[0]
    return DemoScanView(projectId: p.id, floorId: p.floors[0].id)
        .environmentObject(store)
        .preferredColorScheme(.dark)
}
