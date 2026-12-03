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
                    Text(ScanSupport.isSupported ? "Pick the floor you're on." : "Scans here are simulated.")
                        .font(Theme.body).foregroundStyle(Theme.textDim)
                }
                .padding(.top, 24)

                if let last = continueFloor {
                    SectionTitle(title: "Continue")
                    NavigationLink(value: ScanFloorRoute(projectId: last.0.id, floorId: last.1.id)) {
                        ContinueScanCard(project: last.0, floor: last.1)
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
            // Clears the floating tab bar.
            .padding(.bottom, 110)
        }
        .themedBackground(animated: true)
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
                Text(f.hasGeometry ? "\(f.walls.count) walls · \((f.scannedAt ?? Date()).formatted(.relative(presentation: .named)))"
                                   : "Not scanned yet")
                    .font(Theme.caption).foregroundStyle(f.hasGeometry ? Theme.textDim : Theme.warn)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

/// The last floor you worked on, as one card (0.18.3): a plan thumbnail, the floor and site, and
/// a lime resume button. It used to be a bare row floating on the background.
private struct ContinueScanCard: View {
    let project: SiteProject
    let floor: Floor
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                if floor.hasGeometry { BlueprintThumbnail(floor: floor, library: project.materials) }
                else {
                    BlueprintRenderer.paper
                    Image(systemName: "viewfinder").font(.system(size: 20, weight: .light)).foregroundStyle(Theme.textFaint)
                }
            }
            .frame(width: 88, height: 66)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
            VStack(alignment: .leading, spacing: 4) {
                Text(floor.name).font(Theme.title(18)).foregroundStyle(Theme.text).lineLimit(1)
                Text(project.name).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
                Text(floor.hasGeometry ? "\(floor.walls.count) walls · \((floor.scannedAt ?? Date()).formatted(.relative(presentation: .named)))"
                                       : "Not scanned yet")
                    .font(Theme.mono).foregroundStyle(floor.hasGeometry ? Theme.textFaint : Theme.warn).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "arrow.right")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Theme.accentGradient))
                .glassRim(Circle())
        }
        .softSurface(padding: 12)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the scan for this floor")
    }
}

/// Library tab: material libraries, the AP catalogue, requirement profiles and area types.
struct LibraryView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var house = MaterialLibraryStore.shared
    @ObservedObject private var devices = DeviceCatalogStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow("Library", color: Theme.accent)
                    Text("Reference data").font(Theme.serif(32)).foregroundStyle(Theme.text)
                    Text("Catalogues are shared by every site and are here even before your first site. Add your own materials, AP models and devices, or import your team's lists.")
                        .font(Theme.body).foregroundStyle(Theme.textDim)
                }
                .padding(.top, 24)

                SectionTitle(title: "Catalogues")
                VStack(spacing: 0) {
                    let custom = house.custom.count
                    libraryRow(.materials, "square.stack.3d.up.fill", "Material library",
                               "\(house.library.materials.count - 1) materials with loss per band" + (custom > 0 ? " · \(custom) your own" : ""))
                    Divider().overlay(Theme.hairline)
                    libraryRow(.catalog, "wifi.router", "AP catalogue", "\(APCatalogStore.shared.models.count) models with bands, power and antenna patterns")
                    Divider().overlay(Theme.hairline)
                    let ownDevices = devices.local.filter { !devices.isBuiltIn($0.id) }.count
                    libraryRow(.devices, "refrigerator", "Device and appliance catalogue",
                               "\(devices.models.count) models: network, security, IoT, AV and appliances that affect Wi-Fi"
                               + (ownDevices > 0 ? " · \(ownDevices) your own" : ""))
                }
                .softSurface(padding: 6)

                SectionTitle(title: "Wi-Fi planning")
                VStack(spacing: 0) {
                    libraryRow(.profiles, "target", "Requirement profiles", "\(RequirementProfile.builtIn.count) built in: signal, SNR and overlap targets")
                    Divider().overlay(Theme.hairline)
                    libraryRow(.areaTypes, "square.grid.3x3", "Area types", "\(AreaType.builtIn.count) built in: which profile each kind of room uses")
                }
                .softSurface(padding: 6)
                Text("Each site keeps its own copy of profiles and area types under the site's RF settings.")
                    .font(Theme.caption).foregroundStyle(Theme.textFaint)

                if !store.projects.isEmpty {
                    SectionTitle(title: "Materials found", trailing: "\(store.projects.count) site(s)")
                    VStack(spacing: 0) {
                        ForEach(Array(store.projects.enumerated()), id: \.element.id) { i, p in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            NavigationLink(value: ScannedMaterialsRoute(projectId: p.id, buildingId: nil)) {
                                let found = ScannedMaterials.summary(floors: p.floors, library: p.materials).filter { !$0.isUnknown }.count
                                siteRow("square.split.bottomrightquarter", p.name,
                                        "\(found) found · \(p.buildings?.count ?? 1) building(s) · \(p.floors.count) floor(s)")
                            }
                            .buttonStyle(TactileStyle(scale: 0.98))
                        }
                    }
                    .softSurface(padding: 6)

                    SectionTitle(title: "Each site's materials")
                    VStack(spacing: 0) {
                        ForEach(Array(store.projects.enumerated()), id: \.element.id) { i, p in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            NavigationLink(value: MaterialsRoute(projectId: p.id)) {
                                let custom = p.materials.materials.filter { $0.custom == true }.count
                                siteRow("square.stack.3d.up", p.name,
                                        "\(p.materials.materials.count) to choose from" + (custom > 0 ? " · \(custom) custom" : ""))
                            }
                            .buttonStyle(TactileStyle(scale: 0.98))
                        }
                    }
                    .softSurface(padding: 6)
                    Text("Each site keeps its own copy, so a change for one site never changes another.")
                        .font(Theme.caption).foregroundStyle(Theme.textFaint)
                }
            }
            .padding(.horizontal, Theme.gutter)
            // Clears the floating tab bar.
            .padding(.bottom, 110)
        }
        .themedBackground(animated: true)
        .toolbar(.hidden, for: .navigationBar)
    }

    private func siteRow(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                Text(text).font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .contentShape(Rectangle())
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
