import SwiftUI

struct ExportView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String

    @State private var options = ExportView.defaultOptions()
    @State private var result: ExportBundle.Result?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let project = store.project(projectId) {
                        checks(project)
                        formatsCard
                        optionsCard
                        buildButton(project)
                        if let result { resultCard(result) }
                        if let error {
                            Label(error, systemImage: "xmark.octagon.fill").font(Theme.caption).foregroundStyle(Theme.bad)
                        }
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
        return o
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

    private func buildButton(_ project: SiteProject) -> some View {
        Button {
            working = true
            error = nil
            // Let the button redraw before the (synchronous) export runs.
            DispatchQueue.main.async {
                do {
                    result = try ExportBundle.make(project: project, store: store, options: options)
                    Haptics.success()
                } catch let e {
                    error = e.localizedDescription
                    Haptics.warning()
                }
                working = false
            }
        } label: {
            HStack {
                if working { ProgressView().tint(Color(hex: "#141414")) }
                Text(working ? "Building and checking files…" : "Build export (\(options.formats.count) formats)")
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(working || options.formats.isEmpty)
        .opacity(options.formats.isEmpty ? 0.4 : 1)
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
        .preferredColorScheme(.dark)
}
