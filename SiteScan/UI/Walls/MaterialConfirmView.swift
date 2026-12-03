import SwiftUI
import ImageIO

/// Confirm materials: the floor's walls grouped by outer/inner and their current material, so a
/// surveyor confirms "14 inner walls · Drywall" in one tap or switches the whole group to another
/// likely material. Each group opens to its walls with the scan photo, for the odd one out.
/// Confirming the main group of outer or inner walls also saves it as the site's construction, so
/// the next scan starts from it.
///
/// Heat and battery: nothing live. Thumbnails are decoded small (ImageIO) off the main thread and
/// cached; "Suggest for unknown walls" runs one Vision request per saved wall photo (at most 40),
/// in the background, only when tapped.
struct MaterialConfirmView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String

    @State private var expanded: Set<String> = []
    @State private var picking: PickTarget?
    @State private var working = false
    @State private var note: String?
    /// Floor area and perimeter for the derived-geometry card, built once off the main thread.
    @State private var outline: (area: Double, perimeter: Double)?

    private struct PickTarget: Identifiable { var id: String; var wallIds: Set<String>; var position: WallPosition? }

    var body: some View {
        NavigationStack {
            Group {
                if let project = store.project(projectId), let floor = project.floors.first(where: { $0.id == floorId }) {
                    content(project, floor)
                } else {
                    Text("Floor not found").foregroundStyle(Theme.textDim)
                }
            }
            .themedBackground()
            .navigationTitle("Confirm materials")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $picking) { t in
                MaterialPickerSheet(library: store.project(projectId)?.materials ?? .defaults, use: .wall) { id in
                    apply(id, to: t.wallIds, position: t.position)
                }
            }
        }
    }

    private func content(_ project: SiteProject, _ floor: Floor) -> some View {
        let groups = MaterialConfirm.groups(floor: floor)
        let total = floor.walls.count
        let confirmed = floor.walls.filter { $0.materialSource == .confirmed }.count
        let unknown = floor.walls.filter { $0.materialSource == .none }.count
        let lib = project.materials
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Material review").font(Theme.display(26)).foregroundStyle(Theme.text)
                    Text("\(project.name) · \(floor.name)").font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                .padding(.top, 6)
                HStack(spacing: 8) {
                    Chip(text: "Walls \(total)", color: Theme.accent, filled: true)
                    Chip(text: "Openings (\(floor.openings.count))", color: Theme.textDim)
                    if unknown > 0 { Chip(text: "\(unknown) unknown", color: Theme.amber) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        statCell("Walls", "\(total)")
                        statCell("Confirmed", "\(confirmed)", tint: Theme.good)
                        statCell("To check", "\(total - confirmed)", tint: total == confirmed ? Theme.textDim : Theme.amber)
                    }
                    Text("The scan can see a wall's shape and thickness, not what it's made of. Each wall starts from the building's usual construction, adjusted by its thickness, windows and photo. Confirm a group when it's right, or pick what it really is.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                    if unknown > 0 {
                        Button { suggestUnknown(project, floor) } label: {
                            Label(working ? "Suggesting…" : "Suggest for \(unknown) unknown wall(s)", systemImage: "wand.and.stars")
                                .font(Theme.bodyBold)
                        }
                        .disabled(working)
                    }
                    if let note { Text(note).font(Theme.caption).foregroundStyle(Theme.good) }
                }
                .softSurface()

                ForEach(groups) { g in groupCard(g, floor: floor, lib: lib) }

                derivedGeometry(floor)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 8)
            .padding(.bottom, 30)
        }
        .task(id: floor.walls.count) {
            let f = floor
            let o = await Task.detached(priority: .utility) { FloorOutlineBuilder.build(floor: f) }.value
            outline = (o.areaM2, o.perimeterM)
        }
    }

    private func statCell(_ label: String, _ value: String, tint: Color = Theme.text) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textDim)
            Text(value).font(Theme.number(22)).foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Perimeter, area, glazing and ceiling, in mono like the mockup's derived-geometry card.
    private func derivedGeometry(_ f: Floor) -> some View {
        let glazing = f.openings.filter { $0.kind == .window }.reduce(0.0) { $0 + $1.widthM * $1.heightM }
        let wallLength = f.walls.reduce(0.0) { $0 + $1.length }
        let unit = DisplayUnits.lengthUnit
        func area(_ m2: Double) -> String {
            let f = DisplayUnits.fromMetres(1)
            return String(format: "%.1f %@²", m2 * f * f, unit)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(f.name) derived geometry").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Text("from the scan").font(Theme.mono).foregroundStyle(Theme.accent)
            }
            Divider().overlay(Theme.hairline)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    geo("Perimeter", outline.map { DisplayUnits.length($0.perimeter, digits: 1) } ?? "…")
                    geo("Floor area", outline.map { area($0.area) } ?? "…")
                }
                GridRow {
                    geo("Wall length", DisplayUnits.length(wallLength, digits: 1))
                    geo("Glazing area", area(glazing))
                }
                GridRow {
                    geo("Clear ceiling", f.ceilingHeightM.map { DisplayUnits.length($0, digits: 2) } ?? "Not measured")
                    geo("Openings", "\(f.openings.count)")
                }
            }
        }
        .softSurface()
    }

    private func geo(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textDim)
            Text(value).font(.custom("SpaceMono-Bold", size: 16, relativeTo: .body)).foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Group card

    private func groupCard(_ g: MaterialConfirmGroup, floor: Floor, lib: MaterialLibrary) -> some View {
        let m = lib.material(g.materialId)
        let unknown = g.materialId == MaterialLibrary.unknownId
        let open = expanded.contains(g.id)
        let ids = Set(g.wallIds)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Swatch(hex: m.colorHex, size: 22).padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(g.position.title) · \(unknown ? "Not identified" : shortName(m.name))").font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(unknown ? Theme.amber : Theme.text).lineLimit(2)
                    Text("\(g.wallIds.count) wall\(g.wallIds.count == 1 ? "" : "s") · \(DisplayUnits.length(g.lengthM, digits: 1)) · \(Int((g.minConfidence * 100).rounded()))% conf")
                        .font(.system(size: 13)).foregroundStyle(Theme.textDim)
                }
                Spacer(minLength: 4)
                if g.allConfirmed {
                    Image(systemName: "checkmark.circle").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.good)
                } else if !unknown {
                    Text(String(format: "-%.1f dB", m.attenuationDb.ghz5)).font(Theme.mono).foregroundStyle(Theme.amber)
                }
            }

            if !g.allConfirmed {
                if !unknown {
                    Divider().overlay(Theme.hairline)
                    HStack(spacing: 10) {
                        Text("Suggested: \(shortName(m.name))").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textDim)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Button { apply(g.materialId, to: ids, position: g.position) } label: {
                            Text("Confirm \(shortName(m.name))")
                                .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                .foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.accent))
                        }
                        .buttonStyle(TactileStyle(scale: 0.95))
                        .accessibilityLabel("Confirm \(g.wallIds.count - g.confirmed) walls as \(m.name)")
                    }
                }
                // Or switch the whole group to a likely alternative in one tap.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(alternatives(g, lib: lib), id: \.self) { alt in
                            FilterChip(text: shortName(lib.material(alt).name), selected: false) { apply(alt, to: ids, position: g.position) }
                        }
                        FilterChip(text: "Other…", symbol: "magnifyingglass", selected: false) {
                            picking = PickTarget(id: g.id, wallIds: ids, position: g.position)
                        }
                    }
                }
            }

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { if open { expanded.remove(g.id) } else { expanded.insert(g.id) } }
            } label: {
                HStack {
                    Text(open ? "Hide walls" : "Show walls and photos").font(.system(size: 13, weight: .medium))
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(Theme.accent)
            }
            if open {
                VStack(spacing: 0) {
                    ForEach(floor.walls.filter { ids.contains($0.id) }) { w in
                        Divider().overlay(Theme.hairline)
                        wallRow(w, floor: floor, lib: lib)
                    }
                }
            }
        }
        .softSurface()
    }

    private func wallRow(_ w: Wall, floor: Floor, lib: MaterialLibrary) -> some View {
        HStack(spacing: 10) {
            WallPhotoThumb(url: photoFile(w, floor).map { store.assetURL(projectId: projectId, file: $0) })
            VStack(alignment: .leading, spacing: 3) {
                Text("\(w.id.uppercased()) · \(DisplayUnits.length(w.length, digits: 1)) · \(Int((w.thicknessM * 100).rounded())) cm")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Text(reason(w)).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(2)
            }
            Spacer(minLength: 4)
            if w.materialSource == .confirmed {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good)
            }
            Menu {
                if w.materialSource != .confirmed && w.materialId != MaterialLibrary.unknownId {
                    Button("Confirm \(shortName(lib.material(w.materialId).name))") { apply(w.materialId, to: [w.id], position: nil) }
                }
                ForEach(w.materialGuesses.filter { $0.materialId != w.materialId }, id: \.materialId) { gs in
                    Button(lib.material(gs.materialId).name) { apply(gs.materialId, to: [w.id], position: nil) }
                }
                Button("Other…") { picking = PickTarget(id: w.id, wallIds: [w.id], position: nil) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 18)).foregroundStyle(Theme.accent)
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: Helpers

    private func alternatives(_ g: MaterialConfirmGroup, lib: MaterialLibrary) -> [String] {
        var out = g.alternatives
        // Always offer the usual suspects for the position, so a wrong prior is one tap away.
        let common = g.position == .exterior
            ? ["concrete", "brick_double", "block", "glass_double", "metal_cladding", "wood_wall"]
            : ["drywall", "brick", "block", "concrete_100", "glass_partition", "wood_wall"]
        for c in common where !out.contains(c) && c != g.materialId && lib.contains(c) { out.append(c) }
        return Array(out.filter { $0 != g.materialId }.prefix(6))
    }

    /// "Concrete, 20 cm" -> "Concrete, 20 cm"; long catalogue names cut at the first bracket.
    private func shortName(_ s: String) -> String {
        if let i = s.firstIndex(of: "(") { return String(s[..<i]).trimmingCharacters(in: .whitespaces) }
        return s
    }

    private func photoFile(_ w: Wall, _ f: Floor) -> String? {
        if let p = w.photoFiles?.first { return p }
        return f.evidence?.first { $0.kind == .photo && $0.objectType == "wall" && $0.objectId == w.id && $0.file != nil }?.file
    }

    private func reason(_ w: Wall) -> String {
        switch w.materialSource {
        case .confirmed: return "Confirmed"
        case .none: return "No suggestion yet"
        case .suggested:
            let r = w.materialGuesses.first { $0.materialId == w.materialId }?.reason ?? ""
            return r.isEmpty ? "Suggested" : r.prefix(1).uppercased() + r.dropFirst()
        }
    }

    private func apply(_ materialId: String, to ids: Set<String>, position: WallPosition?) {
        guard let project = store.project(projectId) else { return }
        let lib = project.materials
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            MaterialConfirm.set(materialId, walls: ids, in: &f, library: lib)
        }
        // The main group of outer or inner walls becomes the site's construction for later scans.
        if let position, let floor = store.project(projectId)?.floors.first(where: { $0.id == floorId }) {
            let pos = WallMaterialPriors.positions(walls: floor.walls, rooms: floor.rooms)
            var lengthBy: [String: Double] = [:]
            for w in floor.walls where pos[w.id] == position { lengthBy[w.materialId, default: 0] += w.length }
            if lengthBy.max(by: { $0.value < $1.value })?.key == materialId {
                store.update(projectId) { p in
                    var d = p.siteDefaults ?? SiteDefaults()
                    var c = d.construction ?? ConstructionProfile.suggested(environment: floor.surveyEnvironment,
                                                                             region: Locale.current.region?.identifier)
                    if position == .exterior { c.exteriorMaterialId = materialId } else { c.interiorMaterialId = materialId }
                    c.confirmed = true
                    d.construction = c
                    p.siteDefaults = d
                }
                note = "Saved as this site's usual \(position.singular) material. Later scans start from it."
            }
        }
        Haptics.success()
    }

    /// Suggestions for walls still unknown (floors scanned before 0.15): camera labels from their
    /// saved photos, then the same rules as a new scan.
    private func suggestUnknown(_ project: SiteProject, _ floor: Floor) {
        working = true
        let profile = project.siteDefaults?.construction
            ?? ConstructionProfile.suggested(environment: floor.surveyEnvironment, region: Locale.current.region?.identifier)
        var photos: [String: URL] = [:]
        for w in floor.walls where w.materialSource == .none && photos.count < 40 {
            if let f = photoFile(w, floor) { photos[w.id] = store.assetURL(projectId: projectId, file: f) }
        }
        let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        Task {
            let toRead = hot ? [:] : photos
            let labels: [String: [ClassifierLabel]] = await Task.detached(priority: .utility) {
                var out: [String: [ClassifierLabel]] = [:]
                for (id, url) in toRead {
                    guard let data = try? Data(contentsOf: url) else { continue }
                    let l = autoreleasepool { MaterialClassifier.shared.labels(jpeg: data) }
                    if !l.isEmpty { out[id] = l }
                }
                return out
            }.value
            var result = WallMaterialPriors.Result()
            store.updateFloor(projectId: projectId, floorId: floorId) { f in
                result = WallMaterialPriors.apply(to: &f, profile: profile, library: project.materials, labels: labels)
            }
            working = false
            note = "Suggested a material for \(result.suggested) wall(s)" + (result.withPhoto > 0 ? ", \(result.withPhoto) using their photo." : ".")
            Haptics.success()
        }
    }
}

/// A small wall photo, decoded at thumbnail size off the main thread and cached.
struct WallPhotoThumb: View {
    let url: URL?
    @State private var image: UIImage?
    private static let cache = NSCache<NSURL, UIImage>()

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surfaceHigh)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: url == nil ? "photo.badge.exclamationmark" : "photo")
                    .font(.system(size: 14)).foregroundStyle(Theme.textFaint)
            }
        }
        .frame(width: 54, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: url) {
            guard let url else { return }
            if let c = Self.cache.object(forKey: url as NSURL) { image = c; return }
            let img = await Task.detached(priority: .utility) { Self.thumbnail(url, maxPixel: 160) }.value
            if let img { Self.cache.setObject(img, forKey: url as NSURL); image = img }
        }
    }

    static func thumbnail(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
