import SwiftUI

/// The project's material catalog: search, filter by category, per-band loss, sources.
struct MaterialLibraryView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    @State private var editing: Material?
    @State private var confirmReset = false
    @State private var query = ""
    @State private var category: MaterialCategory?

    private var library: MaterialLibrary { store.project(projectId)?.materials ?? .defaults }

    private var filtered: [Material] {
        library.materials.filter { m in
            (category == nil || m.categoryValue == category) &&
            (query.isEmpty || m.name.localizedCaseInsensitiveContains(query) || m.id.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow("\(library.materials.count) materials", color: Theme.accent)
                    Text("Loss per pass, 2.4 / 5 / 6 GHz").font(Theme.serif(24)).foregroundStyle(Theme.text)
                    Text("5 GHz values follow planning-tool defaults. Other bands are scaled with the ITU-R P.2040 curve for each material. Tap one to see sources and edit it.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                .padding(.top, 8)

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.textFaint)
                    TextField("Search materials", text: $query)
                        .textInputAutocapitalization(.never)
                        .foregroundStyle(Theme.text)
                }
                .insetSurface()

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        FilterChip(text: "All", selected: category == nil) { category = nil }
                        ForEach(MaterialCategory.allCases.filter { c in library.materials.contains { $0.categoryValue == c } }) { c in
                            FilterChip(text: c.label, symbol: c.symbol, selected: category == c) {
                                category = category == c ? nil : c
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                let groups = Dictionary(grouping: filtered, by: { $0.categoryValue })
                ForEach(MaterialCategory.allCases.filter { groups[$0] != nil }) { c in
                    SectionTitle(title: c.label, trailing: "\(groups[c]?.count ?? 0)")
                    VStack(spacing: 0) {
                        ForEach(Array((groups[c] ?? []).enumerated()), id: \.element.id) { i, m in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            Button { Haptics.tap(); editing = m } label: { MaterialRow(material: m) }
                                .buttonStyle(TactileStyle(scale: 0.98))
                        }
                    }
                    .softSurface(padding: 6)
                }

                HStack(spacing: 12) {
                    Button {
                        editing = Material(id: "custom_\(Int(Date().timeIntervalSince1970))", name: "New material", use: .wall,
                                           attenuationDb: BandValues(5, 7, 8), referenceThicknessM: 0.1, typicalThicknessM: 0.1,
                                           scalesWithThickness: false, colorHex: "#B07CF0", source: "Entered by surveyor",
                                           category: MaterialCategory.other.rawValue, references: ["Surveyor"])
                    } label: { Label("Add material", systemImage: "plus") }
                    .buttonStyle(GhostButtonStyle())
                    Button { confirmReset = true } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(GhostButtonStyle())
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .themedBackground()
        .navigationTitle("Materials")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { m in
            MaterialEditor(material: m) { saved in store.update(projectId) { $0.materials.upsert(saved) } }
        }
        .confirmationDialog("Reset all materials to the built-in catalog? Your edits are lost.", isPresented: $confirmReset,
                            titleVisibility: .visible) {
            Button("Reset", role: .destructive) { store.update(projectId) { $0.materials = .defaults }; Haptics.warning() }
        }
    }
}

struct MaterialRow: View {
    let material: Material
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Swatch(hex: material.colorHex, size: 14)
                Text(material.name).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                if material.typicalThicknessM > 0 {
                    Text(material.typicalThicknessM.cm).font(Theme.caption).foregroundStyle(Theme.textFaint)
                }
            }
            BandBars(values: material.attenuationDb)
        }
        .padding(12)
        .contentShape(Rectangle())
    }
}

struct MaterialEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var material: Material
    var onSave: (Material) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Swatch(hex: material.colorHex, size: 22)
                        TextField("Name", text: $material.name).font(Theme.bodyBold)
                    }
                    Picker("Used for", selection: $material.use) {
                        ForEach([MaterialUse.wall, .door, .window, .opening, .obstacle, .slab], id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    Picker("Category", selection: Binding(get: { material.categoryValue },
                                                          set: { material.category = $0.rawValue })) {
                        ForEach(MaterialCategory.allCases) { Text($0.label).tag($0) }
                    }
                }
                .listRowBackground(Theme.surface)

                Section("Loss per pass (dB)") {
                    ForEach(WiFiBand.allCases) { band in
                        HStack {
                            Text(band.label)
                            Spacer()
                            TextField("dB", value: $material.attenuationDb[band], format: .number.precision(.fractionLength(0...1)))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                                .font(Theme.mono)
                        }
                    }
                }
                .listRowBackground(Theme.surface)

                if let itu = material.ituReferenceDb {
                    Section {
                        ForEach(WiFiBand.allCases) { band in
                            LabeledContent(band.label, value: String(format: "%.1f dB", itu[band]))
                        }
                    } header: {
                        Text("ITU-R P.2040 model at \(material.typicalThicknessM.cm)")
                    } footer: {
                        Text("Solid-slab physics for \(material.ituClass?.label.lowercased() ?? "this class"). Real walls with studs and voids usually lose less, which is why planning values sit lower.")
                    }
                    .listRowBackground(Theme.surface)
                }

                if let note = material.measuredNote {
                    Section("Published measurement") { Text(note).font(Theme.caption) }
                        .listRowBackground(Theme.surface)
                }

                Section {
                    Toggle("Scale with wall thickness", isOn: $material.scalesWithThickness)
                    HStack {
                        Text("Reference thickness")
                        Spacer()
                        TextField("m", value: $material.referenceThicknessM, format: .number.precision(.fractionLength(0...3)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                        Text("m").foregroundStyle(Theme.textDim)
                    }
                    HStack {
                        Text("Typical thickness")
                        Spacer()
                        TextField("m", value: $material.typicalThicknessM, format: .number.precision(.fractionLength(0...3)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                        Text("m").foregroundStyle(Theme.textDim)
                    }
                } header: {
                    Text("Thickness")
                } footer: {
                    Text("With scaling on, a wall twice the reference thickness gets twice the loss (capped at 0.5× to 2×). Typical thickness is used when a wall's thickness wasn't measured.")
                }
                .listRowBackground(Theme.surface)

                Section("Sources") {
                    Text(material.source).font(Theme.caption)
                    ForEach(material.references ?? [], id: \.self) { key in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(key).font(Theme.mono).foregroundStyle(Theme.accent)
                            Text(MaterialReferences.all[key] ?? "Entered by the surveyor.").font(Theme.caption)
                                .foregroundStyle(Theme.textDim)
                        }
                    }
                }
                .listRowBackground(Theme.surface)
            }
            .themedForm()
            .navigationTitle("Material")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(material); Haptics.success(); dismiss() }.bold()
                }
            }
        }
    }
}

#Preview("Materials") {
    let store = ProjectStore.preview
    return NavigationStack { MaterialLibraryView(projectId: store.projects[0].id) }
        .environmentObject(store)
        .preferredColorScheme(.dark)
}
