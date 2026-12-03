import SwiftUI

// Composite wall constructions in the wall inspector: pick a construction, see its layers as a
// cross-section with each layer's loss, and make or edit the site's own constructions.
//
// Efficiency: a Canvas of a handful of rectangles, drawn only while the inspector is open.
// The loss is a sum over the layers. No scanning or background work.

/// Section for the wall inspector form.
struct WallAssemblySection: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    let wall: Wall
    let library: MaterialLibrary
    @State private var editing: WallAssembly?

    var body: some View {
        let current = library.assembly(wall.assemblyId)
        Section {
            Picker("Construction", selection: Binding<String>(
                get: { wall.assemblyId ?? "" },
                set: { setAssembly($0.isEmpty ? nil : library.assembly($0)) })) {
                Text("None (single material)").tag("")
                ForEach(library.allAssemblies) { a in Text(a.name).tag(a.id) }
            }
            .pickerStyle(.navigationLink)
            if let a = current {
                AssemblyCrossSection(assembly: a)
                    .frame(height: 76)
                    .padding(.vertical, 4)
                ForEach(Array(a.layers.enumerated()), id: \.offset) { _, l in
                    AssemblyLayerRow(layer: l, loss: a.layerLoss(l))
                }
                LabeledContent("Total", value: "\(a.totalThicknessM.cm) · " +
                               WiFiBand.allCases.map { "\($0.rawValue): \(a.attenuation[$0].dB)" }.joined(separator: "  "))
                if let m = WallAssemblies.mismatch(wall, a) {
                    Label(m, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.warn)
                }
                Button { editing = a } label: { Label("Edit layers", systemImage: "slider.horizontal.3") }
            }
            Button {
                editing = WallAssembly(id: "asm_site_" + UUID().uuidString.prefix(8).lowercased(), name: "Custom construction",
                                       layers: [WallLayer(kind: "gypsum", thicknessM: 0.0125), WallLayer(kind: "air_gap", thicknessM: 0.075),
                                                WallLayer(kind: "gypsum", thicknessM: 0.0125)],
                                       materialId: wall.materialId)
            } label: { Label("New construction", systemImage: "plus") }
        } header: {
            Text("Construction (layers)")
        } footer: {
            Text("LiDAR sees only the faces of a wall. If you know how it is built, pick the construction: its layers set the loss and confirm the material. Edits apply to every wall on the site that uses it.")
        }
        .sheet(item: $editing) { a in
            AssemblyEditorView(assembly: a) { saved in save(saved) }
        }
    }

    private func setAssembly(_ a: WallAssembly?) {
        Haptics.select()
        store.updateWall(projectId, floorId, wall.id) { w in
            if let a { WallAssemblies.apply(a, to: &w) } else { WallAssemblies.clear(&w) }
        }
    }

    /// Saves to the site's own constructions (same id as a built-in overrides it) and uses it on this wall.
    private func save(_ a: WallAssembly) {
        var own = a
        own.builtIn = nil
        store.update(projectId) { p in
            var list = p.materials.assemblies ?? []
            if let i = list.firstIndex(where: { $0.id == own.id }) { list[i] = own } else { list.append(own) }
            p.materials.assemblies = list
        }
        store.updateWall(projectId, floorId, wall.id) { w in WallAssemblies.apply(own, to: &w) }
    }
}

/// One layer: swatch, name, thickness and its loss at 5 GHz.
struct AssemblyLayerRow: View {
    let layer: WallLayer
    let loss: BandValues

    var body: some View {
        let k = LayerKind.kind(layer.kind)
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: k?.colorHex ?? "#888888")).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(k?.name ?? layer.kind).font(.subheadline)
                Text(layer.thicknessM > 0 ? "\(Int((layer.thicknessM * 1000).rounded())) mm" : "No thickness (fixed loss)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(String(format: "%.1f", loss.ghz5)) dB")
                .font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
        }
    }
}

/// The wall cut through: layers left (outside face) to right, widths in proportion to thickness.
struct AssemblyCrossSection: View {
    let assembly: WallAssembly
    /// Width given to a layer with no thickness (a stud grid, a coating).
    var thinWidth: CGFloat = 7

    var body: some View {
        Canvas { ctx, size in
            let layers = assembly.layers
            guard !layers.isEmpty else { return }
            let thin = layers.filter { $0.thicknessM <= 0 }.count
            let total = assembly.totalThicknessM
            let free = max(0, size.width - CGFloat(thin) * thinWidth)
            var x: CGFloat = 0
            for l in layers {
                let w: CGFloat = l.thicknessM <= 0 ? thinWidth
                    : (total > 0 ? free * CGFloat(l.thicknessM / total) : free / CGFloat(layers.count - thin))
                let rect = CGRect(x: x, y: 0, width: w, height: size.height)
                draw(l, in: rect, ctx: ctx)
                x += w
            }
            ctx.stroke(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(.secondary.opacity(0.5)), lineWidth: 1)
        }
        .accessibilityLabel(assembly.summary)
    }

    private func draw(_ l: WallLayer, in rect: CGRect, ctx: GraphicsContext) {
        let kind = LayerKind.kind(l.kind)
        let color = Color(hex: kind?.colorHex ?? "#888888")
        ctx.drawLayer { c in
            c.clip(to: Path(rect))
            switch kind?.pattern ?? "solid" {
            case "zigzag":
                c.fill(Path(rect), with: .color(color.opacity(0.35)))
                var p = Path()
                let step: CGFloat = 8
                var y = rect.minY
                p.move(to: CGPoint(x: rect.minX + 2, y: y))
                var right = true
                while y < rect.maxY {
                    y += step
                    p.addLine(to: CGPoint(x: right ? rect.maxX - 2 : rect.minX + 2, y: y))
                    right.toggle()
                }
                c.stroke(p, with: .color(color), lineWidth: 1.5)
            case "studs":
                c.fill(Path(rect), with: .color(color.opacity(0.25)))
                var y = rect.minY + 4
                while y < rect.maxY {
                    c.fill(Path(CGRect(x: rect.minX + 1, y: y, width: rect.width - 2, height: 10)), with: .color(color))
                    y += 20
                }
            case "hatch":
                c.fill(Path(rect), with: .color(color))
                var p = Path()
                var d = -rect.height
                while d < rect.width {
                    p.move(to: CGPoint(x: rect.minX + d, y: rect.maxY))
                    p.addLine(to: CGPoint(x: rect.minX + d + rect.height, y: rect.minY))
                    d += 7
                }
                c.stroke(p, with: .color(.black.opacity(0.25)), lineWidth: 1)
            default:
                c.fill(Path(rect), with: .color(color))
            }
            c.stroke(Path(rect), with: .color(.black.opacity(0.2)), lineWidth: 0.5)
        }
    }
}

/// Make or change a construction: name and layers.
struct AssemblyEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WallAssembly
    let onSave: (WallAssembly) -> Void

    init(assembly: WallAssembly, onSave: @escaping (WallAssembly) -> Void) {
        _draft = State(initialValue: assembly)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $draft.name)
                }
                Section {
                    AssemblyCrossSection(assembly: draft).frame(height: 76).padding(.vertical, 4)
                    LabeledContent("Thickness", value: draft.totalThicknessM.cm)
                    LabeledContent("Loss per pass", value: WiFiBand.allCases.map { "\($0.rawValue): \(draft.attenuation[$0].dB)" }.joined(separator: "  "))
                }
                Section {
                    ForEach(Array(draft.layers.enumerated()), id: \.offset) { i, _ in
                        AssemblyLayerEditor(layer: Binding(
                            get: { i < draft.layers.count ? draft.layers[i] : WallLayer(kind: "gypsum", thicknessM: 0) },
                            set: { if i < draft.layers.count { draft.layers[i] = $0 } }))
                    }
                    .onDelete { draft.layers.remove(atOffsets: $0) }
                    Menu {
                        ForEach(LayerKind.all) { k in
                            Button(k.name) { draft.layers.append(WallLayer(kind: k.id, thicknessM: k.typicalM)) }
                        }
                    } label: { Label("Add layer", systemImage: "plus") }
                } header: {
                    Text("Layers, outside face first")
                } footer: {
                    Text("Swipe a layer to remove it. Layer losses are typical planning values, not measurements of this building.")
                }
            }
            .themedForm()
            .navigationTitle("Construction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(draft); dismiss() }
                        .disabled(draft.layers.isEmpty || draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// One editable layer: kind and thickness in millimetres.
struct AssemblyLayerEditor: View {
    @Binding var layer: WallLayer

    var body: some View {
        let k = LayerKind.kind(layer.kind)
        let fixedOnly = (k?.perCmDb ?? .zero) == .zero
        VStack(alignment: .leading, spacing: 6) {
            Picker("Layer", selection: $layer.kind) {
                ForEach(LayerKind.all) { k in Text(k.name).tag(k.id) }
            }
            .pickerStyle(.menu)
            if fixedOnly {
                Text("Loss doesn't depend on thickness").font(.caption2).foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("Thickness").foregroundStyle(.secondary)
                    Spacer()
                    TextField("mm", value: Binding(
                        get: { (layer.thicknessM * 1000 * 10).rounded() / 10 },
                        set: { layer.thicknessM = max(0, min(1000, $0)) / 1000 }), format: .number)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                    Text("mm").foregroundStyle(.secondary)
                }
            }
        }
    }
}
