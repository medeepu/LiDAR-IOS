import Foundation

/// Writes the full export (JSON + per-floor PNG/SVG/DXF + photos + raw scans) and zips it.
enum ExportBundle {
    struct Options {
        var pxPerM: Double = 50
        var includeRawScans = true
        var includePhotos = true
    }

    struct Result {
        var zipURL: URL
        var folderURL: URL
        var files: [String]
    }

    @MainActor
    static func make(project: SiteProject, store: ProjectStore, options: Options = .init()) throws -> Result {
        let fm = FileManager.default
        let stamp: String = {
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmm"
            return f.string(from: Date())
        }()
        let name = "SiteScan_\(FloorExportFiles.slug(project.name))_\(stamp)"
        let tmp = fm.temporaryDirectory.appendingPathComponent("exports", isDirectory: true)
        let folder = tmp.appendingPathComponent(name, isDirectory: true)
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        var files: [String] = []
        var mappings: [String: ImageMapping] = [:]

        for floor in project.floors where floor.hasGeometry || !floor.accessPoints.isEmpty {
            let names = FloorExportFiles(floor: floor)
            var style = PlanStyle()
            style.pxPerM = options.pxPerM
            style.title = "\(project.name) · \(floor.name) (level \(floor.level))"
            let drawing = PlanDrawing.build(floor: floor, library: project.materials, style: style)
            mappings[floor.id] = drawing.mapping

            if let png = PNGRenderer.png(drawing) {
                try png.write(to: folder.appendingPathComponent(names.png)); files.append(names.png)
            }
            try SVGExporter.svg(drawing).write(to: folder.appendingPathComponent(names.svg), atomically: true, encoding: .utf8)
            files.append(names.svg)
            try DXFExporter.dxf(floor: floor, library: project.materials)
                .write(to: folder.appendingPathComponent(names.dxf), atomically: true, encoding: .utf8)
            files.append(names.dxf)
        }

        let doc = SiteModelExporter.document(project: project, mappings: mappings)
        try SiteModelExporter.jsonData(doc).write(to: folder.appendingPathComponent("sitemodel.json"))
        files.append("sitemodel.json")

        // Assets: AP photos and raw RoomPlan files.
        let assets = store.assetsFolder(for: project.id)
        var wanted: [String] = []
        if options.includePhotos { wanted += project.floors.flatMap { $0.accessPoints.compactMap { $0.photoFile } } }
        if options.includeRawScans { wanted += project.floors.flatMap { $0.scanFiles } }
        if !wanted.isEmpty {
            let dest = folder.appendingPathComponent("assets", isDirectory: true)
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            for f in Set(wanted) {
                let src = assets.appendingPathComponent(f)
                if fm.fileExists(atPath: src.path) {
                    try? fm.copyItem(at: src, to: dest.appendingPathComponent(f))
                    files.append("assets/\(f)")
                }
            }
        }

        try readme(project: project).write(to: folder.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
        files.append("README.txt")

        let zip = try zipFolder(folder, to: tmp.appendingPathComponent(name + ".zip"))
        return Result(zipURL: zip, folderURL: folder, files: files)
    }

    /// Zips a folder using the system's built-in "for uploading" coordinator (no third-party zip library).
    static func zipFolder(_ folder: URL, to destination: URL) throws -> URL {
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: [.forUploading], error: &coordError) { zipped in
            do { try fm.copyItem(at: zipped, to: destination) } catch { copyError = error }
        }
        if let e = coordError ?? copyError { throw e }
        return destination
    }

    static func readme(project: SiteProject) -> String {
        """
        SiteScan export: \(project.name)
        Schema: sitemodel/0.1 (see sitemodel.json)

        Files
          sitemodel.json          Floors, walls (material, thickness, per-band loss), doors/windows,
                                  obstacles, rooms, access points, AP-to-AP distances and walls crossed.
          floor_L<n>_<name>.png   Floor plan image. Scale and origin are in sitemodel.json -> floors[].image.
          floor_L<n>_<name>.svg   Same plan as vector graphics.
          floor_L<n>_<name>.dxf   CAD plan in metres. One layer per wall material (WALL_<MATERIAL>).
          assets/                 AP photos and raw Apple RoomPlan output (JSON + USDZ 3D model).

        Importing into an NMS
          Image-only tools (SolarWinds, Zabbix, OpManager maps): upload the PNG and set the scale
          from px_per_m in sitemodel.json (or the scale bar on the image). Place APs at
          px = origin_px[0] + x * px_per_m, py = origin_px[1] - y * px_per_m.
          CAD-based planners (e.g. Omada): import the DXF in metres and map each WALL_* layer to a wall type.

        Caveats
          Wall materials marked material_confirmed=false are camera/thickness suggestions.
          thickness_source tells you whether a thickness was measured or defaulted.
          Attenuation values are rough planning numbers, not measurements.
          estimated_path_loss_db is free-space loss plus wall loss: a planning estimate only.
        """
    }
}
