import SwiftUI

struct FloorRoute: Hashable { var projectId: String; var floorId: String }
struct MaterialsRoute: Hashable { var projectId: String }
struct PairsRoute: Hashable { var projectId: String }

struct ProjectView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String

    @State private var showAddFloor = false
    @State private var showExport = false
    @State private var showDetails = false

    private var project: SiteProject? { store.project(projectId) }

    var body: some View {
        if let project {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    hero(project)

                    SectionTitle(title: "Floors", trailing: "\(project.floors.count)")
                    ForEach(project.floors.sorted { $0.level > $1.level }) { f in
                        NavigationLink(value: FloorRoute(projectId: projectId, floorId: f.id)) {
                            FloorCard(floor: f, library: project.materials)
                        }
                        .buttonStyle(TactileStyle())
                        .contextMenu {
                            Button(role: .destructive) {
                                store.update(projectId) { p in p.floors.removeAll { $0.id == f.id } }
                            } label: { Label("Delete floor", systemImage: "trash") }
                        }
                    }
                    Button { showAddFloor = true } label: { Label("Add floor", systemImage: "plus") }
                        .buttonStyle(GhostButtonStyle())

                    SectionTitle(title: "Model & export")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                        NavigationLink(value: MaterialsRoute(projectId: projectId)) {
                            tileLabel("square.stack.3d.up.fill", "Materials", "\(project.materials.materials.count) with dB per band")
                        }.buttonStyle(TactileStyle())
                        NavigationLink(value: PairsRoute(projectId: projectId)) {
                            tileLabel("point.3.connected.trianglepath.dotted", "AP pairs", "Distances & walls between")
                        }.buttonStyle(TactileStyle())
                        ActionTile(symbol: "shippingbox.fill", title: "Export for NMS", subtitle: "JSON, PNG, SVG, DXF",
                                   highlighted: true) { showExport = true }
                        ActionTile(symbol: "slider.horizontal.3", title: "Site details", subtitle: "Client, address, surveyor") {
                            showDetails = true
                        }
                        NavigationLink(value: AuditRoute(projectId: projectId)) {
                            tileLabel("clock.arrow.circlepath", "Audit log", "\(project.audit?.count ?? 0) recorded changes")
                        }.buttonStyle(TactileStyle())
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle(project.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: FloorRoute.self) { r in FloorView(projectId: r.projectId, floorId: r.floorId) }
            .navigationDestination(for: MaterialsRoute.self) { r in MaterialLibraryView(projectId: r.projectId) }
            .navigationDestination(for: PairsRoute.self) { r in APPairsView(projectId: r.projectId) }
            .navigationDestination(for: AuditRoute.self) { r in AuditLogView(projectId: r.projectId) }
            .sheet(isPresented: $showAddFloor) { AddFloorView(projectId: projectId).presentationDetents([.medium]) }
            .sheet(isPresented: $showExport) { ExportView(projectId: projectId) }
            .sheet(isPresented: $showDetails) { SiteDetailsView(projectId: projectId).presentationDetents([.medium, .large]) }
        } else {
            Text("Project not found").foregroundStyle(Theme.textDim)
        }
    }

    private func hero(_ p: SiteProject) -> some View {
        let walls = p.floors.flatMap { $0.walls }
        let confirmed = walls.filter { $0.materialSource == .confirmed }.count
        let measured = walls.filter { $0.thicknessSource != .materialDefault }.count
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow(p.building.isEmpty ? "Site" : p.building, color: Theme.accent)
                Text(p.name).font(Theme.serif(30)).foregroundStyle(Theme.text)
            }
            HStack {
                StatTile(value: "\(p.floors.count)", label: "Floors")
                StatTile(value: "\(walls.count)", label: "Walls")
                StatTile(value: "\(p.floors.reduce(0) { $0 + $1.accessPoints.count })", label: "APs", tint: Theme.ap)
            }
            if !walls.isEmpty {
                VStack(spacing: 10) {
                    progressRow("Materials confirmed", confirmed, walls.count)
                    progressRow("Thickness measured", measured, walls.count)
                }
            }
        }
        .softSurface()
        .padding(.top, 8)
    }

    private func progressRow(_ label: String, _ n: Int, _ total: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).font(Theme.caption).foregroundStyle(Theme.textDim)
                Spacer()
                Text("\(n) / \(total)").font(Theme.mono).foregroundStyle(Theme.text)
            }
            Meter(fraction: total == 0 ? 0 : Double(n) / Double(total))
        }
    }

    private func tileLabel(_ symbol: String, _ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Circle().fill(Theme.surfaceHigh).frame(width: 40, height: 40)
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
            }
            Spacer(minLength: 0)
            Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
            Text(subtitle).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(2).multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .softSurface(radius: 20, padding: 16)
    }
}

struct FloorCard: View {
    let floor: Floor
    let library: MaterialLibrary

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                if floor.hasGeometry {
                    BlueprintThumbnail(floor: floor, library: library)
                } else {
                    BlueprintRenderer.paper
                    Image(systemName: "viewfinder").font(.system(size: 22, weight: .light)).foregroundStyle(Theme.textFaint)
                }
            }
            .frame(width: 104, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline))

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(floor.name).font(Theme.title(17)).foregroundStyle(Theme.text).lineLimit(1)
                    Chip(text: "L\(floor.level)", color: Theme.accent)
                }
                if floor.hasGeometry {
                    let confirmed = floor.walls.filter { $0.materialSource == .confirmed }.count
                    Text("\(floor.walls.count) walls · \(floor.accessPoints.count) APs")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                    Meter(fraction: floor.walls.isEmpty ? 0 : Double(confirmed) / Double(floor.walls.count), height: 4)
                } else {
                    Text("Not scanned yet").font(Theme.caption).foregroundStyle(Theme.warn)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .softSurface(padding: 14)
    }
}

struct SiteDetailsView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String

    var body: some View {
        NavigationStack {
            Form {
                Section("Site") {
                    TextField("Site name", text: binding(\.name))
                    TextField("Building", text: binding(\.building))
                    TextField("Client", text: optionalBinding(\.client))
                    TextField("Address", text: optionalBinding(\.address), axis: .vertical)
                }
                .listRowBackground(Theme.surface)
                Section {
                    TextField("Surveyor", text: Binding(
                        get: { store.project(projectId)?.surveyor ?? "" },
                        set: { v in
                            UserDefaults.standard.set(v, forKey: "surveyorName")
                            store.update(projectId) { $0.surveyor = v.isEmpty ? nil : v }
                        }))
                } header: {
                    Text("Surveyor")
                } footer: {
                    Text("Shown on the report and recorded with every change in the audit log.")
                }
                .listRowBackground(Theme.surface)
                Section("Notes") {
                    TextField("Notes", text: binding(\.notes), axis: .vertical).lineLimit(3...8)
                }
                .listRowBackground(Theme.surface)
            }
            .themedForm()
            .navigationTitle("Site details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func optionalBinding(_ key: WritableKeyPath<SiteProject, String?>) -> Binding<String> {
        Binding(get: { store.project(projectId)?[keyPath: key] ?? "" },
                set: { v in store.update(projectId) { $0[keyPath: key] = v.isEmpty ? nil : v } })
    }

    private func binding(_ key: WritableKeyPath<SiteProject, String>) -> Binding<String> {
        Binding(get: { store.project(projectId)?[keyPath: key] ?? "" },
                set: { v in store.update(projectId) { $0[keyPath: key] = v } })
    }
}

struct AddFloorView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String

    @State private var name = ""
    @State private var level = 1
    @State private var floorHeight = "3.5"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (e.g. 3rd floor)", text: $name)
                    Stepper("Level \(level)", value: $level, in: -5...150)
                    HStack {
                        Text("Floor-to-floor height")
                        Spacer()
                        TextField("m", text: $floorHeight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                        Text("m").foregroundStyle(Theme.textDim)
                    }
                } footer: {
                    Text("Elevation is estimated as level × floor-to-floor height (\(String(format: "%.1f", Double(level) * (Double(floorHeight) ?? 3.5))) m). One scan can't measure it, so check it against drawings if you have them.")
                }
                .listRowBackground(Theme.surface)
            }
            .themedForm()
            .navigationTitle("Add floor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let h = Double(floorHeight.replacingOccurrences(of: ",", with: ".")) ?? 3.5
                        store.update(projectId) { p in
                            p.floors.append(Floor(id: UUID().uuidString, name: name.isEmpty ? "Level \(level)" : name,
                                                  level: level, elevationM: Double(level) * h, ceilingHeightM: nil))
                        }
                        Haptics.success()
                        dismiss()
                    }.bold()
                }
            }
            .onAppear {
                let levels = store.project(projectId)?.floors.map { $0.level } ?? []
                level = (levels.max() ?? -1) + 1
            }
        }
    }
}

#Preview("Site") {
    let store = ProjectStore.preview
    return NavigationStack { ProjectView(projectId: store.projects[0].id) }
        .environmentObject(store)
        .environmentObject(LiveScanSessions.shared)
        .preferredColorScheme(.dark)
}
