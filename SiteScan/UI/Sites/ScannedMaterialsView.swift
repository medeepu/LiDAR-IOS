import SwiftUI

/// Opens the materials found on a site, or on one building of it.
struct ScannedMaterialsRoute: Hashable { var projectId: String; var buildingId: String? }

/// Just the materials scanned on a site or a building: wall length and area per material,
/// thickness range, doors, windows and objects, how many walls are confirmed, and the floors
/// they are on. Shareable as CSV. The full library stays under Materials.
struct ScannedMaterialsView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    @State var buildingId: String?

    /// One floor only, when picked.
    @State private var floorId: String?
    @State private var scope: ScannedMaterials.Scope = .all
    @State private var expanded: Set<String> = []
    @State private var csvURL: URL?

    private var project: SiteProject? { store.project(projectId) }

    /// Floors of the site or building picked.
    private func scopeFloors(_ p: SiteProject) -> [Floor] {
        guard let buildingId else { return p.floors.sorted { $0.level > $1.level } }
        return SiteHierarchy.floors(p, building: buildingId)
    }

    private func floors(_ p: SiteProject) -> [Floor] {
        let all = scopeFloors(p)
        guard let floorId, let f = all.first(where: { $0.id == floorId }) else { return all }
        return [f]
    }

    private func placeName(_ p: SiteProject) -> String {
        if let floorId, let f = p.floors.first(where: { $0.id == floorId }) { return SiteHierarchy.floorLabel(f, in: p) }
        guard let buildingId, let b = p.buildings?.first(where: { $0.id == buildingId }) else { return p.name }
        return b.name
    }

    var body: some View {
        if let project {
            let _ = SiteUnits.apply(project)
            let list = floors(project)
            let rows = ScannedMaterials.summary(floors: list, library: project.materials, scope: scope,
                                                floorName: { SiteHierarchy.floorLabel($0, in: project) })
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    let buildings = project.buildings ?? []
                    if buildings.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                FilterChip(text: "Whole site", selected: buildingId == nil) { buildingId = nil; floorId = nil }
                                ForEach(buildings) { b in
                                    FilterChip(text: b.name, symbol: b.isOutdoor == true ? "tree" : "building.2",
                                               selected: buildingId == b.id) { buildingId = b.id; floorId = nil }
                                }
                            }
                        }
                    }
                    let inScope = scopeFloors(project)
                    if inScope.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                FilterChip(text: "All floors", selected: floorId == nil) { floorId = nil }
                                ForEach(inScope) { f in
                                    FilterChip(text: f.name, symbol: "square.3.layers.3d", selected: floorId == f.id) { floorId = f.id }
                                }
                            }
                        }
                    }
                    Picker("Show", selection: $scope) {
                        ForEach(ScannedMaterials.Scope.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    summary(rows, floors: list)

                    if rows.isEmpty {
                        Text(list.contains { $0.hasGeometry }
                             ? "No confirmed materials yet. Confirm wall materials on a floor, or show all."
                             : "Nothing scanned here yet. Materials appear once a floor is scanned or drawn.")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .softSurface()
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                materialRow(r)
                            }
                        }
                        .softSurface(padding: 6)
                    }
                    Text("Wall area is length times height. Losses are the library values at the reference thickness; the plan scales them with each wall's measured thickness. Edit a material's values under Materials.")
                        .font(Theme.caption).foregroundStyle(Theme.textFaint)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 8)
                .padding(.bottom, 30)
            }
            .themedBackground()
            .navigationTitle("Materials scanned")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .secondaryAction) {
                    NavigationLink(value: MaterialsRoute(projectId: projectId)) {
                        Label("Full catalogue (\(project.materials.materials.count))", systemImage: "square.stack.3d.up")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let csvURL {
                        ShareLink(item: csvURL) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Share as CSV")
                    }
                }
            }
            .task(id: "\(buildingId ?? "site")|\(floorId ?? "all")|\(scope.rawValue)|\(project.updatedAt.timeIntervalSince1970)") {
                csvURL = writeCSV(rows, name: placeName(project))
            }
        } else {
            Text("Site not found").foregroundStyle(Theme.textDim)
        }
    }

    private func summary(_ rows: [ScannedMaterial], floors: [Floor]) -> some View {
        let known = rows.filter { !$0.isUnknown }
        let walls = rows.reduce(0) { $0 + $1.walls }
        let confirmed = rows.reduce(0) { $0 + $1.confirmedWalls }
        let unknown = rows.first { $0.isUnknown }?.walls ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                StatTile(value: "\(known.count)", label: "Materials")
                StatTile(value: "\(walls)", label: "Walls")
                StatTile(value: walls == 0 ? "–" : "\(Int((Double(confirmed) / Double(walls) * 100).rounded()))%", label: "Confirmed",
                         tint: Theme.good)
            }
            if unknown > 0 {
                Label("\(unknown) wall(s) have no material yet", systemImage: "questionmark.square.dashed")
                    .font(Theme.caption).foregroundStyle(Theme.warn)
            }
            Text("\(floors.count) floor(s) in this view")
                .font(Theme.caption).foregroundStyle(Theme.textDim)
        }
        .softSurface()
    }

    private func materialRow(_ r: ScannedMaterial) -> some View {
        let open = expanded.contains(r.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if open { expanded.remove(r.id) } else { expanded.insert(r.id) }
                Haptics.select()
            } label: {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 6).fill(Color(hex: r.colorHex)).frame(width: 26, height: 26)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.hairline))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(r.name).font(Theme.bodyBold).foregroundStyle(r.isUnknown ? Theme.warn : Theme.text).lineLimit(1)
                        Text(detail(r)).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(DisplayUnits.area(r.areaM2)).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text).monospacedDigit()
                        if r.walls > 0 && !r.isUnknown {
                            Text("\(Int((r.confirmedFraction * 100).rounded()))% confirmed")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(r.confirmedFraction >= 0.99 ? Theme.good : Theme.textFaint)
                        }
                    }
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textFaint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileStyle(scale: 0.99))
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    if !r.isUnknown {
                        Text(String(format: "Loss %.1f / %.1f / %.1f dB at 2.4 / 5 / 6 GHz · %@", r.loss.ghz2_4, r.loss.ghz5, r.loss.ghz6, r.category))
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                    ForEach(r.floors, id: \.floorId) { f in
                        NavigationLink(value: FloorRoute(projectId: projectId, floorId: f.floorId)) {
                            HStack {
                                Text(f.floorName).font(Theme.caption).foregroundStyle(Theme.text)
                                Spacer()
                                Text("\(f.walls) wall(s) · \(DisplayUnits.length(f.lengthM, digits: 1))")
                                    .font(Theme.caption).foregroundStyle(Theme.textDim).monospacedDigit()
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textFaint)
                            }
                        }
                    }
                }
                .padding(.leading, 38)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
    }

    private func detail(_ r: ScannedMaterial) -> String {
        var parts: [String] = []
        if r.walls > 0 { parts.append("\(r.walls) wall(s), \(DisplayUnits.length(r.lengthM, digits: 1))") }
        if let lo = r.thicknessMinM, let hi = r.thicknessMaxM {
            parts.append(abs(hi - lo) < 0.005 ? DisplayUnits.length(lo, digits: 2) + " thick"
                         : DisplayUnits.length(lo, digits: 2) + "–" + DisplayUnits.length(hi, digits: 2) + " thick")
        }
        if r.doors > 0 { parts.append("\(r.doors) door(s)") }
        if r.windows > 0 { parts.append("\(r.windows) window(s)") }
        if r.objects > 0 { parts.append("\(r.objects) object(s)") }
        return parts.joined(separator: " · ")
    }

    private func writeCSV(_ rows: [ScannedMaterial], name: String) -> URL? {
        guard !rows.isEmpty else { return nil }
        let schedule = ScannedMaterials.schedule(rows, title: "Materials scanned, \(name)")
        let safe = name.map { $0.isLetter || $0.isNumber ? $0 : "_" }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("materials_\(String(safe)).csv")
        do { try CSVExporter.csv(schedule).write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        return url
    }
}
