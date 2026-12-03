import SwiftUI

/// Every version of one floor, newest first, with the unsaved draft on top.
struct FloorTimelineView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String

    @State private var showSave = false
    @State private var confirmDiscard = false

    private var floor: Floor? { store.project(projectId)?.floors.first { $0.id == floorId } }

    var body: some View {
        if let floor {
            let versions = (floor.versions ?? []).sorted { $0.number > $1.number }
            let latest = versions.first
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if store.hasDraft(floor) && (floor.hasGeometry || !floor.accessPoints.isEmpty) {
                        draftCard(floor, latest: latest)
                    }
                    SectionTitle(title: "Versions", trailing: "\(versions.count)")
                    if versions.isEmpty {
                        Text("No versions yet. Finishing a scan saves one, or save the current plan by hand.")
                            .font(Theme.body).foregroundStyle(Theme.textDim)
                            .frame(maxWidth: .infinity, alignment: .leading).softSurface()
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(versions.enumerated()), id: \.element.id) { i, v in
                            NavigationLink(value: VersionRoute(projectId: projectId, floorId: floorId, number: v.number)) {
                                VersionRow(version: v, isCurrent: v.number == latest?.number && !store.hasDraft(floor),
                                           isLast: i == versions.count - 1)
                            }
                            .buttonStyle(TactileStyle(scale: 0.98))
                        }
                    }
                    .softSurface(padding: 8)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("\(floor.name) history")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showSave) { SaveVersionSheet(projectId: projectId, floorId: floorId).presentationDetents([.medium, .large]) }
            .confirmSheet(isPresented: $confirmDiscard) {
                ConfirmSpec(title: "Discard unsaved changes?",
                            message: "The floor goes back to \(latest?.title ?? "the last saved version"). Changes since then are lost.",
                            confirmLabel: "Discard changes", symbol: "arrow.uturn.backward", tone: .caution) {
                    store.discardDraft(projectId: projectId, floorId: floorId)
                }
            }
        } else {
            Text("Floor not found").foregroundStyle(Theme.textDim)
        }
    }

    private func draftCard(_ floor: Floor, latest: ScanVersion?) -> some View {
        let changes: [String] = latest.flatMap { store.snapshot(projectId: projectId, floorId: floorId, number: $0.number) }
            .map { FloorVersioning.changes(from: $0, to: floor) } ?? ["Not saved yet"]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Eyebrow("Unsaved changes", color: Theme.warn)
                Spacer()
                if let latest { Text("since \(latest.title)").font(Theme.caption).foregroundStyle(Theme.textDim) }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(changes, id: \.self) { c in
                    Label(c, systemImage: "circle.fill").labelStyle(BulletLabelStyle())
                }
            }
            if let latest {
                NavigationLink(value: CompareRoute(projectId: projectId, floorId: floorId, older: latest.number, newer: nil)) {
                    Label("See the changes on the plan", systemImage: "square.split.2x1").font(Theme.caption).foregroundStyle(Theme.accent)
                }
            }
            HStack(spacing: 10) {
                Button { showSave = true } label: { Label("Save version", systemImage: "square.and.arrow.down") }
                    .buttonStyle(PrimaryButtonStyle())
                if latest != nil {
                    Button { confirmDiscard = true } label: { Text("Discard") }
                        .buttonStyle(GhostButtonStyle())
                        .frame(maxWidth: 120)
                }
            }
        }
        .softSurface()
        .padding(.top, 8)
    }
}

struct BulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.font(.system(size: 5)).foregroundStyle(Theme.textFaint)
            configuration.title.font(Theme.caption).foregroundStyle(Theme.textDim)
        }
    }
}

struct VersionRow: View {
    let version: ScanVersion
    var isCurrent = false
    var isLast = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(isCurrent ? Theme.accent : Theme.surfaceHigh).frame(width: 30, height: 30)
                    Image(systemName: version.kind.symbol).font(.system(size: 12, weight: .bold))
                        .foregroundStyle(isCurrent ? Theme.onAccent : Theme.text)
                }
                if !isLast { Rectangle().fill(Theme.hairline).frame(width: 2).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(version.title).font(Theme.mono).foregroundStyle(Theme.accent)
                    Text(version.label).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                    if isCurrent { Chip(text: "Current", color: Theme.good) }
                }
                Text("\(version.author) · \(DisplayDates.dateTime(version.createdAt))")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                Text(version.changes.prefix(3).joined(separator: " · "))
                    .font(Theme.caption).foregroundStyle(Theme.textFaint).lineLimit(2).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint).padding(.top, 8)
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, isLast ? 8 : 0)
        .contentShape(Rectangle())
    }
}

/// One version: what it holds, what changed, its plan, and rollback.
struct VersionDetailView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    let number: Int

    @State private var confirmRollback = false
    @State private var editing = false
    @State private var labelText = ""
    @State private var notesText = ""
    /// A small preview: room names, AP labels and dimensions off so they don't pile up.
    @State private var layers: BlueprintLayers = {
        var l = BlueprintLayers()
        l.labels = false; l.dimensions = false; l.rings = false; l.legend = false; l.grid = false
        return l
    }()
    @State private var message: String?

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }
    private var version: ScanVersion? { floor?.versions?.first { $0.number == number } }

    var body: some View {
        if let project, let floor, let v = version {
            let snap = store.snapshot(projectId: projectId, floorId: floorId, number: number)
            let isLatest = FloorVersioning.latest(floor)?.number == number
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let snap, snap.hasGeometry || !snap.accessPoints.isEmpty {
                        BlueprintCanvas(floor: snap, library: project.materials, selectedId: nil, layers: $layers,
                                        showsMinimap: false, onTapWall: { _ in }, onTapAP: { _ in },
                                        underlayImage: BlueprintImporter.image(for: snap.underlay, store: store, projectId: projectId))
                            .frame(height: 320)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                            .padding(.top, 8)
                    } else if snap == nil {
                        Label("The saved plan for this version can't be read on this phone.", systemImage: "exclamationmark.triangle.fill")
                            .font(Theme.caption).foregroundStyle(Theme.warn).softSurface()
                    }

                    DetailCard(title: v.title + " · " + v.label) {
                        ValueRow(label: "Saved", value: DisplayDates.dateTime(v.createdAt))
                        ValueRow(label: "By", value: v.author)
                        ValueRow(label: "Kind", value: v.kind.label)
                        if let r = v.restoredFrom { ValueRow(label: "Restored from", value: "v\(r)") }
                        if let i = v.importedFrom { ValueRow(label: "Came from", value: i) }
                        if let n = v.notes, !n.isEmpty { Text(n).font(Theme.body).foregroundStyle(Theme.textDim) }
                        Button { labelText = v.label; notesText = v.notes ?? ""; editing = true } label: {
                            Label("Rename or add notes", systemImage: "pencil")
                        }
                        .buttonStyle(GhostButtonStyle())
                    }

                    DetailCard(title: "Contents") {
                        ValueRow(label: "Walls", value: "\(v.counts.walls)")
                        ValueRow(label: "Materials confirmed", value: "\(v.counts.confirmedWalls) of \(v.counts.walls)")
                        ValueRow(label: "Thickness measured", value: "\(v.counts.measuredWalls) of \(v.counts.walls)")
                        ValueRow(label: "Rooms", value: "\(v.counts.rooms)")
                        ValueRow(label: "Doors and windows", value: "\(v.counts.openings)")
                        ValueRow(label: "Objects", value: "\(v.counts.objects)")
                        ValueRow(label: "Access points", value: "\(v.counts.accessPoints)")
                    }

                    DetailCard(title: v.number == 1 ? "First version" : "Changes since v\(previousNumber(floor, v) ?? v.number - 1)") {
                        ForEach(v.changes, id: \.self) { c in
                            Label(c, systemImage: "circle.fill").labelStyle(BulletLabelStyle())
                        }
                    }
                    HStack(spacing: 10) {
                        if let prev = previousNumber(floor, v) {
                            NavigationLink(value: CompareRoute(projectId: projectId, floorId: floorId, older: prev, newer: v.number)) {
                                compareLabel("Compare with v\(prev)")
                            }
                            .buttonStyle(TactileStyle())
                        }
                        if !isLatest || store.hasDraft(floor) {
                            NavigationLink(value: CompareRoute(projectId: projectId, floorId: floorId, older: v.number, newer: nil)) {
                                compareLabel("Compare with now")
                            }
                            .buttonStyle(TactileStyle())
                        }
                    }

                    if !isLatest || store.hasDraft(floor) {
                        Button { confirmRollback = true } label: {
                            Label("Restore this version", systemImage: "arrow.uturn.backward")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(snap == nil)
                        Text("Restoring saves this plan as a new version. Nothing in the history is deleted, and unsaved changes are saved first.")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                    if let message {
                        Label(message, systemImage: "checkmark.circle.fill").font(Theme.caption).foregroundStyle(Theme.good)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle("\(floor.name) \(v.title)")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Restore \(v.title) as the current plan of \(floor.name)?", isPresented: $confirmRollback, titleVisibility: .visible) {
                Button("Restore \(v.title)") {
                    if let nv = store.rollback(projectId: projectId, floorId: floorId, to: number) {
                        Haptics.success()
                        message = "Restored. Saved as \(nv.title)."
                    }
                }
            }
            .alert("Version details", isPresented: $editing) {
                TextField("Label", text: $labelText)
                TextField("Notes", text: $notesText)
                Button("Save") { store.editVersion(projectId: projectId, floorId: floorId, number: number, label: labelText, notes: notesText) }
                Button("Cancel", role: .cancel) {}
            }
        } else {
            Text("Version not found").foregroundStyle(Theme.textDim)
        }
    }

    private func compareLabel(_ text: String) -> some View {
        Label(text, systemImage: "square.split.2x1")
            .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity).padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline)))
    }

    private func previousNumber(_ f: Floor, _ v: ScanVersion) -> Int? {
        f.versions?.map { $0.number }.filter { $0 < v.number }.max()
    }
}

/// Saves the floor's current plan as a new version, with a label and notes.
struct SaveVersionSheet: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String

    @State private var label = ""
    @State private var notes = ""

    private var floor: Floor? { store.project(projectId)?.floors.first { $0.id == floorId } }

    var body: some View {
        NavigationStack {
            Form {
                if let floor {
                    Section {
                        TextField("Label (e.g. Materials confirmed)", text: $label)
                        TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...6)
                    } header: {
                        Text("Saves as v\(FloorVersioning.nextNumber(floor))")
                    }
                    .listRowBackground(Theme.surface)
                    Section("What changed") {
                        let prev = FloorVersioning.latest(floor).flatMap { store.snapshot(projectId: projectId, floorId: floorId, number: $0.number) }
                        ForEach(prev.map { FloorVersioning.changes(from: $0, to: floor) } ?? ["First version of this floor"], id: \.self) { c in
                            Text(c).font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .themedForm()
            .navigationTitle("Save version")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if store.saveVersion(projectId: projectId, floorId: floorId, kind: .edit, label: label,
                                             notes: notes.isEmpty ? nil : notes) != nil {
                            Haptics.success()
                        }
                        dismiss()
                    }.bold()
                }
            }
        }
    }
}
