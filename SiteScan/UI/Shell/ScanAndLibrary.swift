import SwiftUI

/// Scan tab: start or resume a scan on any floor in two taps.
struct ScanLauncherView: View {
    @EnvironmentObject var store: ProjectStore
    @EnvironmentObject var router: AppRouter
    @ObservedObject private var recents = RecentFloors.shared
    @State private var siteId: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow(ScanSupport.isSupported ? "LiDAR ready" : (ScanSupport.isSimulator ? "Demo mode" : "No LiDAR on this device"),
                            color: ScanSupport.isSupported ? Theme.good : Theme.warn)
                    Text("Scan a floor").font(Theme.serif(32)).foregroundStyle(Theme.text)
                    Text(ScanSupport.isSupported ? "Pick the floor you're standing on. The New Scan sheet opens with your default mode and focus."
                                                 : "Scans here are simulated, so you can try the whole flow.")
                        .font(Theme.body).foregroundStyle(Theme.textDim)
                }
                .padding(.top, 24)

                if let last = continueFloor {
                    SectionTitle(title: "Continue where you left off")
                    NavigationLink(value: ScanFloorRoute(projectId: last.0.id, floorId: last.1.id)) {
                        floorRow(last.0, last.1, symbol: "arrow.clockwise")
                    }
                    .buttonStyle(TactileStyle(scale: 0.98))
                }

                if store.projects.isEmpty {
                    Text("Create a site first, on Home or the Sites tab.").font(Theme.body).foregroundStyle(Theme.textDim)
                        .frame(maxWidth: .infinity, alignment: .leading).softSurface()
                } else {
                    SectionTitle(title: "Site")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(store.projects) { p in
                                FilterChip(text: p.name, selected: currentSiteId == p.id) { siteId = p.id }
                            }
                        }
                    }
                    if let p = store.project(currentSiteId ?? "") {
                        ForEach(p.buildings ?? []) { b in
                            SectionTitle(title: b.name)
                            VStack(spacing: 0) {
                                let floors = SiteHierarchy.floors(p, building: b.id)
                                ForEach(Array(floors.enumerated()), id: \.element.id) { i, f in
                                    if i > 0 { Divider().overlay(Theme.hairline) }
                                    NavigationLink(value: ScanFloorRoute(projectId: p.id, floorId: f.id)) {
                                        floorRow(p, f, symbol: f.hasGeometry ? "camera.metering.matrix" : "viewfinder")
                                    }
                                    .buttonStyle(TactileStyle(scale: 0.98))
                                }
                                if floors.isEmpty {
                                    Text("No floors in this building yet.").font(Theme.caption).foregroundStyle(Theme.textDim).padding(12)
                                }
                            }
                            .softSurface(padding: 6)
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .themedBackground()
        .toolbar(.hidden, for: .navigationBar)
    }

    private var currentSiteId: String? {
        siteId ?? recents.entries.first(where: { store.project($0.projectId) != nil })?.projectId ?? store.projects.first?.id
    }

    private var continueFloor: (SiteProject, Floor)? {
        for e in recents.entries {
            if let p = store.project(e.projectId), let f = p.floors.first(where: { $0.id == e.floorId }) { return (p, f) }
        }
        return nil
    }

    private func floorRow(_ p: SiteProject, _ f: Floor, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(f.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                    Chip(text: "L\(f.level)", color: Theme.accent)
                    if let v = FloorVersioning.latest(f) { Chip(text: v.title) }
                }
                Text(f.hasGeometry ? "\(f.walls.count) walls · last scanned \((f.scannedAt ?? Date()).formatted(.relative(presentation: .named)))"
                                   : "Not scanned yet")
                    .font(Theme.caption).foregroundStyle(f.hasGeometry ? Theme.textDim : Theme.warn)
                Text(SiteHierarchy.building(of: f, in: p)?.name ?? p.name).font(Theme.caption).foregroundStyle(Theme.textFaint)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

/// Library tab: material libraries, the AP catalogue, requirement profiles and area types.
struct LibraryView: View {
    @EnvironmentObject var store: ProjectStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow("Library", color: Theme.accent)
                    Text("Reference data").font(Theme.serif(32)).foregroundStyle(Theme.text)
                    Text("Materials found shows only what your scans found on each site, building and floor. The full catalogue is the list scans choose from; each site keeps its own copy, so edits for one site never change another.")
                        .font(Theme.body).foregroundStyle(Theme.textDim)
                }
                .padding(.top, 24)

                SectionTitle(title: "Materials found", trailing: "\(store.projects.count) site(s)")
                if store.projects.isEmpty {
                    Text("Create a site to see the materials its scans find.").font(Theme.caption).foregroundStyle(Theme.textDim)
                        .frame(maxWidth: .infinity, alignment: .leading).softSurface()
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(store.projects.enumerated()), id: \.element.id) { i, p in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            NavigationLink(value: ScannedMaterialsRoute(projectId: p.id, buildingId: nil)) {
                                HStack(spacing: 12) {
                                    Image(systemName: "square.split.bottomrightquarter").foregroundStyle(Theme.accent).frame(width: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                                        let found = ScannedMaterials.summary(floors: p.floors, library: p.materials).filter { !$0.isUnknown }.count
                                        let b = p.buildings?.count ?? 1
                                        Text("\(found) found · \(b) building(s) · \(p.floors.count) floor(s)")
                                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TactileStyle(scale: 0.98))
                        }
                    }
                    .softSurface(padding: 6)
                }

                SectionTitle(title: "Full catalogue", trailing: "\(MaterialLibrary.defaults.materials.count) built in")
                VStack(spacing: 0) {
                    ForEach(Array(store.projects.enumerated()), id: \.element.id) { i, p in
                        if i > 0 { Divider().overlay(Theme.hairline) }
                        NavigationLink(value: MaterialsRoute(projectId: p.id)) {
                            HStack(spacing: 12) {
                                Image(systemName: "square.stack.3d.up.fill").foregroundStyle(Theme.accent).frame(width: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                                    let custom = p.materials.materials.filter { $0.custom == true }.count
                                    Text("\(p.materials.materials.count) to choose from, with loss values" + (custom > 0 ? " · \(custom) custom" : ""))
                                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TactileStyle(scale: 0.98))
                    }
                }
                .softSurface(padding: 6)

                SectionTitle(title: "Wi-Fi planning", trailing: "\(APCatalogStore.shared.models.count) AP models")
                VStack(spacing: 0) {
                    libraryRow(.catalog, "wifi.router", "AP catalogue", "Vendor models with bands, power and antenna patterns")
                    Divider().overlay(Theme.hairline)
                    libraryRow(.profiles, "target", "Requirement profiles", "\(RequirementProfile.builtIn.count) built in: signal, SNR and overlap targets")
                    Divider().overlay(Theme.hairline)
                    libraryRow(.areaTypes, "square.grid.3x3", "Area types", "\(AreaType.builtIn.count) built in: which profile each kind of room uses")
                }
                .softSurface(padding: 6)
                Text("Each site keeps its own copy of profiles and area types under the site's RF settings.")
                    .font(Theme.caption).foregroundStyle(Theme.textFaint)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .themedBackground()
        .toolbar(.hidden, for: .navigationBar)
    }

    private func libraryRow(_ route: LibraryRoute, _ symbol: String, _ title: String, _ text: String) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                    Text(text).font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
            }
            .padding(.horizontal, 12).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileStyle(scale: 0.98))
    }
}
