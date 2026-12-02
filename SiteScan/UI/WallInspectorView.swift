import SwiftUI

/// Confirm a wall's material and thickness, and the materials of its doors/windows.
struct WallInspectorView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss

    let projectId: String
    let floorId: String
    let wallId: String

    @State private var thicknessText = ""

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }
    private var wall: Wall? { floor?.wall(wallId) }
    private var library: MaterialLibrary { project?.materials ?? .defaults }

    var body: some View {
        NavigationStack {
            if let wall {
                Form {
                    Section("Wall \(wall.id)") {
                        LabeledContent("Length", value: wall.length.metres)
                        LabeledContent("Height", value: wall.heightM.metres)
                        LabeledContent("Scan confidence", value: wall.detectionConfidence)
                    }

                    Section {
                        let th = Uncertainty.thickness(wall)
                        let mat = Uncertainty.material(wall, library: library)
                        let loss = Uncertainty.attenuation(wall, library: library)
                        let nominal = library.wallLoss(wall)
                        LabeledContent("Thickness", value: wall.thicknessM.cm)
                        LabeledContent("Thickness source", value: "\(th.basis.label) · \(th.source)")
                        LabeledContent("Material", value: library.material(wall.materialId).name)
                        LabeledContent("Material source", value: "\(mat.basis.label) · \(mat.source)")
                        ForEach(WiFiBand.allCases) { b in
                            LossRangeBar(band: b, nominal: nominal[b], range: loss.range(b),
                                         maxDb: max(30, WiFiBand.allCases.map { loss.high[$0] }.max() ?? 30))
                        }
                    } header: {
                        Text("Where the numbers come from")
                    } footer: {
                        Text("Predicted loss per pass. The shaded span is the range given what is measured and what is assumed; estimates, not measured RF losses.")
                    }

                    WallAssemblySection(projectId: projectId, floorId: floorId, wall: wall, library: library)

                    if !wall.materialGuesses.isEmpty {
                        Section {
                            ForEach(wall.materialGuesses, id: \.materialId) { g in
                                Button {
                                    setMaterial(g.materialId, confidence: 1)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Circle().fill(Color(hex: library.material(g.materialId).colorHex)).frame(width: 10, height: 10)
                                            Text(library.material(g.materialId).name)
                                            Spacer()
                                            Text("\(Int(g.score * 100))%").foregroundStyle(.secondary)
                                        }
                                        Text(g.reason).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        } header: {
                            Text("Suggested material")
                        } footer: {
                            Text("A hint from the camera and the wall's thickness. Tap one to confirm it, or pick from the full list.")
                        }
                    }

                    if wall.materialGuesses.isEmpty && !ScanSupport.isSupported {
                        Section {
                            Button { simulateSuggestion(wall) } label: {
                                Label("Suggest material (simulated camera)", systemImage: "camera.viewfinder")
                            }
                        } footer: {
                            Text("Demo: feeds a generic camera label plus this wall's thickness into the same suggester the AR camera uses on a real device.")
                        }
                    }

                    Section {
                        Picker("Material", selection: Binding(
                            get: { wall.materialId },
                            set: { setMaterial($0, confidence: 1) })) {
                            ForEach(MaterialCategory.allCases) { c in
                                let items = library.materials(for: .wall).filter { $0.categoryValue == c }
                                if !items.isEmpty {
                                    Section(c.label) {
                                        ForEach(items) { m in Text(m.name).tag(m.id) }
                                    }
                                }
                            }
                        }
                        .pickerStyle(.navigationLink)
                        LabeledContent("Status", value: statusText(wall))
                        let att = library.wallLoss(wall)
                        LabeledContent("Loss per pass", value: WiFiBand.allCases.map { "\($0.rawValue): \(att[$0].dB)" }.joined(separator: "  "))
                    } header: {
                        Text("Material")
                    } footer: {
                        Text(wall.assemblyId == nil ? "Loss values are rough planning numbers. Edit them in the project's material library."
                             : "This wall's loss comes from its construction layers above. Picking a material here removes the construction.")
                    }

                    Section {
                        LabeledContent("Thickness", value: wall.thicknessM.cm)
                        LabeledContent("Source", value: wall.thicknessSource.label)
                        LabeledContent("Confidence", value: "\(Int(wall.thicknessConfidence * 100))%")
                        HStack {
                            TextField("Thickness in cm", text: $thicknessText)
                                .keyboardType(.decimalPad)
                            Button("Set") { setManualThickness() }
                                .disabled(Double(thicknessText.replacingOccurrences(of: ",", with: ".")) == nil)
                        }
                    } header: {
                        Text("Thickness")
                    } footer: {
                        Text("Best: scan the rooms on both sides in one session, or use the Thickness tool in AR on a door or window reveal.")
                    }

                    let openings = floor?.openings.filter { $0.wallId == wall.id } ?? []
                    if !openings.isEmpty {
                        Section("Doors and windows in this wall") {
                            ForEach(openings) { o in
                                openingRow(o)
                            }
                        }
                    }
                }
                .themedForm()
                .navigationTitle("Wall")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            } else {
                Text("Wall not found")
            }
        }
    }

    @ViewBuilder
    private func openingRow(_ o: Opening) -> some View {
        let use: MaterialUse = o.kind == .door ? .door : (o.kind == .window ? .window : .opening)
        Picker("\(o.kind.rawValue.capitalized) \(o.id) (\(o.widthM.metres))", selection: Binding(
            get: { o.materialId },
            set: { newValue in
                store.updateFloor(projectId: projectId, floorId: floorId) { f in
                    if let i = f.openings.firstIndex(where: { $0.id == o.id }) {
                        f.openings[i].materialId = newValue
                        f.openings[i].materialSource = .confirmed
                    }
                }
            })) {
            ForEach(library.materials(for: use)) { m in Text(m.name).tag(m.id) }
        }
    }

    private func statusText(_ w: Wall) -> String {
        switch w.materialSource {
        case .confirmed: return "Confirmed"
        case .suggested: return "Suggested (\(Int(w.materialConfidence * 100))%), not confirmed"
        case .none: return "Not set"
        }
    }

    private func setMaterial(_ id: String, confidence: Double) {
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            guard let i = f.walls.firstIndex(where: { $0.id == wallId }) else { return }
            f.walls[i].materialId = id
            f.walls[i].assemblyId = nil
            f.walls[i].materialSource = .confirmed
            f.walls[i].materialConfidence = confidence
            if f.walls[i].thicknessSource == .materialDefault {
                var one = [f.walls[i]]
                WallThicknessEstimator.applyMaterialDefaults(&one, library: library)
                f.walls[i] = one[0]
            }
        }
    }

    private func simulateSuggestion(_ w: Wall) {
        // What the built-in classifier typically says about a plain painted wall.
        let labels = [ClassifierLabel(identifier: "wall", confidence: 0.45),
                      ClassifierLabel(identifier: "structure", confidence: 0.2)]
        let measured = w.thicknessSource == .materialDefault ? nil : w.thicknessM
        let guesses = MaterialSuggester.suggest(labels: labels, hints: MaterialHints(measuredThicknessM: measured),
                                                library: library)
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            guard let i = f.walls.firstIndex(where: { $0.id == wallId }) else { return }
            f.walls[i].materialGuesses = guesses
            if f.walls[i].materialSource != .confirmed, let top = guesses.first {
                f.walls[i].materialId = top.materialId
                f.walls[i].materialSource = .suggested
                f.walls[i].materialConfidence = top.score
            }
        }
    }

    private func setManualThickness() {
        guard let cm = Double(thicknessText.replacingOccurrences(of: ",", with: ".")), cm > 0, cm < 200 else { return }
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            guard let i = f.walls.firstIndex(where: { $0.id == wallId }) else { return }
            f.walls[i].thicknessM = cm / 100
            f.walls[i].thicknessSource = .manual
            f.walls[i].thicknessConfidence = 0.7
        }
        thicknessText = ""
    }
}

#Preview("Wall inspector") {
    let store = ProjectStore.preview
    let p = store.projects[0]
    return WallInspectorView(projectId: p.id, floorId: p.floors[0].id, wallId: p.floors[0].walls[5].id)
        .environmentObject(store)
        .appColorScheme()
}
