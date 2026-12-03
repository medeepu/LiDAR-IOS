import SwiftUI
import PhotosUI

// Building blocks for the detail screens: measurement rows with confidence,
// notes, photos and audit history, plus store helpers to edit one object by id.

/// Inventory screens reachable from a floor.
enum InventoryKind: String, Hashable, CaseIterable {
    case walls, rooms, openings, accessPoints, objects, measurements, quality
}

struct InventoryRoute: Hashable { var projectId: String; var floorId: String; var kind: InventoryKind }
struct WallRoute: Hashable { var projectId: String; var floorId: String; var wallId: String }
struct RoomRoute: Hashable { var projectId: String; var floorId: String; var roomId: String }
struct OpeningRoute: Hashable { var projectId: String; var floorId: String; var openingId: String }
struct APRoute: Hashable { var projectId: String; var floorId: String; var apId: String }
struct AuditRoute: Hashable { var projectId: String }

extension View {
    /// Registers every detail destination. Applied once on the floor screen.
    func enterpriseDestinations() -> some View {
        self
            .navigationDestination(for: InventoryRoute.self) { r in
                switch r.kind {
                case .walls: WallListView(projectId: r.projectId, floorId: r.floorId)
                case .rooms: RoomListView(projectId: r.projectId, floorId: r.floorId)
                case .openings: OpeningListView(projectId: r.projectId, floorId: r.floorId)
                case .accessPoints: APListView(projectId: r.projectId, floorId: r.floorId)
                case .objects: ObjectListView(projectId: r.projectId, floorId: r.floorId)
                case .measurements: FloorMeasurementsView(projectId: r.projectId, floorId: r.floorId)
                case .quality: ScanQualityView(projectId: r.projectId, floorId: r.floorId)
                }
            }
            .navigationDestination(for: WallRoute.self) { r in WallDetailView(projectId: r.projectId, floorId: r.floorId, wallId: r.wallId) }
            .navigationDestination(for: RoomRoute.self) { r in RoomDetailView(projectId: r.projectId, floorId: r.floorId, roomId: r.roomId) }
            .navigationDestination(for: OpeningRoute.self) { r in OpeningDetailView(projectId: r.projectId, floorId: r.floorId, openingId: r.openingId) }
            .navigationDestination(for: APRoute.self) { r in APDetailView(projectId: r.projectId, floorId: r.floorId, apId: r.apId) }
            .navigationDestination(for: ReadinessRoute.self) { r in FloorReadinessView(projectId: r.projectId, floorId: r.floorId) }
            .navigationDestination(for: ReadinessTargetsRoute.self) { r in ReadinessTargetsView(route: r) }
    }
}

// MARK: Store helpers

extension ProjectStore {
    func updateWall(_ projectId: String, _ floorId: String, _ wallId: String, _ change: (inout Wall) -> Void) {
        updateFloor(projectId: projectId, floorId: floorId) { f in
            if let i = f.walls.firstIndex(where: { $0.id == wallId }) { change(&f.walls[i]) }
        }
    }

    func updateRoom(_ projectId: String, _ floorId: String, _ roomId: String, _ change: (inout Room) -> Void) {
        updateFloor(projectId: projectId, floorId: floorId) { f in
            if let i = f.rooms.firstIndex(where: { $0.id == roomId }) { change(&f.rooms[i]) }
        }
    }

    func updateOpening(_ projectId: String, _ floorId: String, _ openingId: String, _ change: (inout Opening) -> Void) {
        updateFloor(projectId: projectId, floorId: floorId) { f in
            if let i = f.openings.firstIndex(where: { $0.id == openingId }) { change(&f.openings[i]) }
        }
    }

    func updateAP(_ projectId: String, _ floorId: String, _ apId: String, _ change: (inout AccessPoint) -> Void) {
        updateFloor(projectId: projectId, floorId: floorId) { f in
            if let i = f.accessPoints.firstIndex(where: { $0.id == apId }) { change(&f.accessPoints[i]) }
        }
    }

    /// Saves a photo into the project's assets and returns its file name.
    func savePhoto(_ data: Data, projectId: String, prefix: String) -> String? {
        let image = UIImage(data: data)
        let jpeg = image.flatMap { PhotoSizing.jpeg($0) } ?? data
        let name = "\(prefix)_\(UUID().uuidString.prefix(8)).jpg"
        do {
            try jpeg.write(to: assetURL(projectId: projectId, file: name))
            return name
        } catch {
            lastError = "Could not save photo: \(error.localizedDescription)"
            return nil
        }
    }

    func deleteAsset(projectId: String, file: String) {
        try? FileManager.default.removeItem(at: assetURL(projectId: projectId, file: file))
    }
}

// MARK: Rows and cards

/// A labelled measurement with its confidence and source.
struct MeasureRow: View {
    let label: String
    let measure: Measure?
    var showSource = true

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(Theme.body).foregroundStyle(Theme.textDim)
                Spacer()
                Text(measure?.formatted ?? "–").font(Theme.bodyBold).foregroundStyle(Theme.text).monospacedDigit()
                if let m = measure { ConfidenceDot(confidence: m.confidence) }
            }
            if showSource, let m = measure {
                Text("\(m.confidenceLabel) confidence · \(m.source)").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
        }
    }
}

struct ConfidenceDot: View {
    let confidence: Double
    var color: Color { confidence >= 0.8 ? Theme.good : (confidence >= 0.55 ? Theme.warn : Theme.bad) }
    var body: some View { Circle().fill(color).frame(width: 8, height: 8) }
}

/// A titled card.
struct DetailCard<Content: View>: View {
    let title: String
    var trailing: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Eyebrow(title)
                Spacer()
                if let trailing { Text(trailing).font(Theme.caption).foregroundStyle(Theme.textFaint) }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softSurface()
    }
}

/// Free-text notes, saved as you type (the audit log coalesces the edits).
struct NotesCard: View {
    let text: String
    let onChange: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        DetailCard(title: "Notes") {
            TextField("Add a note: condition, access, fire rating, cabling…", text: $draft, axis: .vertical)
                .lineLimit(2...8)
                .font(Theme.body).foregroundStyle(Theme.text)
                .focused($focused)
                .padding(12)
                .insetSurface()
                .onAppear { draft = text }
                .onChange(of: draft) { _, v in if v != text { onChange(v) } }
            if focused {
                Button("Done") { focused = false }.font(Theme.bodyBold).foregroundStyle(Theme.accent)
            }
        }
    }
}

/// Photo strip with add (Photos library) and delete.
struct PhotosCard: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let files: [String]
    let prefix: String
    let onAdd: (String) -> Void
    let onDelete: (String) -> Void

    @State private var picks: [PhotosPickerItem] = []
    @State private var preview: IdentifiedString?

    var body: some View {
        DetailCard(title: "Photos", trailing: files.isEmpty ? nil : "\(files.count)") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $picks, maxSelectionCount: 6, matching: .images) {
                        VStack(spacing: 6) {
                            Image(systemName: "plus.viewfinder").font(.system(size: 22, weight: .semibold))
                            Text("Add").font(Theme.caption)
                        }
                        .foregroundStyle(Theme.accent)
                        .frame(width: 84, height: 84)
                        .insetSurface()
                    }
                    ForEach(files, id: \.self) { f in
                        thumb(f)
                            .onTapGesture { preview = IdentifiedString(id: f) }
                            .contextMenu {
                                Button(role: .destructive) { onDelete(f); store.deleteAsset(projectId: projectId, file: f) } label: {
                                    Label("Delete photo", systemImage: "trash")
                                }
                            }
                    }
                }
            }
        }
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let name = store.savePhoto(data, projectId: projectId, prefix: prefix) {
                        onAdd(name)
                    }
                }
                picks = []
            }
        }
        .sheet(item: $preview) { p in
            ZStack {
                Color.black.ignoresSafeArea()
                if let img = UIImage(contentsOfFile: store.assetURL(projectId: projectId, file: p.id).path) {
                    Image(uiImage: img).resizable().scaledToFit()
                }
            }
            .presentationDragIndicator(.visible)
        }
    }

    private func thumb(_ f: String) -> some View {
        Group {
            if let img = UIImage(contentsOfFile: store.assetURL(projectId: projectId, file: f).path) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(Theme.textFaint)
            }
        }
        .frame(width: 84, height: 84)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Audit entries for one object (or a whole floor).
struct AuditHistoryCard: View {
    let entries: [AuditEntry]
    var limit = 8

    var body: some View {
        DetailCard(title: "History", trailing: entries.isEmpty ? nil : "\(entries.count)") {
            if entries.isEmpty {
                Text("No changes recorded yet.").font(Theme.caption).foregroundStyle(Theme.textFaint)
            }
            ForEach(entries.suffix(limit).reversed()) { e in
                AuditRow(entry: e)
            }
        }
    }
}

struct AuditRow: View {
    let entry: AuditEntry
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(Theme.accent.opacity(0.7)).frame(width: 6, height: 6).padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(entry.action.capitalized)\(entry.detail.isEmpty ? "" : ": " + entry.detail)")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                Text("\(entry.user) · \(DisplayDates.dateTime(entry.at))")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
        }
    }
}

/// Search field in the app's style.
struct SearchField: View {
    @Binding var text: String
    var prompt = "Search"
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.textFaint)
            TextField(prompt, text: $text).foregroundStyle(Theme.text).autocorrectionDisabled().textInputAutocapitalization(.never)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textFaint) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.glassFill))
    }
}

/// Nav row used in inventory lists on the floor screen.
struct InventoryRow: View {
    let symbol: String
    let title: String
    let value: String
    var warning: String? = nil

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.surfaceHigh).frame(width: 36, height: 36)
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                if let warning { Text(warning).font(Theme.caption).foregroundStyle(Theme.warn) }
            }
            Spacer()
            Text(value).font(Theme.mono).foregroundStyle(Theme.textDim)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(12)
        .contentShape(Rectangle())
    }
}
