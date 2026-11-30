import SwiftUI

/// The project's material table: per-band attenuation in dB, editable.
struct MaterialLibraryView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    @State private var editing: Material?
    @State private var confirmReset = false

    private var library: MaterialLibrary { store.project(projectId)?.materials ?? .defaults }

    var body: some View {
        List {
            Section {
                Text(MaterialLibrary.placeholder).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach([MaterialUse.wall, .door, .window, .opening, .obstacle, .slab], id: \.self) { use in
                Section(use.rawValue.capitalized) {
                    ForEach(library.materials(for: use)) { m in
                        Button { editing = m } label: { row(m) }
                    }
                }
            }
            Section {
                Button("Add material") {
                    editing = Material(id: "custom_\(Int(Date().timeIntervalSince1970))", name: "New material", use: .wall,
                                       attenuationDb: BandValues(5, 7, 8), referenceThicknessM: 0.1, typicalThicknessM: 0.1,
                                       scalesWithThickness: false, colorHex: "#9C27B0", source: "Entered by surveyor")
                }
                Button("Reset to defaults", role: .destructive) { confirmReset = true }
            }
        }
        .navigationTitle("Materials")
        .sheet(item: $editing) { m in
            MaterialEditor(material: m) { saved in store.update(projectId) { $0.materials.upsert(saved) } }
        }
        .confirmationDialog("Reset all materials to the built-in values?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { store.update(projectId) { $0.materials = .defaults } }
        }
    }

    private func row(_ m: Material) -> some View {
        HStack {
            Circle().fill(Color(hex: m.colorHex)).frame(width: 12, height: 12)
            VStack(alignment: .leading) {
                Text(m.name).foregroundStyle(.primary)
                Text(WiFiBand.allCases.map { "\($0.rawValue) GHz \(m.attenuationDb[$0].dB)" }.joined(separator: " · ")
                     + (m.scalesWithThickness ? " per \(m.referenceThicknessM.cm)" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct MaterialEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var material: Material
    var onSave: (Material) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $material.name)
                Picker("Used for", selection: $material.use) {
                    ForEach([MaterialUse.wall, .door, .window, .opening, .obstacle, .slab], id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Section("Loss per pass (dB)") {
                    ForEach(WiFiBand.allCases) { band in
                        HStack {
                            Text(band.label)
                            Spacer()
                            TextField("dB", value: $material.attenuationDb[band], format: .number.precision(.fractionLength(0...1)))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                        }
                    }
                }
                Section {
                    Toggle("Scale with wall thickness", isOn: $material.scalesWithThickness)
                    HStack {
                        Text("Reference thickness")
                        Spacer()
                        TextField("m", value: $material.referenceThicknessM, format: .number.precision(.fractionLength(0...3)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                        Text("m")
                    }
                    HStack {
                        Text("Typical thickness")
                        Spacer()
                        TextField("m", value: $material.typicalThicknessM, format: .number.precision(.fractionLength(0...3)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                        Text("m")
                    }
                } footer: {
                    Text("With scaling on, a wall twice the reference thickness gets twice the loss (capped at 0.5× to 2×). Typical thickness is used when a wall's thickness wasn't measured.")
                }
                Section("Source") {
                    TextField("Where the numbers come from", text: $material.source, axis: .vertical)
                }
            }
            .navigationTitle(material.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(material); dismiss() } }
            }
        }
    }
}
