import SwiftUI

struct ClosetListRoute: Hashable { var projectId: String }

/// Every IDF and MDF in the site, with switch ports and PoE in use. Tap one to open its floor's closets and cables.
struct ClosetListView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String

    var body: some View {
        if let p = store.project(projectId) {
            let _ = SiteUnits.apply(p)
            let poe = CablePlanner.poeChecks(p, catalog: APCatalogStore.shared.models)
            let rows: [(Closet, Floor)] = p.floors.flatMap { f in (f.closets ?? []).map { ($0, f) } }
                .sorted { ($0.0.kind == .mdf ? 0 : 1, $0.1.level, $0.0.name) < ($1.0.kind == .mdf ? 0 : 1, $1.1.level, $1.0.name) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Chip(text: "\(rows.filter { $0.0.kind == .mdf }.count) MDF")
                        Chip(text: "\(rows.filter { $0.0.kind != .mdf }.count) IDF")
                        let runs = p.floors.reduce(0) { $0 + ($1.cableRuns?.count ?? 0) }
                        Chip(text: "\(runs) cable runs")
                    }
                    .padding(.top, 8)
                    if rows.isEmpty {
                        Text("No closets yet. Add them on a floor under Closets and cables.")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.0.id) { i, row in
                            let (c, f) = row
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            NavigationLink(value: InfraRoute(projectId: projectId, floorId: f.id)) {
                                closetRow(c, f, p, poe)
                            }
                            .buttonStyle(TactileStyle(scale: 0.98))
                        }
                    }
                    .softSurface(padding: 6)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Closets")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func closetRow(_ c: Closet, _ f: Floor, _ p: SiteProject, _ poe: [CablePlanner.PoECheck]) -> some View {
        let served = p.floors.flatMap { $0.cableRuns ?? [] }.filter { $0.closetId == c.id }.count
        let checks = poe.filter { $0.closetName == c.name }
        let ports = checks.reduce(0) { $0 + $1.ports }, used = checks.reduce(0) { $0 + $1.portsUsed }
        let draw = checks.reduce(0.0) { $0 + $1.drawW }, budget = checks.reduce(0.0) { $0 + $1.budgetW }
        let problem = checks.contains { $0.overBudget || $0.overPorts }
        return HStack(alignment: .top, spacing: 12) {
            Text(c.kind.short).font(.system(size: 11, weight: .heavy))
                .foregroundStyle(Color(hex: "#141414"))
                .frame(width: 34, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(c.kind == .mdf ? Color(hex: "#B48CFF") : Color(hex: "#6FA8FF")))
            VStack(alignment: .leading, spacing: 3) {
                Text(c.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                Text("\(SiteHierarchy.floorLabel(f, in: p)) · \(c.racks) rack\(c.racks == 1 ? "" : "s") · \(served) AP\(served == 1 ? "" : "s") cabled")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                if !checks.isEmpty {
                    Text("\(checks.count) switch\(checks.count == 1 ? "" : "es") · ports \(used)/\(ports) · PoE \(Int(draw))/\(Int(budget)) W")
                        .font(Theme.caption).foregroundStyle(problem ? Theme.bad : Theme.textDim)
                }
            }
            Spacer()
            if let n = c.photoFiles?.count, n > 0 {
                Label("\(n)", systemImage: "camera").font(Theme.caption).foregroundStyle(Theme.textFaint)
            }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.vertical, 10).padding(.horizontal, 8)
        .contentShape(Rectangle())
    }
}
