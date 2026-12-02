import SwiftUI

struct ExportView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String

    @State private var options = ExportView.defaultOptions()
    @State private var presetId: String? = ExportView.defaultPreset()?.id
    @State private var result: ExportBundle.Result?
    @State private var error: String?
    @State private var working = false
    @State private var savingPreset = false
    @State private var presetName = ""
    @ObservedObject private var app = AppSettingsStore.shared
    /// RF readiness per floor, computed off the main thread when the site changes.
    @State private var readiness: [String: FloorReadiness] = [:]
    @State private var showReadinessGate = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let project = store.project(projectId) {
                        readinessCard(project)
                        checks(project)
                        presetsCard
                        scopeCard(project)
                        formatsCard
                        optionsCard
                        buildButton(project)
                        if let result { resultCard(result) }
                        if let error {
                            Label(error, systemImage: "xmark.octagon.fill").font(Theme.caption).foregroundStyle(Theme.bad)
                        }
                        historyCard(project)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .enterpriseDestinations()
            .task(id: store.project(projectId)?.updatedAt) { await refreshReadiness() }
            .confirmationDialog(lowReadinessTitle, isPresented: $showReadinessGate, titleVisibility: .visible) {
                Button("Export anyway") { if let p = store.project(projectId) { runExport(p) } }
                Button("Review first", role: .cancel) {}
            } message: {
                Text("Their RF predictions rest on assumed materials, thickness or heights. The export marks every assumed value and lists the open actions, so OpManager can show them.")
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Save as preset", isPresented: $savingPreset) {
                TextField("Name", text: $presetName)
                Button("Save") { savePreset() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Keeps these formats and options. Presets are shared by every site on this phone.")
            }
        }
    }

    /// Starting choices from Settings › Export.
    static func defaultOptions() -> ExportBundle.Options {
        let s = AppSettingsStore.shared.settings
        var o = ExportBundle.Options()
        let picked = Set(s.exportFormats.compactMap { ExportFormat(rawValue: $0) })
        if !picked.isEmpty { o.formats = picked }
        o.pxPerM = s.exportPxPerM
        o.includePhotos = s.exportIncludePhotos
        o.includeRawScans = s.exportIncludeRawScans
        if let p = defaultPreset() { apply(p, to: &o) }
        return o
    }

    /// The preset chosen as the default in Settings › Export, if any.
    static func defaultPreset() -> ExportPreset? {
        let s = AppSettingsStore.shared.settings
        guard let id = s.defaultExportPresetId else { return nil }
        return s.exportPresets.first { $0.id == id }
    }

    /// Copies a preset's formats and options; the floors and versions chosen stay as they are.
    static func apply(_ p: ExportPreset, to o: inout ExportBundle.Options) {
        let formats = Set(p.formats.compactMap { ExportFormat(rawValue: $0) })
        o.formats = formats.isEmpty ? Set(ExportFormat.allCases) : formats
        o.pxPerM = p.pxPerM
        o.includePhotos = p.includePhotos
        o.includeRawScans = p.includeRawScans
        o.scope.includePlannedAPs = p.includePlannedAPs
        o.presetName = p.name
    }

    private func savePreset() {
        let name = presetName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let preset = ExportPreset(id: "custom_" + UUID().uuidString.prefix(8).lowercased(), name: name,
                                  detail: options.formats.sorted { $0.rawValue < $1.rawValue }.map { $0.rawValue.uppercased() }.joined(separator: ", "),
                                  formats: options.formats.map { $0.rawValue }, pxPerM: options.pxPerM,
                                  includePhotos: options.includePhotos, includeRawScans: options.includeRawScans,
                                  includePlannedAPs: options.scope.includePlannedAPs, symbol: "star")
        app.settings.customExportPresets.append(preset)
        presetId = preset.id
        options.presetName = preset.name
        presetName = ""
        Haptics.success()
    }

    // MARK: Cards

    private func checks(_ p: SiteProject) -> some View {
        let w = warnings(p)
        return VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Pre-flight", color: Theme.accent)
            if w.isEmpty {
                Label("All walls confirmed and measured, every AP has a MAC or serial.", systemImage: "checkmark.seal.fill")
                    .font(Theme.caption).foregroundStyle(Theme.good)
            }
            ForEach(w, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle.fill").font(Theme.caption).foregroundStyle(Theme.warn)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softSurface()
        .padding(.top, 8)
    }

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Eyebrow("Preset")
                Spacer()
                Button("Save as preset") { presetName = ""; savingPreset = true }
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
            }
            .padding(.bottom, 8)
            ForEach(app.settings.exportPresets) { p in
                Button {
                    Haptics.select()
                    presetId = p.id
                    ExportView.apply(p, to: &options)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: p.symbol).font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(presetId == p.id ? Theme.accent : Theme.textFaint).frame(width: 26)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                            Text(p.detail).font(Theme.caption).foregroundStyle(Theme.textDim).multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Image(systemName: presetId == p.id ? "largecircle.fill.circle" : "circle")
                            .font(.system(size: 20)).foregroundStyle(presetId == p.id ? Theme.accent : Theme.textFaint)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileStyle(scale: 0.98))
                if p.id != app.settings.exportPresets.last?.id { Divider().overlay(Theme.hairline) }
            }
            if presetId != nil {
                Text("Changing a format or option below leaves the preset as it was.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint).padding(.top, 8)
            }
        }
        .softSurface()
    }

    private func scopeCard(_ project: SiteProject) -> some View {
        let floors = project.floors.filter { $0.hasGeometry || !$0.accessPoints.isEmpty }.sorted { $0.level < $1.level }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow("Floors and versions")
                Spacer()
                if !options.scope.floorIds.isEmpty {
                    Button("All floors") { options.scope.floorIds = [] }
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
                }
            }
            if floors.isEmpty {
                Text("No floor has a plan or APs yet.").font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            ForEach(floors) { f in
                let included = options.scope.floorIds.isEmpty || options.scope.floorIds.contains(f.id)
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: Binding(get: { included }, set: { on in setFloor(f.id, on: on, all: floors) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.name).font(Theme.bodyBold)
                            Text(floorCaption(f, project)).font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                    }
                    .tint(Theme.accent)
                    if included, let versions = f.versions, !versions.isEmpty {
                        Picker("Version", selection: Binding(get: { options.scope.versions[f.id] ?? 0 },
                                                             set: { options.scope.versions[f.id] = $0 == 0 ? nil : $0 })) {
                            Text(store.hasDraft(f) ? "Current plan (unsaved changes)" : "Latest (v\(FloorVersioning.latest(f)?.number ?? 0))").tag(0)
                            ForEach(versions.sorted { $0.number > $1.number }) { v in
                                Text("Pin v\(v.number)" + (v.label.isEmpty ? "" : " · \(v.label)")).tag(v.number)
                            }
                        }
                        .font(Theme.caption)
                    }
                }
            }
            Toggle("Include planned APs", isOn: $options.scope.includePlannedAPs).font(Theme.body).tint(Theme.accent)
            Text("Pinning a version exports that saved plan even after later edits. The export history records which version went out.")
                .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
        }
        .foregroundStyle(Theme.text)
        .softSurface()
    }

    private func floorCaption(_ f: Floor, _ p: SiteProject) -> String {
        var parts: [String] = []
        if let b = p.buildings?.first(where: { $0.id == f.buildingId }), (p.buildings?.count ?? 0) > 1 { parts.append(b.name) }
        parts.append("\(f.accessPoints.count) APs")
        if let n = options.scope.versions[f.id] { parts.append("pinned to v\(n)") }
        else if store.hasDraft(f) { parts.append("unsaved changes") }
        return parts.joined(separator: " · ")
    }

    private func setFloor(_ id: String, on: Bool, all: [Floor]) {
        var ids = options.scope.floorIds.isEmpty ? Set(all.map { $0.id }) : options.scope.floorIds
        if on { ids.insert(id) } else { ids.remove(id); options.scope.versions[id] = nil }
        // Every floor ticked is the same as no filter, so new floors are included by default.
        options.scope.floorIds = ids.count == all.count ? [] : ids
    }

    private func historyCard(_ project: SiteProject) -> some View {
        let history = (project.exportHistory ?? []).sorted { $0.at > $1.at }
        return VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Export history")
            if let last = history.first {
                let changed = ExportHistory.changedSince(last, project: project) { store.hasDraft($0) }
                if changed.isEmpty {
                    Label("Nothing changed since the last export.", systemImage: "checkmark.circle.fill")
                        .font(Theme.caption).foregroundStyle(Theme.good)
                } else {
                    Label("Changed since the last export: " + changed.joined(separator: ", "), systemImage: "arrow.triangle.2.circlepath")
                        .font(Theme.caption).foregroundStyle(Theme.warn)
                }
            } else {
                Text("No exports from this site yet.").font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            ForEach(history.prefix(8)) { r in
                Divider().overlay(Theme.hairline)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(r.presetName ?? "Custom export").font(Theme.bodyBold).foregroundStyle(Theme.text)
                        Spacer()
                        Image(systemName: r.allValid ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 12)).foregroundStyle(r.allValid ? Theme.good : Theme.warn)
                    }
                    Text("\(DisplayDates.dateTime(r.at))" + (r.author.isEmpty ? "" : " · \(r.author)")
                         + " · \(r.files) files · \(ByteCountFormatter.string(fromByteCount: Int64(r.bytes), countStyle: .file))")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                    Text(r.floorVersions.keys.sorted { (r.floorNames[$0] ?? "") < (r.floorNames[$1] ?? "") }
                            .map { "\(r.floorNames[$0] ?? "Floor") \(r.versionText(floorId: $0) ?? "")" }.joined(separator: ", "))
                        .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softSurface()
    }

    private var formatsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Eyebrow("Formats")
                Spacer()
                Button(options.formats.count == ExportFormat.allCases.count ? "None" : "All") {
                    Haptics.select()
                    options.formats = options.formats.count == ExportFormat.allCases.count ? [] : Set(ExportFormat.allCases)
                }
                .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
            }
            .padding(.bottom, 8)
            ForEach(ExportFormat.allCases) { f in
                Button {
                    Haptics.select()
                    if options.formats.contains(f) { options.formats.remove(f) } else { options.formats.insert(f) }
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: f.symbol).font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(options.formats.contains(f) ? Theme.accent : Theme.textFaint)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                            Text(f.detail).font(Theme.caption).foregroundStyle(Theme.textDim).multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Image(systemName: options.formats.contains(f) ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20)).foregroundStyle(options.formats.contains(f) ? Theme.accent : Theme.textFaint)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileStyle(scale: 0.98))
                if f != ExportFormat.allCases.last { Divider().overlay(Theme.hairline) }
            }
            Text("DWG: open the DXF in AutoCAD (or the free ODA File Converter) and save as DWG. DWG is a closed format with no free writer. Ekahau: import the DXF or PNG as the floor plan and map the WALL_* layers to wall types. Ekahau's .esx project format isn't published, so SiteScan doesn't write it.")
                .font(.system(size: 11)).foregroundStyle(Theme.textFaint).padding(.top, 10)
        }
        .softSurface()
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Options")
            Stepper(value: $options.pxPerM, in: 20...200, step: 10) {
                ValueRow(label: "Plan image scale", value: "\(Int(options.pxPerM)) px/m")
            }
            Toggle("Include photos", isOn: $options.includePhotos).font(Theme.body).tint(Theme.accent)
            Toggle("Include raw RoomPlan scans", isOn: $options.includeRawScans).font(Theme.body).tint(Theme.accent)
        }
        .foregroundStyle(Theme.text)
        .softSurface()
    }

    // MARK: RF readiness check

    private func floorsInScope(_ p: SiteProject) -> [Floor] {
        p.floors.filter { $0.hasGeometry && (options.scope.floorIds.isEmpty || options.scope.floorIds.contains($0.id)) }
            .sorted { $0.level < $1.level }
    }

    private func lowFloors(_ p: SiteProject) -> [Floor] {
        floorsInScope(p).filter { (readiness[$0.id]?.score ?? 100) < SurveyReadiness.exportWarnBelow }
    }

    private var lowReadinessTitle: String {
        guard let p = store.project(projectId) else { return "" }
        let n = lowFloors(p).count
        return "\(n) floor\(n == 1 ? " is" : "s are") below \(SurveyReadiness.exportWarnBelow)% RF readiness"
    }

    private func refreshReadiness() async {
        guard let p = store.project(projectId) else { return }
        let mount = app.settings.requireMountPhoto
        readiness = await Task.detached(priority: .userInitiated) {
            var out: [String: FloorReadiness] = [:]
            for f in p.floors where f.hasGeometry { out[f.id] = SurveyReadiness.evaluate(floor: f, project: p, requireMountPhoto: mount) }
            return out
        }.value
    }

    private func readinessCard(_ p: SiteProject) -> some View {
        let floors = floorsInScope(p)
        let low = lowFloors(p).count
        return VStack(alignment: .leading, spacing: 10) {
            Eyebrow("RF readiness check", color: Theme.accent)
            if floors.isEmpty {
                Text("No scanned floors in this export.").font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            ForEach(floors) { f in
                NavigationLink(value: ReadinessRoute(projectId: projectId, floorId: f.id)) {
                    HStack(spacing: 10) {
                        Text(f.name.isEmpty ? "Level \(f.level)" : f.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                        Spacer()
                        if let r = readiness[f.id] {
                            Text("\(r.score)%").font(Theme.mono).foregroundStyle(r.state.color)
                            Chip(text: r.state.floorBadge, color: r.state.color)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileStyle(scale: 0.98))
            }
            Text(low > 0
                 ? "\(low) floor(s) below \(SurveyReadiness.exportWarnBelow)%. You can still export; assumed values are marked in the file."
                 : "Scan completeness and RF readiness are scored separately. Tap a floor to see what is assumed.")
                .font(Theme.caption).foregroundStyle(low > 0 ? Theme.warn : Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softSurface()
        .padding(.top, 8)
    }

    private func buildButton(_ project: SiteProject) -> some View {
        Button {
            if !lowFloors(project).isEmpty {
                showReadinessGate = true
            } else {
                runExport(project)
            }
        } label: {
            HStack {
                if working { ProgressView().tint(Theme.onAccent) }
                Text(working ? "Building and checking files…" : "Build export (\(options.formats.count) formats)")
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(working || options.formats.isEmpty)
        .opacity(options.formats.isEmpty ? 0.4 : 1)
    }

    private func runExport(_ project: SiteProject) {
        working = true
        error = nil
        // Let the button redraw before the (synchronous) export runs.
        DispatchQueue.main.async {
            do {
                let r = try ExportBundle.make(project: project, store: store, options: options)
                result = r
                record(r, project: project)
                Haptics.success()
            } catch let e {
                error = e.localizedDescription
                Haptics.warning()
            }
            working = false
        }
    }

    /// Adds the export to the site's history.
    private func record(_ r: ExportBundle.Result, project: SiteProject) {
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: r.zipURL.path)[.size]) as? NSNumber)?.intValue ?? 0
        var names: [String: String] = [:]
        for f in project.floors where r.floorVersions[f.id] != nil { names[f.id] = f.name }
        let rec = ExportRecord(id: UUID().uuidString, at: Date(), author: app.settings.surveyorName, presetName: options.presetName,
                               formats: options.formats.map { $0.rawValue }.sorted(), fileName: r.zipURL.lastPathComponent,
                               bytes: bytes, files: r.files.count, allValid: r.allValid,
                               floorVersions: r.floorVersions, floorNames: names)
        store.update(projectId) { p in p.exportHistory = ExportHistory.trimmed((p.exportHistory ?? []) + [rec]) }
    }

    private func resultCard(_ r: ExportBundle.Result) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: r.allValid ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(r.allValid ? Theme.good : Theme.warn)
                Text(r.allValid ? "All \(r.files.count) files opened and checked" : "\(r.files.filter { !$0.ok }.count) file(s) failed the check")
                    .font(Theme.bodyBold).foregroundStyle(Theme.text)
            }
            ShareLink(item: r.zipURL) {
                Label("Share \(r.zipURL.lastPathComponent)", systemImage: "square.and.arrow.up")
                    .font(Theme.bodyBold).foregroundStyle(Theme.accent)
            }
            Divider().overlay(Theme.hairline)
            ForEach(r.files) { f in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: f.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 13)).foregroundStyle(f.ok ? Theme.good : Theme.bad)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.path).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text)
                        Text("\(f.note) · \(ByteCountFormatter.string(fromByteCount: Int64(f.bytes), countStyle: .file))")
                            .font(.system(size: 11)).foregroundStyle(Theme.textDim)
                    }
                    Spacer()
                    if !f.path.hasPrefix("assets/") {
                        ShareLink(item: r.folderURL.appendingPathComponent(f.path)) {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textDim)
                        }
                    }
                }
            }
        }
        .softSurface()
    }

    private func warnings(_ p: SiteProject) -> [String] {
        var out: [String] = []
        let walls = p.floors.flatMap { $0.walls }
        let unconfirmed = walls.filter { $0.materialSource != .confirmed }.count
        if unconfirmed > 0 { out.append("\(unconfirmed) of \(walls.count) walls have an unconfirmed material.") }
        let defaulted = walls.filter { $0.thicknessSource == .materialDefault }.count
        if defaulted > 0 { out.append("\(defaulted) walls use a default thickness (not measured).") }
        let aps = p.floors.flatMap { $0.accessPoints }
        let noId = aps.filter { $0.mac.isEmpty && $0.serial.isEmpty }.count
        if noId > 0 { out.append("\(noId) AP(s) have no MAC or serial, so an NMS can't match them to live devices.") }
        if aps.isEmpty { out.append("No access points placed yet.") }
        if p.floors.allSatisfy({ !$0.hasGeometry }) { out.append("No floor has been scanned yet.") }
        for f in p.floors where f.hasGeometry {
            let o = FloorOutlineBuilder.build(floor: f)
            if !o.isClosed { out.append("\(f.name): outline not closed (\(o.openEnds.count) open wall end(s)). Some areas may be missing.") }
        }
        return out
    }
}

#Preview("Export") {
    let store = ProjectStore.preview
    return ExportView(projectId: store.projects[0].id)
        .environmentObject(store)
        .appColorScheme()
}
