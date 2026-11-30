import SwiftUI

struct ExportView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String

    @State private var options = ExportBundle.Options()
    @State private var result: ExportBundle.Result?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                if let project = store.project(projectId) {
                    Section("Checks") {
                        ForEach(warnings(project), id: \.self) { w in
                            Label(w, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                        }
                        if warnings(project).isEmpty {
                            Label("All walls confirmed and every AP has a MAC or serial.", systemImage: "checkmark.circle")
                                .foregroundStyle(.green)
                        }
                    }
                    Section {
                        Stepper("Image scale: \(Int(options.pxPerM)) px per metre", value: $options.pxPerM, in: 20...200, step: 10)
                        Toggle("Include AP photos", isOn: $options.includePhotos)
                        Toggle("Include raw RoomPlan scans (JSON + USDZ)", isOn: $options.includeRawScans)
                    } header: {
                        Text("Options")
                    } footer: {
                        Text("You get one zip with sitemodel.json, and a PNG, SVG and DXF per floor.")
                    }
                    Section {
                        Button {
                            working = true
                            do {
                                result = try ExportBundle.make(project: project, store: store, options: options)
                                error = nil
                            } catch let e {
                                error = e.localizedDescription
                            }
                            working = false
                        } label: {
                            Label(working ? "Exporting…" : "Build export", systemImage: "shippingbox")
                        }
                        if let result {
                            ShareLink(item: result.zipURL) {
                                Label("Share \(result.zipURL.lastPathComponent)", systemImage: "square.and.arrow.up")
                            }
                            DisclosureGroup("\(result.files.count) files") {
                                ForEach(result.files, id: \.self) { Text($0).font(.caption.monospaced()) }
                            }
                        }
                        if let error { Text(error).foregroundStyle(.red) }
                    }
                }
            }
            .themedForm()
            .navigationTitle("Export")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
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
        return out
    }
}

#Preview("Export") {
    let store = ProjectStore.preview
    return ExportView(projectId: store.projects[0].id)
        .environmentObject(store)
        .preferredColorScheme(.dark)
}
