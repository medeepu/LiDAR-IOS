import SwiftUI

// Site RF settings (country, bands, channels, widths, power), requirement profiles and
// area types. A site keeps its own copy; the Library shows the built-in ones.

struct RFRoute: Hashable { var projectId: String }
struct ProfilesRoute: Hashable { var projectId: String? }
struct AreaTypesRoute: Hashable { var projectId: String? }

struct SiteRFSettingsView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String

    @State private var rf = RFSettings()
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                Picker("Country", selection: Binding(get: { rf.country }, set: { rf.setCountry($0) })) {
                    ForEach(Regulatory.domains) { d in Text(d.name).tag(d.code) }
                }
                Toggle("Use DFS channels", isOn: $rf.allowDFS)
                if let note = rf.domain.note { Text(note).font(Theme.caption).foregroundStyle(Theme.textDim) }
            } header: {
                Text("Regulatory")
            } footer: {
                Text(Regulatory.caveat)
            }
            .listRowBackground(Theme.glassFill)

            ForEach(WiFiBand.allCases) { band in bandSection(band) }

            Section {
                Picker("Default for rooms", selection: $rf.defaultProfileId) {
                    ForEach(rf.allProfiles) { p in Text(p.name).tag(p.id) }
                }
                NavigationLink(value: ProfilesRoute(projectId: projectId)) {
                    LabeledContent("Requirement profiles", value: "\(rf.allProfiles.count)")
                }
                NavigationLink(value: AreaTypesRoute(projectId: projectId)) {
                    LabeledContent("Area types", value: "\(rf.allAreaTypes.count)")
                }
            } header: {
                Text("Coverage targets")
            } footer: {
                Text("Each room is planned against its area type's profile, or its own override on the room screen. Rooms with no area type use the default.")
            }
            .listRowBackground(Theme.glassFill)

            Section {
                Stepper(String(format: "Client height %.1f m", prop.clientHeightM), value: propBinding(\.clientHeightM), in: 0.5...2.5, step: 0.1)
                Stepper("Noise floor \(Int(prop.noiseFloorDbm)) dBm", value: propBinding(\.noiseFloorDbm), in: -100 ... -80)
                Stepper("Fade margin \(Int(prop.fadeMarginDb)) dB", value: propBinding(\.fadeMarginDb), in: 0...15)
                Stepper(String(format: "Distance exponent indoors %.1f", prop.indoorExponent), value: propBinding(\.indoorExponent), in: 1.8...4, step: 0.1)
                Stepper(String(format: "Distance exponent outdoors %.1f", prop.outdoorExponent), value: propBinding(\.outdoorExponent), in: 1.8...4, step: 0.1)
                Stepper("Room passes at \(Int((prop.passShare * 100).rounded()))% of its area", value: propBinding(\.passShare), in: 0.5...1, step: 0.05)
                Stepper(String(format: "Test points every %.1f m", prop.gridStepM), value: propBinding(\.gridStepM), in: 0.5...3, step: 0.5)
                Picker("Default floor slab", selection: propBinding(\.slabMaterialId)) {
                    ForEach(slabMaterials) { m in Text(m.name).tag(m.id) }
                }
                if rf.propagation != nil {
                    Button("Reset to defaults") { rf.propagation = nil }
                }
            } header: {
                Text("Prediction")
            } footer: {
                Text("The planner predicts signal from the plan: free-space loss to 1 m, this exponent beyond it, plus every wall, door, window, rack row and floor slab on the way, with the AP's antenna pattern. The fade margin covers people and furniture. Walls are counted one by one, so the exponent stays close to 2.5.")
            }
            .listRowBackground(Theme.glassFill)

            let warnings = rf.warnings()
            if !warnings.isEmpty {
                Section("Check") {
                    ForEach(warnings, id: \.self) { w in
                        Label(w, systemImage: "exclamationmark.triangle.fill").font(Theme.caption).foregroundStyle(Theme.warn)
                    }
                }
                .listRowBackground(Theme.glassFill)
            }
            Section("Notes") {
                TextField("Controller, SSIDs, change window…", text: Binding(get: { rf.notes ?? "" }, set: { rf.notes = $0.isEmpty ? nil : $0 }),
                          axis: .vertical)
            }
            .listRowBackground(Theme.glassFill)
        }
        .themedForm()
        .navigationTitle("RF settings")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            rf = store.project(projectId)?.rfSettings ?? RFSettings()
            loaded = true
        }
        .onDisappear { save() }
    }

    private var prop: PropagationSettings { rf.propagation ?? PropagationSettings() }

    private func propBinding<T>(_ key: WritableKeyPath<PropagationSettings, T>) -> Binding<T> {
        Binding(get: { prop[keyPath: key] }, set: { v in
            var p = rf.propagation ?? PropagationSettings()
            p[keyPath: key] = v
            rf.propagation = p
        })
    }

    private var slabMaterials: [Material] {
        let lib = store.project(projectId)?.materials ?? .defaults
        let list = lib.materials(for: .slab)
        return list.isEmpty ? [lib.material("slab")] : list
    }

    private func save() {
        guard loaded, let p = store.project(projectId), p.rf != rf else { return }
        let value = rf
        store.update(projectId) { $0.rf = value }
    }

    @ViewBuilder
    private func bandSection(_ band: WiFiBand) -> some View {
        let allowed = rf.domain.allows(band)
        Section {
            Toggle("Use \(band.label)", isOn: Binding(get: { rf[band].enabled }, set: { rf[band].enabled = $0 }))
                .disabled(!allowed)
            if rf[band].enabled && allowed {
                Picker("Channel width", selection: Binding(get: { rf[band].widthMHz }, set: { rf[band].widthMHz = $0 })) {
                    ForEach(ChannelPlan.widths(for: band), id: \.self) { Text("\($0) MHz").tag($0) }
                }
                if band == .ghz6 {
                    Toggle("PSC channels only", isOn: Binding(get: { rf.pscOnly6 == true }, set: { rf.pscOnly6 = $0 ? true : nil }))
                }
                channelGrid(band)
                Stepper(value: Binding(get: { rf[band].minTxDbm }, set: { rf[band].minTxDbm = $0 }), in: 0...30) {
                    ValueRow(label: "Min power", value: "\(Int(rf[band].minTxDbm)) dBm")
                }
                Stepper(value: Binding(get: { rf[band].maxTxDbm }, set: { rf[band].maxTxDbm = $0 }), in: 0...30) {
                    ValueRow(label: "Max power", value: "\(Int(rf[band].maxTxDbm)) dBm")
                }
                if let e = rf.maxEIRP(band) {
                    ValueRow(label: "EIRP limit (\(rf.domain.code))", value: String(format: "%.0f dBm", e))
                    Text(String(format: "Radios are capped so power plus antenna gain stays within this: about %.0f dBm with a 4 dBi antenna. Typical indoor values; check the regulator.",
                                rf.allowedTxDbm(band, gainDbi: 4)))
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                let blocks = rf.usableBlocks(band)
                Text("\(blocks.count) usable \(rf[band].widthMHz) MHz channel\(blocks.count == 1 ? "" : "s"): "
                     + blocks.prefix(12).map { band == .ghz6 && rf.pscOnly6 == true && $0.widthMHz > 20 ? "\($0.label) PSC \($0.primaryChannel)" : $0.label }.joined(separator: ", ") + (blocks.count > 12 ? "…" : ""))
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
        } header: {
            Text(band.label)
        } footer: {
            if !allowed { Text("Not allowed in \(rf.domain.name).") }
        }
        .listRowBackground(Theme.glassFill)
    }

    /// Tap channels to limit the plan to them. None picked means all allowed channels.
    private func channelGrid(_ band: WiFiBand) -> some View {
        let all = rf.domain.channels(band).filter { rf.allowDFS || !Regulatory.isDFS($0, band: band) }
        let picked = Set(rf[band].channels)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(picked.isEmpty ? "All \(all.count) channels" : "\(picked.count) of \(all.count) channels")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                Spacer()
                if !picked.isEmpty { Button("All") { rf[band].channels = [] }.font(Theme.caption).buttonStyle(.borderless) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                ForEach(all, id: \.self) { ch in
                    let on = picked.contains(ch)
                    Button {
                        var list = rf[band].channels
                        if on { list.removeAll { $0 == ch } } else { list.append(ch); list.sort() }
                        rf[band].channels = list
                        Haptics.select()
                    } label: {
                        Text("\(ch)")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .foregroundStyle(on ? Theme.onAccent : (Regulatory.isDFS(ch, band: band) ? Theme.warn : Theme.text))
                            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Theme.accent : Theme.surfaceHigh))
                    }
                    .buttonStyle(.borderless)
                }
            }
            if band == .ghz5 { Text("Amber channels need DFS (radar detection).").font(.system(size: 11)).foregroundStyle(Theme.textFaint) }
        }
        .padding(.vertical, 4)
    }
}

// MARK: Requirement profiles

struct RequirementProfilesView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String?
    @State private var editing: RequirementProfile?

    private var profiles: [RequirementProfile] {
        projectId.flatMap { store.project($0)?.rfSettings.allProfiles } ?? RequirementProfile.builtIn
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(projectId == nil
                     ? "Built-in coverage targets. Each site keeps its own copy, which you can edit in the site's RF settings."
                     : "Coverage targets for this site. Rooms get one through their area type, or directly on the room screen.")
                    .font(Theme.body).foregroundStyle(Theme.textDim).padding(.top, 8)
                VStack(spacing: 0) {
                    ForEach(Array(profiles.enumerated()), id: \.element.id) { i, p in
                        if i > 0 { Divider().overlay(Theme.hairline) }
                        Button { if projectId != nil { editing = p } } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: p.noCoverage ? "wifi.slash" : "target").foregroundStyle(Theme.accent).frame(width: 26)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(p.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                                    Text(p.summary).font(Theme.caption).foregroundStyle(Theme.textDim)
                                    if !p.bands.isEmpty {
                                        Text(p.bands.map { $0.label }.joined(separator: ", ")).font(Theme.caption).foregroundStyle(Theme.textFaint)
                                    }
                                }
                                Spacer(minLength: 0)
                                if projectId != nil { Image(systemName: "pencil").foregroundStyle(Theme.textFaint) }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TactileStyle(scale: 0.98))
                    }
                }
                .softSurface(padding: 6)
                if projectId != nil {
                    Button { editing = RequirementProfile(id: "custom_" + UUID().uuidString.prefix(6).lowercased(), name: "",
                                                          minSignalDbm: -67, minSecondarySignalDbm: nil, minSNRDb: 25,
                                                          minDataRateMbps: nil, minAudibleAPs: nil, audibleLevelDbm: nil,
                                                          maxCoChannelAPs: 2, bands: [.ghz5, .ghz6]) } label: {
                        Label("Add a profile", systemImage: "plus")
                    }
                    .buttonStyle(GhostButtonStyle())
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .themedBackground()
        .navigationTitle("Requirement profiles")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { p in
            RequirementProfileEditor(profile: p, isNew: !profiles.contains { $0.id == p.id },
                                     onSave: { saved in save(saved) }, onDelete: p.builtIn ? nil : { delete(p.id) })
        }
    }

    private func save(_ p: RequirementProfile) {
        guard let id = projectId else { return }
        store.update(id) { site in
            var rf = site.rfSettings
            var list = rf.allProfiles
            if let i = list.firstIndex(where: { $0.id == p.id }) { list[i] = p } else { list.append(p) }
            rf.profiles = list
            site.rf = rf
        }
    }

    private func delete(_ pid: String) {
        guard let id = projectId else { return }
        store.update(id) { site in
            var rf = site.rfSettings
            rf.profiles = rf.allProfiles.filter { $0.id != pid }
            if rf.defaultProfileId == pid { rf.defaultProfileId = RequirementProfile.builtIn[1].id }
            site.rf = rf
            // Rooms that pointed at it fall back to their area type.
            for f in site.floors.indices {
                for r in site.floors[f].rooms.indices where site.floors[f].rooms[r].requirementId == pid {
                    site.floors[f].rooms[r].requirementId = nil
                }
            }
        }
    }
}

struct RequirementProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var profile: RequirementProfile
    let isNew: Bool
    var onSave: (RequirementProfile) -> Void
    var onDelete: (() -> Void)?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $profile.name)
                    Toggle("No coverage needed", isOn: $profile.noCoverage)
                }
                .listRowBackground(Theme.glassFill)
                if !profile.noCoverage {
                    Section("Signal") {
                        dbmStepper("Primary signal", value: $profile.minSignalDbm)
                        optionalStepper("Second AP (roaming)", value: $profile.minSecondarySignalDbm, defaultValue: -70, range: -90...(-50), unit: "dBm")
                        Stepper(value: $profile.minSNRDb, in: 5...45) { ValueRow(label: "SNR", value: "\(Int(profile.minSNRDb)) dB") }
                        optionalStepper("Data rate", value: $profile.minDataRateMbps, defaultValue: 24, range: 1...1200, unit: "Mbps", step: 6)
                    }
                    .listRowBackground(Theme.glassFill)
                    Section {
                        Stepper(value: Binding(get: { profile.maxUsersPerAP ?? 0 }, set: { profile.maxUsersPerAP = $0 == 0 ? nil : $0 }), in: 0...200, step: 5) {
                            ValueRow(label: "Users per AP", value: profile.maxUsersPerAP.map { "up to \($0)" } ?? "No limit")
                        }
                        Stepper(value: Binding(get: { profile.maxDevicesPerAP ?? 0 }, set: { profile.maxDevicesPerAP = $0 == 0 ? nil : $0 }), in: 0...400, step: 5) {
                            ValueRow(label: "Devices per AP", value: profile.maxDevicesPerAP.map { "up to \($0)" } ?? "No limit")
                        }
                    } header: { Text("Capacity") } footer: {
                        Text("People per room come from its area type (m² per person, devices per person). The planner adds APs where a room has more devices than this allows. Typical values; tune them to the apps in use.")
                    }
                    .listRowBackground(Theme.glassFill)
                    Section("Location and interference") {
                        Stepper(value: Binding(get: { profile.minAudibleAPs ?? 0 }, set: { profile.minAudibleAPs = $0 == 0 ? nil : $0; if $0 > 0 && profile.audibleLevelDbm == nil { profile.audibleLevelDbm = -75 } }),
                                in: 0...6) {
                            ValueRow(label: "APs heard everywhere", value: profile.minAudibleAPs.map { "\($0)" } ?? "Off")
                        }
                        if profile.minAudibleAPs != nil {
                            optionalStepper("…at or above", value: $profile.audibleLevelDbm, defaultValue: -75, range: -90...(-55), unit: "dBm")
                        }
                        Stepper(value: Binding(get: { profile.maxCoChannelAPs ?? 0 }, set: { profile.maxCoChannelAPs = $0 == 0 ? nil : $0 }), in: 0...6) {
                            ValueRow(label: "Max co-channel APs", value: profile.maxCoChannelAPs.map { "\($0)" } ?? "Any")
                        }
                    }
                    .listRowBackground(Theme.glassFill)
                    Section("Bands") {
                        ForEach(WiFiBand.allCases) { b in
                            Toggle(b.label, isOn: Binding(get: { profile.bands.contains(b) }, set: { on in
                                if on { if !profile.bands.contains(b) { profile.bands.append(b) } } else { profile.bands.removeAll { $0 == b } }
                            }))
                        }
                    }
                    .listRowBackground(Theme.glassFill)
                }
                Section("Notes") {
                    TextField("Notes", text: Binding(get: { profile.notes ?? "" }, set: { profile.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
                }
                .listRowBackground(Theme.glassFill)
                if let onDelete, !isNew {
                    Section { Button("Delete profile", role: .destructive) { onDelete(); dismiss() } }
                        .listRowBackground(Theme.glassFill)
                }
            }
            .themedForm()
            .navigationTitle(isNew ? "New profile" : profile.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(profile); dismiss() }.bold().disabled(profile.name.isEmpty)
                }
            }
        }
    }

    private func dbmStepper(_ label: String, value: Binding<Double>) -> some View {
        Stepper(value: value, in: -90...(-50)) { ValueRow(label: label, value: "\(Int(value.wrappedValue)) dBm") }
    }

    private func optionalStepper(_ label: String, value: Binding<Double?>, defaultValue: Double, range: ClosedRange<Double>,
                                 unit: String, step: Double = 1) -> some View {
        HStack {
            Toggle(isOn: Binding(get: { value.wrappedValue != nil }, set: { value.wrappedValue = $0 ? defaultValue : nil })) { Text(label) }
                .fixedSize()
            Spacer()
            if let v = value.wrappedValue {
                Stepper(value: Binding(get: { v }, set: { value.wrappedValue = $0 }), in: range, step: step) {
                    Text("\(Int(v)) \(unit)").font(Theme.bodyBold).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }
}

// MARK: Area types

struct AreaTypesView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String?
    @State private var editing: AreaType?

    private var rf: RFSettings { projectId.flatMap { store.project($0)?.rfSettings } ?? RFSettings() }

    var body: some View {
        let types = rf.allAreaTypes
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("What each kind of space is used for, and the coverage target that comes with it.")
                    .font(Theme.body).foregroundStyle(Theme.textDim).padding(.top, 8)
                VStack(spacing: 0) {
                    ForEach(Array(types.enumerated()), id: \.element.id) { i, a in
                        if i > 0 { Divider().overlay(Theme.hairline) }
                        Button { if projectId != nil { editing = a } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: a.symbol).foregroundStyle(Theme.accent).frame(width: 26)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(a.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                                    Text(rf.profile(a.profileId)?.name ?? "Unknown profile").font(Theme.caption).foregroundStyle(Theme.textDim)
                                    if let m = a.m2PerPerson {
                                        Text(String(format: "%.0f m² per person", m) + (a.devicesPerPerson.map { String(format: ", %.1f devices each", $0) } ?? ""))
                                            .font(Theme.caption).foregroundStyle(Theme.textFaint)
                                    }
                                }
                                Spacer(minLength: 0)
                                if projectId != nil { Image(systemName: "pencil").foregroundStyle(Theme.textFaint) }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TactileStyle(scale: 0.98))
                    }
                }
                .softSurface(padding: 6)
                if projectId != nil {
                    Button {
                        editing = AreaType(id: "custom_" + UUID().uuidString.prefix(6).lowercased(), name: "", profileId: rf.defaultProfileId,
                                           m2PerPerson: nil, devicesPerPerson: nil, symbol: "square.dashed")
                    } label: { Label("Add an area type", systemImage: "plus") }
                        .buttonStyle(GhostButtonStyle())
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .themedBackground()
        .navigationTitle("Area types")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { a in
            AreaTypeEditor(area: a, profiles: rf.allProfiles, isNew: !types.contains { $0.id == a.id },
                           onSave: { save($0) }, onDelete: a.builtIn ? nil : { delete(a.id) })
        }
    }

    private func save(_ a: AreaType) {
        guard let id = projectId else { return }
        store.update(id) { site in
            var rf = site.rfSettings
            var list = rf.allAreaTypes
            if let i = list.firstIndex(where: { $0.id == a.id }) { list[i] = a } else { list.append(a) }
            rf.areaTypes = list
            site.rf = rf
        }
    }

    private func delete(_ aid: String) {
        guard let id = projectId else { return }
        store.update(id) { site in
            var rf = site.rfSettings
            rf.areaTypes = rf.allAreaTypes.filter { $0.id != aid }
            site.rf = rf
            for f in site.floors.indices {
                for r in site.floors[f].rooms.indices where site.floors[f].rooms[r].areaTypeId == aid {
                    site.floors[f].rooms[r].areaTypeId = nil
                }
            }
        }
    }
}

struct AreaTypeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var area: AreaType
    let profiles: [RequirementProfile]
    let isNew: Bool
    var onSave: (AreaType) -> Void
    var onDelete: (() -> Void)?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $area.name)
                    Picker("Requirement", selection: $area.profileId) { ForEach(profiles) { Text($0.name).tag($0.id) } }
                    Toggle("Outdoor", isOn: $area.outdoor)
                }
                .listRowBackground(Theme.glassFill)
                Section("Capacity (for the planner)") {
                    Stepper(value: Binding(get: { area.m2PerPerson ?? 0 }, set: { area.m2PerPerson = $0 == 0 ? nil : $0 }), in: 0...200, step: 1) {
                        ValueRow(label: "Area per person", value: area.m2PerPerson.map { String(format: "%.0f m²", $0) } ?? "Not set")
                    }
                    Stepper(value: Binding(get: { area.devicesPerPerson ?? 0 }, set: { area.devicesPerPerson = $0 == 0 ? nil : $0 }), in: 0...6, step: 0.5) {
                        ValueRow(label: "Devices per person", value: area.devicesPerPerson.map { String(format: "%.1f", $0) } ?? "Not set")
                    }
                }
                .listRowBackground(Theme.glassFill)
                if let onDelete, !isNew {
                    Section { Button("Delete area type", role: .destructive) { onDelete(); dismiss() } }
                        .listRowBackground(Theme.glassFill)
                }
            }
            .themedForm()
            .navigationTitle(isNew ? "New area type" : area.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(area); dismiss() }.bold().disabled(area.name.isEmpty) }
            }
        }
    }
}

// MARK: Room target card

/// Area type and coverage target on the room screen.
struct RoomTargetCard: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    let room: Room

    var body: some View {
        let rf = store.project(projectId)?.rfSettings ?? RFSettings()
        let req = RFPlanning.requirement(for: room, rf: rf)
        let profile = req.profile, source = req.source
        let derived = room.areaTypeId == nil ? AreaType.forCategory(room.category) : nil
        DetailCard(title: "Coverage target") {
            Picker("Area type", selection: Binding(get: { room.areaTypeId ?? "" },
                                                   set: { v in store.updateRoom(projectId, floorId, room.id) { $0.areaTypeId = v.isEmpty ? nil : v } })) {
                Text(derived.flatMap { rf.areaType($0)?.name }.map { "From use (\($0))" } ?? "Not set").tag("")
                ForEach(rf.allAreaTypes) { Text($0.name).tag($0.id) }
            }
            .tint(Theme.accent)
            Picker("Requirement", selection: Binding(get: { room.requirementId ?? "" },
                                                     set: { v in store.updateRoom(projectId, floorId, room.id) { $0.requirementId = v.isEmpty ? nil : v } })) {
                Text("From area type").tag("")
                ForEach(rf.allProfiles) { Text($0.name).tag($0.id) }
            }
            .tint(Theme.accent)
            ValueRow(label: profile.name, value: source == .room ? "Set on this room" : (source == .areaType ? "From area type" : "Site default"))
            Text(profile.summary).font(Theme.caption).foregroundStyle(Theme.textDim)
        }
    }
}
