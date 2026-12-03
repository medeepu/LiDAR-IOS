import SwiftUI
import UniformTypeIdentifiers

// AP catalogue screens (Library tab): browse, model detail with antenna patterns,
// pattern import, custom models, catalogue import and export, and the model picker
// used by the AP editor.

struct APModelRoute: Hashable { var id: String }
enum LibraryRoute: Hashable { case catalog, profiles, areaTypes, materials, devices }

// MARK: Polar plot

/// One cut of an antenna pattern on a polar grid (0, −10, −20, −30 dB rings).
/// Horizontal: 0° (boresight) at the top, clockwise. Vertical: 0° (horizon) to the right, 90° (down) at the bottom.
struct PolarPlot: View {
    let cut: [Double]
    let stepDeg: Double
    var vertical = false
    var range: Double = 30

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let rMax = min(size.width, size.height) / 2 - 6
            for (i, db) in [0.0, -10, -20, -30].enumerated() {
                let r = rMax * CGFloat(1 + db / range)
                guard r > 0 else { continue }
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                           with: .color(.white.opacity(i == 0 ? 0.18 : 0.08)), lineWidth: 0.8)
            }
            for k in 0..<8 {
                let a = Double(k) * .pi / 4
                var l = Path(); l.move(to: c); l.addLine(to: CGPoint(x: c.x + rMax * CGFloat(cos(a)), y: c.y + rMax * CGFloat(sin(a))))
                ctx.stroke(l, with: .color(.white.opacity(0.06)), lineWidth: 0.6)
            }
            guard !cut.isEmpty else { return }
            var path = Path()
            for i in 0...cut.count {
                let v = cut[i % cut.count]
                let deg = Double(i) * stepDeg
                let r = rMax * CGFloat(max(0, 1 + max(v, -range) / range))
                // Screen angle: horizontal 0° at the top going clockwise; vertical 0° at the right going clockwise (down).
                let screen = vertical ? deg * .pi / 180 : (deg - 90) * .pi / 180
                let p = CGPoint(x: c.x + r * CGFloat(cos(screen)), y: c.y + r * CGFloat(sin(screen)))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            ctx.fill(path, with: .color(Theme.ap.opacity(0.15)))
            ctx.stroke(path, with: .color(Theme.ap), lineWidth: 1.6)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel(vertical ? "Elevation pattern" : "Azimuth pattern")
    }
}

// MARK: Catalogue list

struct APCatalogView: View {
    @ObservedObject private var catalog = APCatalogStore.shared
    @ObservedObject private var app = AppSettingsStore.shared
    @State private var text = ""
    @State private var environment: APEnvironment?
    @State private var band: WiFiBand?
    @State private var favouritesOnly = false
    @State private var showImport = false
    @State private var newModel: APModelSpec?
    @State private var message: String?
    @State private var shareURL: URL?

    private var results: [APModelSpec] {
        let favs = Set(app.settings.favouriteModels)
        let list = APCatalog.search(catalog.models, text: text, environment: environment, band: band, favourites: favs)
        return favouritesOnly ? list.filter { favs.contains($0.id) } : list
    }

    var body: some View {
        let favs = Set(app.settings.favouriteModels)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.textFaint)
                    TextField("Vendor, model or family", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.glassFill))
                .padding(.top, 8)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        FilterChip(text: "Favourites", symbol: "star.fill", selected: favouritesOnly) { favouritesOnly.toggle() }
                        FilterChip(text: "Indoor", selected: environment == .indoor) { environment = environment == .indoor ? nil : .indoor }
                        FilterChip(text: "Outdoor", selected: environment == .outdoor) { environment = environment == .outdoor ? nil : .outdoor }
                        FilterChip(text: "6 GHz", selected: band == .ghz6) { band = band == .ghz6 ? nil : .ghz6 }
                    }
                }
                if let message { Label(message, systemImage: "info.circle").font(Theme.caption).foregroundStyle(Theme.textDim) }
                Text("Starter values are typical for each class of AP. Check gain and power against the vendor datasheet, or import the vendor's pattern file, before relying on them.")
                    .font(Theme.caption).foregroundStyle(Theme.textFaint)
                SectionTitle(title: "Models", trailing: "\(results.count)")
                VStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { i, m in
                        if i > 0 { Divider().overlay(Theme.hairline) }
                        NavigationLink(value: APModelRoute(id: m.id)) { APModelRow(model: m, favourite: favs.contains(m.id)) }
                            .buttonStyle(TactileStyle(scale: 0.98))
                    }
                    if results.isEmpty {
                        Text("No models match.").font(Theme.caption).foregroundStyle(Theme.textDim).padding(12)
                    }
                }
                .softSurface(padding: 6)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .themedBackground()
        .navigationTitle("AP catalogue")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { newModel = APModelEditorSheet.blank() } label: { Label("Add a model", systemImage: "plus") }
                    Button { showImport = true } label: { Label("Update catalogue from file", systemImage: "square.and.arrow.down") }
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
                let data = try Data(contentsOf: url)
                let r = try catalog.importFile(data, name: url.lastPathComponent)
                message = "\(r.added) added, \(r.updated) updated, \(r.unchanged) already up to date."
                Haptics.success()
            } catch {
                message = error.localizedDescription
                Haptics.warning()
            }
        }
        .sheet(item: $newModel) { m in APModelEditorSheet(model: m, isNew: true) }
        .sheet(item: Binding(get: { shareURL.map { IdentifiedURL(url: $0) } }, set: { shareURL = $0?.url })) { item in
            ShareSheet(items: [item.url])
        }
    }

    private func share(localOnly: Bool) {
        do { shareURL = try catalog.exportFile(localOnly: localOnly) } catch { message = error.localizedDescription }
    }
}


/// The system share sheet.
struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct APModelRow: View {
    let model: APModelSpec
    var favourite = false
    var selected = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: model.environment == .outdoor ? "sun.max" : (model.isDirectional ? "dot.radiowaves.forward" : "wifi.router"))
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.model).font(Theme.bodyBold).foregroundStyle(Theme.text)
                    if favourite { Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Theme.accent) }
                    if model.source != "starter" { Chip(text: model.source == "custom" ? "Custom" : "Updated", color: Theme.accent) }
                }
                Text("\(model.vendor) · \(model.generation.label) · \(model.bands.map { $0.label }.joined(separator: ", "))")
                    .font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
            }
            Spacer(minLength: 0)
            if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
            else { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: Model detail

struct APModelDetailView: View {
    @ObservedObject private var catalog = APCatalogStore.shared
    @ObservedObject private var app = AppSettingsStore.shared
    let modelId: String

    @State private var importBand: WiFiBand?
    @State private var showImporter = false
    @State private var editing: APModelSpec?
    @State private var message: String?
    @State private var confirmRevert = false

    var body: some View {
        if let m = catalog.model(modelId) {
            let favourite = app.settings.favouriteModels.contains(m.id)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Eyebrow(m.vendor + (m.family.map { " · \($0)" } ?? ""), color: Theme.accent)
                        Text(m.model).font(Theme.serif(30)).foregroundStyle(Theme.text)
                        HStack(spacing: 6) {
                            Chip(text: m.generation.label)
                            Chip(text: m.environment.label)
                            Chip(text: m.antenna.label)
                            Chip(text: m.verified ? "Checked" : "Typical values", color: m.verified ? Theme.good : Theme.warn)
                        }
                    }
                    .padding(.top, 8)
                    if let message { Label(message, systemImage: "info.circle").font(Theme.caption).foregroundStyle(Theme.textDim) }

                    DetailCard(title: "Radios") {
                        ForEach(WiFiBand.allCases) { b in
                            if m.supports(b) {
                                ValueRow(label: b.label, value: String(format: "%.0f dBm + %.1f dBi = %.0f dBm EIRP max", m.maxTxDbm[b],
                                                                         m.peakGainDbi[b], m.maxEIRP(b)))
                            }
                        }
                        if let s = m.spatialStreams { ValueRow(label: "Spatial streams", value: "\(s)") }
                        ValueRow(label: "Default mount", value: m.defaultMounting.label)
                        ValueRow(label: "PoE", value: m.poeClass?.label ?? "Not set")
                        ValueRow(label: "Mounts", value: (m.mounts ?? []).isEmpty ? "Not set" : (m.mounts ?? []).map { $0.label }.joined(separator: ", "))
                        if let n = m.notes { Text(n).font(Theme.caption).foregroundStyle(Theme.textDim) }
                    }

                    ForEach(m.bands, id: \.self) { b in patternCard(m, band: b) }

                    HStack(spacing: 10) {
                        Button {
                            var s = app.settings.favouriteModels
                            if favourite { s.removeAll { $0 == m.id } } else { s.append(m.id) }
                            app.settings.favouriteModels = s
                            Haptics.select()
                        } label: { Label(favourite ? "Favourite" : "Add to favourites", systemImage: favourite ? "star.fill" : "star") }
                            .buttonStyle(GhostButtonStyle())
                        Button { editing = m } label: { Label("Edit", systemImage: "pencil") }
                            .buttonStyle(GhostButtonStyle())
                    }
                    if catalog.local.contains(where: { $0.id == m.id }) {
                        Button(role: .destructive) { confirmRevert = true } label: {
                            Label(catalog.isBuiltIn(m.id) ? "Put back the starter values" : "Delete this model", systemImage: "arrow.uturn.backward")
                        }
                        .buttonStyle(GhostButtonStyle())
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle(m.model)
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .plainText, .commaSeparatedText, .item]) { result in
                guard case .success(let url) = result, let band = importBand else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let text = String(decoding: data, as: UTF8.self)
                    let p = try PatternFileReader.read(text, fileName: url.lastPathComponent)
                    catalog.attach(p, band: band, to: m.id)
                    message = "Pattern from \(url.lastPathComponent) attached to \(band.label)."
                    Haptics.success()
                } catch {
                    message = error.localizedDescription
                    Haptics.warning()
                }
            }
            .sheet(item: $editing) { e in APModelEditorSheet(model: e, isNew: false) }
            .confirmSheet(isPresented: $confirmRevert) {
                let builtIn = catalog.isBuiltIn(m.id)
                return ConfirmSpec(title: builtIn ? "Put back the starter values?" : "Delete \(m.model)?",
                                   message: builtIn ? "Your edits to \(m.model) are replaced by the catalogue's starter values."
                                                    : "The model is removed from the catalogue. APs that use it keep their vendor and model text.",
                                   confirmLabel: builtIn ? "Put back" : "Delete model",
                                   symbol: builtIn ? "arrow.counterclockwise" : "trash", tone: builtIn ? .caution : .destructive) {
                    catalog.revert(m.id)
                }
            }
        } else {
            Text("Model not found").foregroundStyle(Theme.textDim)
        }
    }

    private func patternCard(_ m: APModelSpec, band: WiFiBand) -> some View {
        let p = m.pattern(for: band)
        return DetailCard(title: "\(band.label) pattern", trailing: p.source == "generic" ? "Generic" : "Imported") {
            HStack(spacing: 12) {
                VStack(spacing: 4) {
                    PolarPlot(cut: p.horizontal, stepDeg: p.stepDeg)
                    Text("Azimuth").font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                VStack(spacing: 4) {
                    PolarPlot(cut: p.vertical, stepDeg: p.stepDeg, vertical: true)
                    Text("Elevation").font(Theme.caption).foregroundStyle(Theme.textDim)
                }
            }
            ValueRow(label: "Peak gain", value: String(format: "%.1f dBi", p.peakGainDbi))
            ValueRow(label: "Beamwidth (−3 dB)", value: String(format: "%.0f° az, %.0f° el", p.horizontalBeamwidthDeg, p.verticalBeamwidthDeg))
            Text(p.source == "generic" ? "Generic shape for this kind of antenna. Import the vendor's .msi, .pln or .ant file for the real pattern."
                                       : "From \(p.source.replacingOccurrences(of: "imported: ", with: "")).")
                .font(Theme.caption).foregroundStyle(Theme.textFaint)
            HStack(spacing: 10) {
                Button { importBand = band; showImporter = true } label: { Label("Import pattern file", systemImage: "square.and.arrow.down") }
                    .buttonStyle(GhostButtonStyle())
                if p.source != "generic" {
                    Button { catalog.removePattern(band: band, from: m.id) } label: { Text("Remove") }
                        .buttonStyle(GhostButtonStyle()).frame(maxWidth: 110)
                }
            }
        }
    }
}

// MARK: Model editor

struct APModelEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var catalog = APCatalogStore.shared
    @State var model: APModelSpec
    let isNew: Bool

    static func blank() -> APModelSpec {
        APModelSpec(id: "custom-" + UUID().uuidString.prefix(8).lowercased(), vendor: "", model: "", family: nil, generation: .wifi6e,
                    environment: .indoor, antenna: .internalOmni, bands: [.ghz2_4, .ghz5, .ghz6],
                    maxTxDbm: BandValues(21, 23, 23), peakGainDbi: BandValues(4, 5, 5), spatialStreams: nil,
                    defaultMounting: .ceiling, beamwidthH: nil, beamwidthV: nil, patterns: nil, notes: nil,
                    source: "custom", verified: false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Model") {
                    TextField("Vendor", text: $model.vendor)
                    TextField("Model", text: $model.model).textInputAutocapitalization(.characters)
                    TextField("Family", text: Binding(get: { model.family ?? "" }, set: { model.family = $0.isEmpty ? nil : $0 }))
                    Picker("Generation", selection: $model.generation) { ForEach(WiFiGeneration.allCases) { Text($0.label).tag($0) } }
                    Picker("Use", selection: $model.environment) { ForEach(APEnvironment.allCases) { Text($0.label).tag($0) } }
                    Picker("Antennas", selection: $model.antenna) { ForEach(AntennaKind.allCases) { Text($0.label).tag($0) } }
                    Picker("Default mount", selection: $model.defaultMounting) { ForEach(Mounting.allCases, id: \.self) { Text($0.label).tag($0) } }
                    Picker("PoE", selection: $model.poeClass) {
                        Text("Not set").tag(PoEClass?.none)
                        ForEach(PoEClass.allCases) { Text($0.label).tag(Optional($0)) }
                    }
                }
                .listRowBackground(Theme.glassFill)
                Section("Supported mounts") {
                    ForEach(Mounting.allCases, id: \.self) { m in
                        Toggle(m.label, isOn: Binding(get: { (model.mounts ?? []).contains(m) },
                                                      set: { on in
                                                          var list = model.mounts ?? []
                                                          if on { if !list.contains(m) { list.append(m) } } else { list.removeAll { $0 == m } }
                                                          model.mounts = list.isEmpty ? nil : Mounting.allCases.filter { list.contains($0) }
                                                      }))
                    }
                }
                .listRowBackground(Theme.glassFill)
                ForEach(WiFiBand.allCases) { b in
                    Section(b.label) {
                        Toggle("Has a \(b.label) radio", isOn: Binding(get: { model.bands.contains(b) }, set: { on in
                            if on { if !model.bands.contains(b) { model.bands.append(b) } } else { model.bands.removeAll { $0 == b } }
                            model.bands.sort { $0.centreMHz < $1.centreMHz }
                        }))
                        if model.bands.contains(b) {
                            Stepper(value: Binding(get: { model.maxTxDbm[b] }, set: { model.maxTxDbm[b] = $0 }), in: 0...36) {
                                ValueRow(label: "Max transmit power", value: "\(Int(model.maxTxDbm[b])) dBm")
                            }
                            Stepper(value: Binding(get: { model.peakGainDbi[b] }, set: { model.peakGainDbi[b] = $0 }), in: -5...25, step: 0.5) {
                                ValueRow(label: "Antenna gain", value: String(format: "%.1f dBi", model.peakGainDbi[b]))
                            }
                        }
                    }
                    .listRowBackground(Theme.glassFill)
                }
                if model.antenna == .internalDirectional {
                    Section("Beam") {
                        Stepper(value: Binding(get: { model.beamwidthH ?? 70 }, set: { model.beamwidthH = $0 }), in: 10...180, step: 5) {
                            ValueRow(label: "Horizontal beamwidth", value: "\(Int(model.beamwidthH ?? 70))°")
                        }
                        Stepper(value: Binding(get: { model.beamwidthV ?? 30 }, set: { model.beamwidthV = $0 }), in: 5...120, step: 5) {
                            ValueRow(label: "Vertical beamwidth", value: "\(Int(model.beamwidthV ?? 30))°")
                        }
                    }
                    .listRowBackground(Theme.glassFill)
                }
                Section {
                    Toggle("Checked against the vendor datasheet", isOn: $model.verified)
                    TextField("Notes", text: Binding(get: { model.notes ?? "" }, set: { model.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
                }
                .listRowBackground(Theme.glassFill)
            }
            .themedForm()
            .navigationTitle(isNew ? "New AP model" : "Edit \(model.model)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var m = model
                        if m.source == "starter" { m.source = "custom" }
                        catalog.save(m)
                        Haptics.success()
                        dismiss()
                    }
                    .bold()
                    .disabled(model.vendor.isEmpty || model.model.isEmpty || model.bands.isEmpty)
                }
            }
        }
    }
}

// MARK: Picker

/// Picks a catalogue model for an AP. Favourites first.
struct APModelPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var catalog = APCatalogStore.shared
    @ObservedObject private var app = AppSettingsStore.shared
    var selectedId: String?
    var onPick: (APModelSpec?) -> Void
    @State private var text = ""

    var body: some View {
        let favs = Set(app.settings.favouriteModels)
        let list = APCatalog.search(catalog.models, text: text, favourites: favs)
        NavigationStack {
            List {
                if selectedId != nil {
                    Button("No catalogue model") { onPick(nil); dismiss() }.foregroundStyle(Theme.bad)
                        .listRowBackground(Theme.glassFill)
                }
                ForEach(list) { m in
                    Button { onPick(m); dismiss() } label: {
                        APModelRow(model: m, favourite: favs.contains(m.id), selected: m.id == selectedId)
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .searchable(text: $text, prompt: "Vendor or model")
            .navigationTitle("AP model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
