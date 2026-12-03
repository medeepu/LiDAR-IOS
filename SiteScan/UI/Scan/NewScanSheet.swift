import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Where every new scan starts: pick "from scratch" or "over a blueprint", import and scale the
/// blueprint if there is one, choose what to focus on, then start (real LiDAR, or the
/// simulated scan where there's no LiDAR).
struct NewScanSheet: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    var onStart: (ScanSetup) -> Void

    @State private var setup = AppSettingsStore.shared.settings.scanSetup
    @State private var showFileImporter = false
    @State private var photoItem: PhotosPickerItem?
    @State private var pdfCopy: URL?
    @State private var pdfPages = 0
    @State private var pdfPage = 0
    @State private var busy = false
    @State private var errorText: String?
    @State private var showScale = false

    private var floor: Floor? { store.project(projectId)?.floors.first { $0.id == floorId } }
    private var underlay: BlueprintUnderlay? { floor?.underlay }
    private var underlayImage: UIImage? { BlueprintImporter.image(for: underlay, store: store, projectId: projectId) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SectionTitle(title: "How do you want to scan?")
                    ForEach(ScanMode.allCases) { m in modeCard(m) }

                    if setup.mode == .blueprintAssisted { blueprintSection }

                    SectionTitle(title: "What kind of space?")
                    EnvironmentPicker(selection: setup.environment ?? .office) { e in
                        withAnimation(.spring(response: 0.3)) { setup = setup.with(environment: e) }
                    }
                    Text("Sets what the scan asks you to capture and what the floor needs before it is RF ready.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)

                    SectionTitle(title: "Focus")
                    focusChips
                    Text(setup.mode == .blueprintAssisted
                         ? "The drawing gives the layout. The scan adds what it can't: real wall materials and thickness, objects with their true shape, and photo evidence. Walls and rooms are still captured so the drawing can be checked."
                         : "LiDAR builds the floor plan. Coverage shows live in the camera and on the map; red areas need another pass.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)

                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill").font(Theme.caption).foregroundStyle(Theme.warn)
                    }

                    Button(startTitle) {
                        Haptics.success()
                        let s = setup
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onStart(s) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canStart)
                    .opacity(canStart ? 1 : 0.5)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 30)
            }
            .themedBackground()
            .navigationTitle("New scan")
            .navigationBarTitleDisplayMode(.inline)
            // Re-scans keep the floor's mode; a new floor starts from the last one used.
            .onAppear { if let e = floor?.surveyEnvironment { setup.environment = e } else if setup.environment == nil { setup.environment = .office } }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.pdf, .image]) { result in
                switch result {
                case .success(let url): importFile(url)
                case .failure(let e): errorText = e.localizedDescription
                }
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    busy = true
                    defer { busy = false; photoItem = nil }
                    guard let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else {
                        errorText = "Couldn't read that photo."
                        return
                    }
                    _ = BlueprintImporter.save(img, source: "image", name: "Photo", page: nil, store: store, projectId: projectId, floorId: floorId)
                    errorText = nil
                    showScale = true
                }
            }
            .sheet(isPresented: $showScale) {
                if let img = underlayImage, let u = underlay {
                    BlueprintScaleView(projectId: projectId, floorId: floorId, image: img, underlay: u)
                }
            }
        }
        .appColorScheme()
    }

    private var canStart: Bool { setup.mode == .fromScratch || underlay != nil }

    private var startTitle: String {
        let real = ScanSupport.isSupported
        switch setup.mode {
        case .fromScratch: return real ? "Start scan" : "Start simulated scan"
        case .blueprintAssisted:
            if underlay == nil { return "Import a blueprint first" }
            return real ? "Start scan over blueprint" : "Start simulated scan over blueprint"
        }
    }

    private func modeCard(_ m: ScanMode) -> some View {
        let on = setup.mode == m
        return Button {
            Haptics.select()
            withAnimation(.spring(response: 0.3)) { setup = ScanSetup.defaults(for: m).with(environment: setup.environment ?? .office) }
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: m == .fromScratch ? "viewfinder" : "map")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(on ? Theme.accent : Theme.textDim)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 5) {
                    Text(m.title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                    Text(m.subtitle).font(Theme.caption).foregroundStyle(Theme.textDim)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Theme.accent : Theme.textFaint)
            }
            .softSurface(fill: on ? Theme.accent.opacity(0.14) : Theme.glassFill)
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .strokeBorder(on ? Theme.accent.opacity(0.6) : .clear, lineWidth: 1.2))
        }
        .buttonStyle(TactileStyle(scale: 0.98))
    }

    @ViewBuilder
    private var blueprintSection: some View {
        SectionTitle(title: "Blueprint")
        VStack(alignment: .leading, spacing: 12) {
            if let img = underlayImage, let u = underlay {
                FittedBlueprintImage(image: img, markers: scaleMarkers(u), lines: u.outlinePx.map { [$0] } ?? [], closedLines: true)
                    .frame(height: 200)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                HStack(spacing: 8) {
                    Chip(text: u.originalName ?? (u.source == "pdf" ? "PDF" : "Image"))
                    Chip(text: "\(Int(u.widthPx))×\(Int(u.heightPx)) px")
                    if let m = u.metresPerPixel {
                        Chip(text: String(format: "Scaled · %.1f px/m", 1 / m), color: Theme.good)
                    } else {
                        Chip(text: "Not scaled", color: Theme.warn)
                    }
                    if u.isAligned { Chip(text: "Aligned", color: Theme.good) }
                }
                if pdfPages > 1 {
                    Stepper("Page \(pdfPage + 1) of \(pdfPages)", value: $pdfPage, in: 0...(pdfPages - 1))
                        .font(Theme.caption).foregroundStyle(Theme.text)
                        .onChange(of: pdfPage) { _, p in if let url = pdfCopy { renderPDF(url, page: p) } }
                }
                Button { showScale = true } label: {
                    Label(u.isScaled ? "Adjust scale & outline" : "Set scale & outline", systemImage: "ruler")
                }
                .buttonStyle(GhostButtonStyle())
                Text("Scale is optional: aligning two points in AR at the start of the scan also sets it. Tracing the outline makes the coverage percentage count only the building.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            } else {
                Text("Import the floor's drawing as a PDF or image. You'll align it to the room when the scan starts.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            HStack(spacing: 10) {
                Button { showFileImporter = true } label: { Label("PDF or file", systemImage: "doc.richtext") }
                    .buttonStyle(GhostButtonStyle())
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("Photo", systemImage: "photo").frame(maxWidth: .infinity)
                }
                .buttonStyle(GhostButtonStyle())
            }
            if !ScanSupport.isSupported || underlay == nil {
                Button {
                    let level = floor?.level ?? 0
                    if BlueprintImporter.importDemoBlueprint(level: level, store: store, projectId: projectId, floorId: floorId) == nil {
                        errorText = "Couldn't draw the sample blueprint."
                    }
                    pdfPages = 0
                } label: {
                    Label("Use the sample drawing", systemImage: "sparkles").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
                }
            }
            if busy { ProgressView().tint(Theme.accent) }
        }
        .softSurface()
    }

    private var focusChips: some View {
        let cols = [GridItem(.adaptive(minimum: 150), spacing: 8)]
        return LazyVGrid(columns: cols, alignment: .leading, spacing: 8) {
            ForEach(ScanFocus.allCases) { f in
                FilterChip(text: f.title, symbol: f.symbol, selected: setup.focus.contains(f)) {
                    if setup.focus.contains(f) { setup.focus.remove(f) } else { setup.focus.insert(f) }
                }
            }
        }
    }

    private func scaleMarkers(_ u: BlueprintUnderlay) -> [FittedBlueprintImage.Marker] {
        [u.scaleA, u.scaleB].enumerated().compactMap { i, p in
            p.map { FittedBlueprintImage.Marker(px: $0, label: i == 0 ? "A" : "B", color: Theme.accentDeep) }
        }
    }

    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        busy = true
        defer { busy = false }
        if url.pathExtension.lowercased() == "pdf" {
            // Keep a private copy so other pages can be rendered after access ends.
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).pdf")
            do { try FileManager.default.copyItem(at: url, to: copy) } catch { errorText = "Couldn't open that PDF."; return }
            pdfCopy = copy
            pdfPages = BlueprintImporter.pdfPageCount(copy)
            pdfPage = 0
            renderPDF(copy, page: 0)
        } else {
            guard let data = try? Data(contentsOf: url), let img = UIImage(data: data) else { errorText = "Couldn't read that image."; return }
            pdfPages = 0
            _ = BlueprintImporter.save(img, source: "image", name: url.lastPathComponent, page: nil,
                                       store: store, projectId: projectId, floorId: floorId)
            errorText = nil
            showScale = true
        }
    }

    private func renderPDF(_ url: URL, page: Int) {
        guard let img = BlueprintImporter.renderPDF(url, page: page) else { errorText = "Couldn't render that page."; return }
        _ = BlueprintImporter.save(img, source: "pdf", name: url.lastPathComponent, page: page,
                                   store: store, projectId: projectId, floorId: floorId)
        errorText = nil
    }
}

/// Sets the blueprint's scale (two points and a known distance) and, optionally, traces the
/// building outline so coverage counts only the building.
struct BlueprintScaleView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    let image: UIImage
    @State var underlay: BlueprintUnderlay

    enum Tool: String, CaseIterable { case scale = "Scale", outline = "Outline" }
    @State private var tool: Tool = .scale
    @State private var scalePoints: [Vec2] = []
    @State private var outline: [Vec2] = []
    @State private var distanceText = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Tool", selection: $tool) {
                    ForEach(Tool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                Text(tool == .scale
                     ? "Tap both ends of something with a known length: a dimension line, the scale bar or a wall you can measure."
                     : "Tap the corners of the building in order. Tap Clear to start again.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim).frame(maxWidth: .infinity, alignment: .leading)

                FittedBlueprintImage(image: image, markers: markers, lines: lines, closedLines: tool == .outline) { px in
                    switch tool {
                    case .scale: scalePoints = scalePoints.count >= 2 ? [px] : scalePoints + [px]
                    case .outline: outline.append(px)
                    }
                }
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                if tool == .scale {
                    HStack {
                        Text("Distance A to B").font(Theme.bodyBold).foregroundStyle(Theme.text)
                        Spacer()
                        TextField(DisplayUnits.system == .metric ? "metres" : "feet", text: $distanceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 100)
                        Text(DisplayUnits.lengthUnit).foregroundStyle(Theme.textDim)
                    }
                    .softSurface(padding: 12)
                } else {
                    HStack {
                        Text("\(outline.count) corner(s)").font(Theme.caption).foregroundStyle(Theme.textDim)
                        Spacer()
                        Button("Undo") { if !outline.isEmpty { outline.removeLast() } }.disabled(outline.isEmpty)
                        Button("Clear") { outline = [] }.disabled(outline.isEmpty)
                    }
                }
            }
            .padding()
            .themedBackground()
            .navigationTitle("Scale & outline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!canSave) }
            }
            .onAppear {
                scalePoints = [underlay.scaleA, underlay.scaleB].compactMap { $0 }
                outline = underlay.outlinePx ?? []
                if let d = underlay.scaleDistanceM { distanceText = String(format: "%.2f", DisplayUnits.fromMetres(d)) }
            }
        }
        .appColorScheme()
    }

    /// The typed distance, in metres.
    private var distance: Double? { Double(distanceText.replacingOccurrences(of: ",", with: ".")).map(DisplayUnits.toMetres) }
    private var canSave: Bool { (scalePoints.count == 2 && (distance ?? 0) > 0) || outline.count >= 3 }

    private var markers: [FittedBlueprintImage.Marker] {
        // Outline corners first and smaller, so the scale points A and B stay visible on top.
        outline.enumerated().map { i, p in FittedBlueprintImage.Marker(px: p, label: "\(i + 1)", color: Color(hex: "#2F6FDB"), size: 13) }
            + scalePoints.enumerated().map { i, p in FittedBlueprintImage.Marker(px: p, label: i == 0 ? "A" : "B", color: Theme.accentDeep) }
    }

    private var lines: [[Vec2]] {
        (scalePoints.count == 2 ? [scalePoints] : []) + (outline.count >= 2 ? [outline] : [])
    }

    private func save() {
        var u = underlay
        if scalePoints.count == 2, let d = distance, d > 0 { u.setScale(a: scalePoints[0], b: scalePoints[1], distanceM: d) }
        u.outlinePx = outline.count >= 3 ? outline : u.outlinePx
        store.updateFloor(projectId: projectId, floorId: floorId) { $0.underlay = u }
        Haptics.success()
        dismiss()
    }
}
