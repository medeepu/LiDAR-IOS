import SwiftUI
import UniformTypeIdentifiers

/// Library › Device and appliance catalogue: vendor models of IT, IoT and household equipment,
/// with size, mounting, PoE and what each does to Wi-Fi. Add your own, import and export.
struct DeviceCatalogView: View {
    @ObservedObject private var catalog = DeviceCatalogStore.shared
    @State private var text = ""
    @State private var family: DeviceFamily?
    @State private var rfOnly = false
    @State private var showImport = false
    @State private var editing: DeviceModelSpec?
    @State private var isNew = false
    @State private var message: String?
    @State private var shareURL: URL?

    private var results: [DeviceModelSpec] { DeviceCatalog.search(catalog.models, text: text, family: family, rfOnly: rfOnly) }

    var body: some View {
        let list = results
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.textFaint)
                    TextField("Vendor, model or type", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                .insetSurface()
                .padding(.top, 8)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        FilterChip(text: "Affects Wi-Fi", symbol: "wifi.exclamationmark", selected: rfOnly) { rfOnly.toggle() }
                        ForEach(DeviceFamily.allCases.filter { $0 != .other }) { f in
                            FilterChip(text: f.title, selected: family == f) { family = family == f ? nil : f }
                        }
                    }
                }
                if let message { Label(message, systemImage: "info.circle").font(Theme.caption).foregroundStyle(Theme.textDim) }
                Text("Typical values for common models. Check sizes and power against the datasheet. Blocking is a planning estimate at 5 GHz for signal passing behind the object.")
                    .font(Theme.caption).foregroundStyle(Theme.textFaint)
                SectionTitle(title: "Models", trailing: "\(list.count)")
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                        if i > 0 { Divider().overlay(Theme.hairline) }
                        NavigationLink { DeviceModelDetailView(modelId: m.id) } label: { DeviceModelRow(model: m, catalog: catalog) }
                            .buttonStyle(TactileStyle(scale: 0.99))
                    }
                    if list.isEmpty {
                        Text("No models match.").font(Theme.caption).foregroundStyle(Theme.textDim).padding(12)
                    }
                }
                .softSurface(padding: 6)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .themedBackground()
        .navigationTitle("Devices and appliances")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { isNew = true; editing = DeviceCatalog.blank(family.flatMap { f in DeviceCategory.allCases.first { $0.family == f } } ?? .camera) } label: {
                        Label("Add a model", systemImage: "plus")
                    }
                    Button { showImport = true } label: { Label("Import from file", systemImage: "square.and.arrow.down") }
                    Button { share(localOnly: false) } label: { Label("Export whole catalogue", systemImage: "square.and.arrow.up") }
                    Button { share(localOnly: true) } label: { Label("Export added and changed models", systemImage: "square.and.arrow.up.on.square") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .fileImporter(isPresented: $showImport, allowedContentTypes: [.json, .data]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let r = try catalog.importFile(try Data(contentsOf: url), name: url.lastPathComponent)
                message = "\(r.added) added, \(r.updated) updated, \(r.unchanged) already up to date."
                Haptics.success()
            } catch {
                message = "Couldn't read that file: \(error.localizedDescription)"
                Haptics.warning()
            }
        }
        .sheet(item: $editing) { m in DeviceModelEditorSheet(model: m, isNew: isNew) }
        .sheet(item: Binding(get: { shareURL.map { IdentifiedURL(url: $0) } }, set: { shareURL = $0?.url })) { item in
            ShareSheet(items: [item.url])
        }
    }

    private func share(localOnly: Bool) {
        do { shareURL = try catalog.exportFile(localOnly: localOnly) } catch { message = error.localizedDescription }
    }
}

struct DeviceModelRow: View {
    let model: DeviceModelSpec
    @ObservedObject var catalog: DeviceCatalogStore
    var selected = false

    var body: some View {
        HStack(spacing: 12) {
            DeviceIconView(category: model.category, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.title).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                    if !catalog.isBuiltIn(model.id) { Chip(text: "Your own", color: Theme.accent) }
                    else if catalog.isChanged(model.id) { Chip(text: "Changed", color: Theme.accent) }
                }
                Text([model.category.title, model.mounting.label, model.sizeText].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
            }
            Spacer(minLength: 0)
            if model.affectsRF {
                Image(systemName: "wifi.exclamationmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.warn)
                    .accessibilityLabel("Affects Wi-Fi")
            }
            if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

/// One catalogue model.
struct DeviceModelDetailView: View {
    let modelId: String
    @ObservedObject private var catalog = DeviceCatalogStore.shared
    @State private var editing: DeviceModelSpec?
    @State private var confirmRevert = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let m = catalog.model(modelId) {
            Form {
                Section {
                    HStack(spacing: 14) {
                        DeviceIconView(category: m.category, size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(m.title).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(m.category.title + " · " + m.family.title).font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Theme.glassFill)
                Section("Physical") {
                    LabeledContent("Mounting", value: m.mounting.label)
                    if let s = m.sizeText { LabeledContent("Size (W × D × H)", value: s) }
                    if let p = m.poeW { LabeledContent("PoE", value: String(format: "%.1f W", p)) }
                }
                .listRowBackground(Theme.glassFill)
                Section {
                    LabeledContent("Radios", value: m.radios.isEmpty ? "None" : m.radios.joined(separator: ", "))
                    if let b = m.blockingDb { LabeledContent("Blocking at 5 GHz", value: String(format: "%.0f dB", b)) }
                    if let rf = m.rfNote { Text(rf).font(Theme.body).foregroundStyle(Theme.text) }
                } header: { Text("Wi-Fi") }
                .listRowBackground(Theme.glassFill)
                if let n = m.notes, !n.isEmpty {
                    Section("Notes") { Text(n) }.listRowBackground(Theme.glassFill)
                }
                Section {
                    LabeledContent("Source", value: m.source == "starter" ? "Built in" : (m.source == "custom" ? "Added on this phone" : m.source))
                    Button("Edit") { editing = m }
                    if !catalog.isBuiltIn(m.id) {
                        Button("Delete", role: .destructive) { confirmRevert = true }
                    } else if catalog.isChanged(m.id) {
                        Button("Put back the built-in values", role: .destructive) { confirmRevert = true }
                    }
                }
                .listRowBackground(Theme.glassFill)
            }
            .themedForm()
            .navigationTitle(m.title)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editing) { m in DeviceModelEditorSheet(model: m, isNew: false) }
            .confirmSheet(isPresented: $confirmRevert) {
                let builtIn = catalog.isBuiltIn(m.id)
                return ConfirmSpec(title: builtIn ? "Put back the built-in values?" : "Delete this model?",
                                   message: builtIn ? "Your edits to this model are replaced by the catalogue's values."
                                                    : "Devices linked to it keep their vendor and model text.",
                                   confirmLabel: builtIn ? "Put back" : "Delete model",
                                   symbol: builtIn ? "arrow.counterclockwise" : "trash", tone: builtIn ? .caution : .destructive) {
                    catalog.revert(m.id)
                    if !builtIn { dismiss() }
                }
            }
        } else {
            Text("Model not found").foregroundStyle(Theme.textDim)
        }
    }
}

/// Adds or edits a catalogue model.
struct DeviceModelEditorSheet: View {
    @State var model: DeviceModelSpec
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var width = ""
    @State private var depth = ""
    @State private var height = ""
    @State private var poe = ""
    @State private var blocking = ""
    @State private var radios = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Vendor", text: $model.vendor)
                    TextField("Model", text: $model.model)
                    Picker("Type", selection: $model.category) {
                        ForEach(DeviceFamily.allCases) { f in
                            Section(f.title) {
                                ForEach(DeviceCategory.allCases.filter { $0.family == f }) { c in Label(c.title, systemImage: c.symbol).tag(c) }
                            }
                        }
                    }
                    Picker("Mounting", selection: $model.mounting) {
                        ForEach(DeviceMounting.allCases) { Text($0.label).tag($0) }
                    }
                }
                .listRowBackground(Theme.glassFill)
                Section {
                    number("Width", $width, "m")
                    number("Depth", $depth, "m")
                    number("Height", $height, "m")
                    number("PoE draw", $poe, "W")
                } header: { Text("Size and power") } footer: { Text("Leave blank when not known.") }
                .listRowBackground(Theme.glassFill)
                Section {
                    TextField("Radios (comma separated)", text: $radios)
                    number("Blocking at 5 GHz", $blocking, "dB")
                    TextField("What it does to Wi-Fi", text: Binding(get: { model.rfNote ?? "" }, set: { model.rfNote = $0.isEmpty ? nil : $0 }), axis: .vertical)
                } header: { Text("Wi-Fi") } footer: {
                    Text("Blocking: extra loss for signal passing through or just behind it (a fridge or steel cabinet is 15 to 20 dB). Describe interference, such as a microwave on 2.4 GHz channels 6 to 11.")
                }
                .listRowBackground(Theme.glassFill)
                Section("Notes") {
                    TextField("Notes", text: Binding(get: { model.notes ?? "" }, set: { model.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
                }
                .listRowBackground(Theme.glassFill)
            }
            .themedForm()
            .navigationTitle(isNew ? "New model" : "Edit model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(model.vendor.isEmpty && model.model.isEmpty)
                }
            }
            .onAppear {
                width = fmt(model.widthM); depth = fmt(model.depthM); height = fmt(model.heightM)
                poe = fmt(model.poeW); blocking = fmt(model.blockingDb); radios = model.radios.joined(separator: ", ")
            }
        }
        .appColorScheme()
    }

    private func number(_ label: String, _ text: Binding<String>, _ unit: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("—", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
            Text(unit).foregroundStyle(Theme.textDim).frame(width: 24, alignment: .leading)
        }
    }

    private func fmt(_ v: Double?) -> String { v.map { String(format: "%g", $0) } ?? "" }
    private func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }

    private func save() {
        var m = model
        m.widthM = num(width); m.depthM = num(depth); m.heightM = num(height)
        m.poeW = num(poe); m.blockingDb = num(blocking)
        m.radios = radios.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if m.source == "starter" || isNew { m.source = isNew ? "custom" : m.source }
        DeviceCatalogStore.shared.save(m)
        Haptics.success()
        dismiss()
    }
}

/// Picks a catalogue model for a detected device (models of its type first).
struct DeviceModelPicker: View {
    let category: DeviceCategory
    @Binding var selectedId: String?
    var onPick: (DeviceModelSpec?) -> Void
    @ObservedObject private var catalog = DeviceCatalogStore.shared
    @State private var showAll = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ofType = DeviceCatalog.models(for: category, in: catalog.models)
        let list = showAll || ofType.isEmpty ? catalog.models : ofType
        List {
            Section {
                Button {
                    selectedId = nil; onPick(nil); dismiss()
                } label: {
                    HStack { Text("No catalogue model").foregroundStyle(Theme.text); Spacer(); if selectedId == nil { Image(systemName: "checkmark").foregroundStyle(Theme.accent) } }
                }
            }
            .listRowBackground(Theme.glassFill)
            Section {
                ForEach(list) { m in
                    Button {
                        selectedId = m.id; onPick(m); dismiss()
                    } label: { DeviceModelRow(model: m, catalog: catalog, selected: selectedId == m.id) }
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 8))
                }
            } header: {
                Text(showAll || ofType.isEmpty ? "All models" : "\(category.title) models")
            } footer: {
                if !ofType.isEmpty {
                    Button(showAll ? "Show only \(category.title.lowercased()) models" : "Show every type") { showAll.toggle() }
                        .font(Theme.caption)
                }
            }
            .listRowBackground(Theme.glassFill)
        }
        .themedForm()
        .navigationTitle("Catalogue model")
        .navigationBarTitleDisplayMode(.inline)
    }
}
