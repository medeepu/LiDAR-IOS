import SwiftUI
import UniformTypeIdentifiers

/// A material catalogue: search, filter by category, per-band loss, sources. With a site it
/// edits that site's own copy; without one (Library tab) it edits the app's library, which new
/// sites start from and whose added materials are copied into existing sites.
struct MaterialLibraryView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var house = MaterialLibraryStore.shared
    let projectId: String?
    @State private var editing: Material?
    @State private var confirmReset = false
    @State private var query = ""
    @State private var category: MaterialCategory?
    @State private var customOnly = false
    @State private var showImporter = false
    @State private var importPlan: ImportPlanBox?
    @State private var importName = ""
    @State private var importError: String?
    @State private var exportURL: URL?

    private var library: MaterialLibrary { projectId.flatMap { store.project($0)?.materials } ?? house.library }

    /// Changes the site's copy, or the app library (then copies new materials into the sites).
    private func mutate(_ change: (inout MaterialLibrary) -> Void) {
        if let projectId {
            store.update(projectId) { change(&$0.materials) }
        } else {
            house.update(change)
            store.addMissingMaterials(house.custom)
        }
    }

    private var filtered: [Material] {
        library.materials.filter { m in
            (category == nil || m.categoryValue == category) && (!customOnly || m.custom == true) &&
            (query.isEmpty || m.name.localizedCaseInsensitiveContains(query) || m.id.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow("\(library.materials.filter { $0.id != MaterialLibrary.unknownId }.count) materials", color: Theme.accent)
                    Text("Loss per pass, 2.4 / 5 / 6 GHz").font(Theme.serif(24)).foregroundStyle(Theme.text)
                    Text("5 GHz values follow planning-tool defaults. Other bands are scaled with the ITU-R P.2040 curve for each material. Tap one to see sources and edit it. Add your own, or import your organisation's library (JSON or CSV) from the menu.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                    Text(projectId == nil
                         ? "This is the app's library. New sites start with a copy of it, and materials you add here are also added to existing sites. Each site can still change its own copy."
                         : "This site's own copy. Changes here stay with this site. Materials for every site go in Library › Material library.")
                        .font(Theme.caption).foregroundStyle(Theme.textFaint)
                }
                .padding(.top, 8)
                if let importError {
                    Label(importError, systemImage: "exclamationmark.triangle.fill").font(Theme.caption).foregroundStyle(Theme.warn)
                }

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.textFaint)
                    TextField("Search materials", text: $query)
                        .textInputAutocapitalization(.never)
                        .foregroundStyle(Theme.text)
                }
                .insetSurface()

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        FilterChip(text: "All", selected: category == nil && !customOnly) { category = nil; customOnly = false }
                        let customCount = library.materials.filter { $0.custom == true }.count
                        if customCount > 0 {
                            FilterChip(text: "Custom \(customCount)", symbol: "person.crop.square", selected: customOnly) { customOnly.toggle() }
                        }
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
                                           category: MaterialCategory.other.rawValue, references: ["Surveyor"], custom: true)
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
        .navigationTitle(projectId == nil ? "Material library" : "Site materials")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { showImporter = true } label: { Label("Import library (JSON or CSV)…", systemImage: "square.and.arrow.down") }
                    Divider()
                    Button { export(.json, customOnly: false) } label: { Label("Export library as JSON", systemImage: "curlybraces") }
                    Button { export(.csv, customOnly: false) } label: { Label("Export library as CSV", systemImage: "tablecells") }
                    if library.materials.contains(where: { $0.custom == true }) {
                        Button { export(.json, customOnly: true) } label: { Label("Export custom materials only", systemImage: "person.crop.square") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .commaSeparatedText, .plainText]) { result in
            switch result {
            case .success(let url): readImport(url)
            case .failure(let e): importError = e.localizedDescription
            }
        }
        .sheet(item: $editing) { m in
            MaterialEditor(material: m,
                           onSave: { saved in mutate { $0.upsert(saved) } },
                           onDelete: m.custom == true && library.contains(m.id)
                               ? { mutate { $0.remove(m.id) }; Haptics.warning() } : nil,
                           canDuplicate: true)
                .id(m.id)
        }
        .sheet(item: $importPlan) { box in
            MaterialImportSheet(plan: box.plan, fileName: importName) { replace in
                mutate { MaterialLibraryIO.apply(box.plan, to: &$0, replaceChanged: replace) }
                Haptics.success()
            }
        }
        .sheet(item: Binding(get: { exportURL.map { ExportBox(url: $0) } }, set: { if $0 == nil { exportURL = nil } })) { box in
            NavigationStack {
                VStack(spacing: 16) {
                    Image(systemName: "doc.badge.arrow.up").font(.system(size: 40)).foregroundStyle(Theme.accent)
                    Text(box.url.lastPathComponent).font(Theme.bodyBold).foregroundStyle(Theme.text)
                    Text("Share it with your team, or import it into other projects from this menu.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
                    ShareLink(item: box.url) { Label("Share file", systemImage: "square.and.arrow.up") }
                        .buttonStyle(PrimaryButtonStyle())
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .themedBackground()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { exportURL = nil } } }
            }
            .presentationDetents([.medium])
            .appColorScheme()
        }
        .confirmSheet(isPresented: $confirmReset) {
            ConfirmSpec(title: "Reset all materials?",
                        message: "The library goes back to the built-in catalogue. Your custom materials and edited values are lost.",
                        confirmLabel: "Reset materials", symbol: "arrow.counterclockwise", tone: .caution) {
                if let projectId { store.update(projectId) { $0.materials = .defaults } } else { house.reset() }
            }
        }
    }
}

struct ImportPlanBox: Identifiable { let id = UUID(); let plan: MaterialLibraryIO.Plan }
private struct ExportBox: Identifiable { var id: String { url.path }; let url: URL }

extension MaterialLibraryView {
    enum FileKind { case json, csv }

    func export(_ kind: FileKind, customOnly: Bool) {
        let list = customOnly ? library.materials.filter { $0.custom == true } : library.materials
        let projectName = projectId.flatMap { store.project($0)?.name } ?? "SiteScan"
        let base = "\(projectName) materials\(customOnly ? " (custom)" : "")"
            .replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(base + (kind == .json ? ".json" : ".csv"))
        do {
            switch kind {
            case .json: try MaterialLibraryIO.json(list, name: projectName).write(to: url, options: .atomic)
            case .csv: try Data(MaterialLibraryIO.csv(list).utf8).write(to: url, options: .atomic)
            }
            importError = nil
            exportURL = url
        } catch {
            importError = "Couldn't write the file: \(error.localizedDescription)"
        }
    }

    func readImport(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let incoming = try MaterialLibraryIO.materials(from: data, base: library)
            importName = url.lastPathComponent
            importError = nil
            importPlan = ImportPlanBox(plan: MaterialLibraryIO.plan(incoming, into: library))
        } catch {
            importError = error.localizedDescription
        }
    }
}

/// What an import would do, before it's applied.
struct MaterialImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let plan: MaterialLibraryIO.Plan
    let fileName: String
    var onApply: (Bool) -> Void
    @State private var replaceChanged = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("New materials", value: "\(plan.added.count)")
                    LabeledContent("Different values for existing ids", value: "\(plan.changed.count)")
                    LabeledContent("Already identical", value: "\(plan.unchanged)")
                } header: {
                    Text(fileName)
                }
                .listRowBackground(Theme.glassFill)
                if !plan.changed.isEmpty {
                    Section {
                        Toggle("Replace existing materials with the imported values", isOn: $replaceChanged)
                    } footer: {
                        Text("Walls keep their material id, so their loss updates to the imported values.")
                    }
                    .listRowBackground(Theme.glassFill)
                }
                if !plan.problems.isEmpty {
                    Section("Check these") {
                        ForEach(plan.problems, id: \.self) { Text($0).font(Theme.caption).foregroundStyle(Theme.warn) }
                    }
                    .listRowBackground(Theme.glassFill)
                }
                if !plan.added.isEmpty {
                    Section("New") {
                        ForEach(plan.added) { MaterialRow(material: $0) }
                    }
                    .listRowBackground(Theme.glassFill)
                }
                if !plan.changed.isEmpty {
                    Section("Changed") {
                        ForEach(plan.changed) { MaterialRow(material: $0) }
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
            .scrollContentBackground(.hidden)
            .themedBackground()
            .navigationTitle("Import materials")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") { onApply(replaceChanged); dismiss() }.bold()
                        .disabled(plan.isEmpty)
                }
            }
        }
        .appColorScheme()
    }
}

struct MaterialRow: View {
    let material: Material
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Swatch(hex: material.colorHex, size: 14)
                Text(material.name).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                if material.custom == true {
                    Text("CUSTOM").font(.system(size: 9, weight: .bold)).tracking(0.8).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Capsule().strokeBorder(Theme.accent.opacity(0.6)))
                }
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
    /// Set for custom materials already in the library.
    var onDelete: (() -> Void)? = nil
    /// Shows a "Duplicate as custom" button that turns this editor into a new custom copy.
    var canDuplicate = false
    @State private var confirmDelete = false
    @State private var isNewCopy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Swatch(hex: material.colorHex, size: 22)
                        TextField("Name", text: $material.name).font(Theme.bodyBold)
                    }
                    ColorPicker("Plan colour", selection: Binding(get: { Color(hex: material.colorHex) },
                                                                  set: { material.colorHex = $0.hexString }),
                                supportsOpacity: false)
                    Picker("Used for", selection: $material.use) {
                        ForEach([MaterialUse.wall, .door, .window, .opening, .obstacle, .slab], id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    Picker("Category", selection: Binding(get: { material.categoryValue },
                                                          set: { material.category = $0.rawValue })) {
                        ForEach(MaterialCategory.allCases) { Text($0.label).tag($0) }
                    }
                }
                .listRowBackground(Theme.glassFill)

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
                .listRowBackground(Theme.glassFill)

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
                    .listRowBackground(Theme.glassFill)
                }

                if let note = material.measuredNote {
                    Section("Published measurement") { Text(note).font(Theme.caption) }
                        .listRowBackground(Theme.glassFill)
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
                .listRowBackground(Theme.glassFill)

                Section("Sources") {
                    if material.custom == true {
                        TextField("Source (lab report, calibration walk…)", text: $material.source, axis: .vertical).font(Theme.caption)
                    } else {
                        Text(material.source).font(Theme.caption)
                    }
                    ForEach(material.references ?? [], id: \.self) { key in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(key).font(Theme.mono).foregroundStyle(Theme.accent)
                            Text(MaterialReferences.all[key] ?? "Entered by the surveyor.").font(Theme.caption)
                                .foregroundStyle(Theme.textDim)
                        }
                    }
                }
                .listRowBackground(Theme.glassFill)
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    if canDuplicate && !isNewCopy {
                        Button {
                            var copy = material
                            copy.id = "custom_\(Int(Date().timeIntervalSince1970))"
                            copy.name = material.name + " (copy)"
                            copy.custom = true
                            copy.references = (material.references ?? []) + ["Surveyor"]
                            copy.source = "Copied from \(material.id). " + material.source
                            // Edit the copy in place; Save adds it as a new material, the original is untouched.
                            withAnimation { material = copy; isNewCopy = true }
                            Haptics.select()
                        } label: { Label("Duplicate as custom", systemImage: "plus.square.on.square") }
                        .buttonStyle(GhostButtonStyle())
                    }
                    if onDelete != nil && !isNewCopy {
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                            .buttonStyle(GhostButtonStyle())
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(.ultraThinMaterial)
            }
            .confirmSheet(isPresented: $confirmDelete) {
                ConfirmSpec(title: "Delete \(material.name)?",
                            message: "Walls that use it show as Unknown until you pick another material.",
                            confirmLabel: "Delete material") { onDelete?(); dismiss() }
            }
            .themedForm()
            .navigationTitle(isNewCopy ? "New custom copy" : (material.custom == true ? "Custom material" : "Material"))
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
        .appColorScheme()
}
