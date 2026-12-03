import SwiftUI

/// "Changed since last survey" on the floor page: the latest survey against the one before it,
/// per kind of object, with a link to the comparison.
///
/// Efficiency: the two saved versions don't change, so the diff runs once per new version, in
/// the background, not on every redraw.
struct SurveyChangesCard: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floor: Floor
    @State private var diff: PlanDiff?

    var body: some View {
        Group {
            if let base = SurveyChanges.baselineVersion(floor), let latest = SurveyChanges.latestSurvey(floor) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Eyebrow("Changed since last survey")
                        Spacer()
                        Text("\(base.title) → \(latest.title)").font(Theme.mono).foregroundStyle(Theme.textDim)
                    }
                    if let d = diff {
                        if d.isEmpty {
                            Label("No changes between the two surveys.", systemImage: "checkmark.circle")
                                .font(Theme.caption).foregroundStyle(Theme.good)
                        } else {
                            ForEach(SurveyChanges.byKind(d), id: \.kind) { k in
                                HStack {
                                    Text(k.kind.label).font(Theme.body).foregroundStyle(Theme.text)
                                    Spacer()
                                    if k.added > 0 { pill("+\(k.added)", DiffColors.added) }
                                    if k.removed > 0 { pill("−\(k.removed)", DiffColors.removed) }
                                    if k.moved + k.changed > 0 { pill("~\(k.moved + k.changed)", DiffColors.changed) }
                                }
                            }
                        }
                        Text("Surveyed \(latest.createdAt.formatted(date: .abbreviated, time: .omitted)), compared with \(base.createdAt.formatted(date: .abbreviated, time: .omitted)). Exported with the floor.")
                            .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                        NavigationLink(value: CompareRoute(projectId: projectId, floorId: floor.id, older: base.number, newer: latest.number)) {
                            Label("Compare on the plan", systemImage: "square.split.2x1")
                        }
                        .buttonStyle(GhostButtonStyle())
                    } else {
                        HStack(spacing: 8) { ProgressView(); Text("Comparing…").font(Theme.caption).foregroundStyle(Theme.textDim) }
                    }
                }
                .softSurface()
                .task(id: "\(base.number)-\(latest.number)") { await compute(base: base.number, latest: latest.number) }
            }
        }
    }

    private func pill(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(c)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(c.opacity(0.14)))
    }

    private func compute(base: Int, latest: Int) async {
        guard let a = store.snapshot(projectId: projectId, floorId: floor.id, number: base),
              let b = store.snapshot(projectId: projectId, floorId: floor.id, number: latest) else { return }
        let old = FloorVersioning.restore(a, onto: floor), new = FloorVersioning.restore(b, onto: floor)
        let lib = store.project(projectId)?.materials ?? .defaults
        diff = await Task.detached(priority: .utility) { PlanDiffer.diff(old: old, new: new, library: lib) }.value
    }
}
