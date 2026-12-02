import Foundation
import UIKit
import PDFKit
import SceneKit

/// Writes the export set the surveyor picked, validates every file, and zips it.
///
///   sitemodel.json                    vendor-neutral model (sitemodel/0.3)
///   opmanager/ap_positions.csv        AP positions in pixels on the floor PNGs
///   floor_L<n>_<name>.png/.svg/.dxf   per-floor plans (scale in sitemodel.json)
///   report/<site>_survey_report.pdf   survey report
///   schedules/*.csv, <site>_schedules.xlsx
///   3d/<site>.obj + .mtl, <site>.usdz, <site>.ifc
///   assets/                           AP and element photos, raw RoomPlan scans
enum ExportFormat: String, CaseIterable, Identifiable, Codable {
    case json, pdf, png, opmanager, svg, dxf, csv, xlsx, obj, usdz, ifc

    var id: String { rawValue }

    var title: String {
        switch self {
        case .json: return "Site model (JSON)"
        case .pdf: return "Survey report (PDF)"
        case .png: return "Floor plans (PNG)"
        case .opmanager: return "AP positions for OpManager (CSV)"
        case .svg: return "Floor plans (SVG)"
        case .dxf: return "CAD plans (DXF)"
        case .csv: return "Schedules (CSV)"
        case .xlsx: return "Schedules (Excel XLSX)"
        case .obj: return "3D model (OBJ + MTL)"
        case .usdz: return "3D model (USDZ)"
        case .ifc: return "BIM model (IFC4)"
        }
    }

    var detail: String {
        switch self {
        case .json: return "Walls, materials, per-band loss, APs, AP pairs. For NMS integrations."
        case .pdf: return "Plans, measurements with confidence, schedules, AP pairs, audit."
        case .png: return "Raster plan at a known px/m. For OpManager, SolarWinds, Zabbix maps."
        case .opmanager: return "Each AP's pixel position on the floor PNG, with MAC, serial, IP and model, for placing devices on the OpManager floor map."
        case .svg: return "Vector plan for browsers, Illustrator, Visio, Inkscape."
        case .dxf: return "AutoCAD R12, metres. One layer per wall material. Opens in AutoCAD, BricsCAD, Ekahau, Omada."
        case .csv: return "One file per schedule. Walls, rooms, doors & windows, APs, pairs, objects, audit."
        case .xlsx: return "One workbook, one sheet per schedule, with filters."
        case .obj: return "Walls with door and window holes, slabs, objects, APs. Blender, SketchUp, MeshLab."
        case .usdz: return "Same model for Quick Look, AR Quick Look and Reality Composer."
        case .ifc: return "Storeys, walls with openings, doors, windows, spaces, quantities. Revit, ArchiCAD, BIM viewers."
        }
    }

    var symbol: String {
        switch self {
        case .json: return "curlybraces"
        case .pdf: return "doc.richtext"
        case .png: return "photo"
        case .opmanager: return "mappin.and.ellipse"
        case .svg: return "scribble.variable"
        case .dxf: return "square.and.pencil"
        case .csv: return "tablecells"
        case .xlsx: return "tablecells.badge.ellipsis"
        case .obj: return "cube"
        case .usdz: return "arkit"
        case .ifc: return "building.columns"
        }
    }
}

enum ExportBundle {
    struct Options {
        var formats: Set<ExportFormat> = Set(ExportFormat.allCases)
        var pxPerM: Double = 50
        var includeRawScans = true
        var includePhotos = true
        /// Floors and versions to export (all floors at their current plan by default).
        var scope = ExportScope()
        /// Name of the preset the options came from, for the export history.
        var presetName: String?
    }

    /// One written file and the result of checking it.
    struct FileCheck: Identifiable, Hashable {
        var id: String { path }
        var path: String
        var bytes: Int
        var ok: Bool
        var note: String
    }

    struct Result {
        var zipURL: URL
        var folderURL: URL
        var files: [FileCheck]
        /// Version exported per floor id (0 = current plan with unsaved changes).
        var floorVersions: [String: Int] = [:]
        var allValid: Bool { files.allSatisfy { $0.ok } }
    }

    @MainActor
    static func make(project fullProject: SiteProject, store: ProjectStore, options: Options = .init()) throws -> Result {
        let fm = FileManager.default
        // Only the floors in scope, each at its chosen version.
        let project = options.scope.apply(to: fullProject) { fid, n in store.snapshot(projectId: fullProject.id, floorId: fid, number: n) }
        var floorVersions: [String: Int] = [:]
        for fl in project.floors {
            if let original = fullProject.floors.first(where: { $0.id == fl.id }) {
                floorVersions[fl.id] = ExportHistory.exportedVersion(original, scope: options.scope, hasDraft: store.hasDraft(original))
            }
        }
        // Each floor's survey before the latest, for "changed since last survey".
        var baselines: [String: SurveyBaseline] = [:]
        for fl in fullProject.floors {
            if let v = SurveyChanges.baselineVersion(fl), let snap = store.snapshot(projectId: fullProject.id, floorId: fl.id, number: v.number) {
                baselines[fl.id] = SurveyBaseline(version: v, floor: FloorVersioning.restore(snap, onto: fl))
            }
        }
        let stamp: String = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd-HHmm"
            return f.string(from: Date())
        }()
        let slug = FloorExportFiles.slug(project.name)
        let name = "SiteScan_\(slug)_\(stamp)"
        let tmp = fm.temporaryDirectory.appendingPathComponent("exports", isDirectory: true)
        let folder = tmp.appendingPathComponent(name, isDirectory: true)
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        var written: [String] = []
        func writeData(_ data: Data, _ path: String) throws {
            let url = folder.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            written.append(path)
        }
        func writeText(_ text: String, _ path: String) throws { try writeData(Data(text.utf8), path) }
        let f = options.formats

        // Plans
        var mappings: [String: ImageMapping] = [:]
        for floor in project.floors where floor.hasGeometry || !floor.accessPoints.isEmpty {
            let names = FloorExportFiles(floor: floor)
            var style = PlanStyle()
            style.pxPerM = options.pxPerM
            style.title = "\(project.name) · \(floor.name) (level \(floor.level))"
            let drawing = PlanDrawing.build(floor: floor, library: project.materials, style: style)
            if f.contains(.png), let png = PNGRenderer.png(drawing) {
                try writeData(png, names.png)
                mappings[floor.id] = drawing.mapping
            }
            if f.contains(.opmanager) && mappings[floor.id] == nil { mappings[floor.id] = drawing.mapping }
            if f.contains(.svg) { try writeText(SVGExporter.svg(drawing), names.svg); mappings[floor.id] = drawing.mapping }
            if f.contains(.dxf) { try writeText(DXFExporter.dxf(floor: floor, library: project.materials), names.dxf) }
        }

        if f.contains(.json) {
            let doc = SiteModelExporter.document(project: project, mappings: mappings, catalog: APCatalogStore.shared.models,
                                                 versions: floorVersions, baselines: baselines)
            try writeData(try SiteModelExporter.jsonData(doc), "sitemodel.json")
        }
        if f.contains(.opmanager) {
            try writeText(OpManagerExport.csv(project: project, mappings: mappings), "opmanager/ap_positions.csv")
        }
        if f.contains(.pdf) { try writeData(PDFReport.make(project: project), "report/\(slug)_survey_report.pdf") }

        if f.contains(.csv) || f.contains(.xlsx) {
            let schedules = ScheduleBuilder.all(project: project)
            if f.contains(.csv) {
                for s in schedules { try writeText(CSVExporter.csv(s), "schedules/\(s.id).csv") }
            }
            if f.contains(.xlsx) {
                try writeData(XLSXExporter.workbook(schedules, title: project.name), "schedules/\(slug)_schedules.xlsx")
            }
        }

        if f.contains(.obj) {
            let mesh = Mesh3D.build(project: project)
            try writeText(OBJExporter.obj(mesh, mtlName: "\(slug).mtl", title: project.name), "3d/\(slug).obj")
            try writeText(OBJExporter.mtl(mesh), "3d/\(slug).mtl")
        }
        if f.contains(.usdz) {
            let path = "3d/\(slug).usdz"
            let url = folder.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            do { try USDZExporter.write(project: project, to: url); written.append(path) } catch {
                try writeText("USDZ export failed on this device: \(error.localizedDescription)\nUse the OBJ or IFC model instead.\n",
                          "3d/USDZ_FAILED.txt")
            }
        }
        if f.contains(.ifc) { try writeText(IFCExporter.ifc(project: project), "3d/\(slug).ifc") }

        // Assets
        let assets = store.assetsFolder(for: project.id)
        var wanted: [String] = []
        if options.includePhotos {
            for fl in project.floors {
                wanted += fl.accessPoints.flatMap { $0.allPhotos }
                wanted += fl.walls.flatMap { $0.photoFiles ?? [] }
                wanted += fl.rooms.flatMap { $0.photoFiles ?? [] }
                wanted += fl.openings.flatMap { $0.photoFiles ?? [] }
            }
        }
        if options.includeRawScans { wanted += project.floors.flatMap { $0.scanFiles } }
        for file in Set(wanted).sorted() {
            let src = assets.appendingPathComponent(file)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dest = folder.appendingPathComponent("assets/\(file)")
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: src, to: dest)
            written.append("assets/\(file)")
        }

        try writeText(readme(project: project, formats: f), "README.txt")

        let checks = written.map { ExportValidator.check(folder.appendingPathComponent($0), path: $0) }
        let zipURL = tmp.appendingPathComponent(name + ".zip")
        try? fm.removeItem(at: zipURL)
        try ZipWriter.zip(folder: folder).write(to: zipURL, options: .atomic)
        return Result(zipURL: zipURL, folderURL: folder, files: checks, floorVersions: floorVersions)
    }

    static func readme(project: SiteProject, formats: Set<ExportFormat>) -> String {
        var lines = [
            "SiteScan export: \(project.name)",
            "Schema: \(SiteModelExporter.schema). Units: metres. Plan frame: x right, y up (CAD style), per floor.",
            "",
            "Files",
        ]
        if formats.contains(.json) {
            lines.append("  sitemodel.json            Floors, walls (material, thickness, per-band loss), doors/windows, objects,")
            lines.append("                            rooms, access points, AP-to-AP distances and walls crossed.")
        }
        if formats.contains(.png) { lines.append("  floor_L<n>_<name>.png     Plan image. Scale and origin: sitemodel.json -> floors[].image.") }
        if formats.contains(.opmanager) {
            lines.append("  opmanager/ap_positions.csv  Each AP's pixel position (x_px, y_px) on its floor PNG, with MAC, serial and IP.")
            lines.append("                            In OpManager, upload the PNG as the floor map and place each AP at its pixel position.")
        }
        if formats.contains(.svg) { lines.append("  floor_L<n>_<name>.svg     Same plan as vector graphics.") }
        if formats.contains(.dxf) { lines.append("  floor_L<n>_<name>.dxf     CAD plan in metres. One layer per wall material (WALL_<MATERIAL>).") }
        if formats.contains(.pdf) { lines.append("  report/                   Survey report (PDF).") }
        if formats.contains(.csv) { lines.append("  schedules/*.csv           One CSV per schedule (UTF-8 with BOM).") }
        if formats.contains(.xlsx) { lines.append("  schedules/*.xlsx          All schedules in one Excel workbook.") }
        if formats.contains(.obj) { lines.append("  3d/*.obj + .mtl           3D model, Y up, metres.") }
        if formats.contains(.usdz) { lines.append("  3d/*.usdz                 3D model for Quick Look / AR Quick Look.") }
        if formats.contains(.ifc) { lines.append("  3d/*.ifc                  IFC4 BIM model: storeys, walls with openings, doors, windows, spaces.") }
        lines += [
            "  assets/                   Photos and raw Apple RoomPlan output (JSON + USDZ per room).",
            "",
            "Importing",
            "  Image-only NMS maps (OpManager, SolarWinds, Zabbix): upload the PNG and set the scale from px_per_m",
            "  in sitemodel.json (or the scale bar). Place APs at px = origin_px[0] + x * px_per_m,",
            "  py = origin_px[1] - y * px_per_m.",
            "  CAD and planning tools (AutoCAD, Omada, Ekahau): import the DXF in metres and map each WALL_* layer",
            "  to a wall type. DWG: open the DXF in AutoCAD or the free ODA File Converter and save as DWG.",
            "  BIM (Revit, ArchiCAD): link or open the IFC file.",
            "",
            "Caveats",
            "  material_confirmed=false means a camera/thickness suggestion the surveyor hasn't confirmed.",
            "  thickness_source says whether a thickness was measured or defaulted; confidences are estimates.",
            "  Attenuation values are planning numbers, not measurements. Floor elevations are typed in.",
        ]
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Opens each exported file the way a consumer would and reports problems.
enum ExportValidator {
    static func check(_ url: URL, path: String) -> ExportBundle.FileCheck {
        let data = (try? Data(contentsOf: url)) ?? Data()
        func r(_ ok: Bool, _ note: String) -> ExportBundle.FileCheck {
            ExportBundle.FileCheck(path: path, bytes: data.count, ok: ok && !data.isEmpty, note: data.isEmpty ? "empty file" : note)
        }
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "json":
            guard let obj = try? JSONSerialization.jsonObject(with: data) else { return r(false, "not valid JSON") }
            if path.hasPrefix("assets/") { return r(true, "JSON") }
            let schema = (obj as? [String: Any])?["schema"] as? String
            return r(schema?.hasPrefix("sitemodel/") == true, schema.map { "schema \($0)" } ?? "missing schema")
        case "png", "jpg", "jpeg":
            guard let img = UIImage(data: data) else { return r(false, "image does not decode") }
            return r(img.size.width > 0, "\(Int(img.size.width * img.scale))×\(Int(img.size.height * img.scale)) px")
        case "svg":
            let ok = XMLWellFormed.check(data)
            return r(ok, ok ? "well-formed SVG" : "XML not well-formed")
        case "pdf":
            guard let pdf = PDFDocument(data: data) else { return r(false, "PDF does not open") }
            return r(pdf.pageCount > 0, "\(pdf.pageCount) page(s)")
        case "dxf":
            let text = String(decoding: data, as: UTF8.self)
            let pairs = text.split(separator: "\n", omittingEmptySubsequences: false)
            let entities = text.components(separatedBy: "\n0\nLINE\n").count - 1
            let ok = pairs.count % 2 == 1 && text.contains("SECTION") && text.hasSuffix("0\nEOF\n")
            return r(ok, ok ? "R12, \(entities) lines" : "DXF structure broken")
        case "csv":
            let text = String(decoding: data, as: UTF8.self)
            let rows = text.components(separatedBy: "\r\n").filter { !$0.isEmpty }
            return r(!rows.isEmpty, "\(max(0, rows.count - 1)) row(s)")
        case "xlsx":
            let names = ZipReader.entryNames(data)
            let sheets = names.filter { $0.hasPrefix("xl/worksheets/sheet") }.count
            let ok = names.contains("[Content_Types].xml") && names.contains("xl/workbook.xml") && sheets > 0
            return r(ok, ok ? "\(sheets) sheet(s)" : "workbook parts missing")
        case "obj":
            let text = String(decoding: data, as: UTF8.self)
            var v = 0, faces = 0, bad = 0
            for line in text.split(separator: "\n") {
                if line.hasPrefix("v ") { v += 1 }
                else if line.hasPrefix("f ") {
                    faces += 1
                    for idx in line.split(separator: " ").dropFirst() where (Int(idx) ?? 0) < 1 || (Int(idx) ?? 0) > v { bad += 1 }
                }
            }
            return r(bad == 0 && faces > 0, bad == 0 ? "\(v) vertices, \(faces) faces" : "\(bad) bad face index(es)")
        case "mtl":
            let text = String(decoding: data, as: UTF8.self)
            return r(text.contains("newmtl"), "\(text.components(separatedBy: "newmtl").count - 1) material(s)")
        case "usdz":
            let ok = (try? SCNScene(url: url, options: nil)) != nil
            return r(ok, ok ? "opens in SceneKit" : "SceneKit cannot open it")
        case "usda", "usdc":
            return r(true, "USD")
        case "ifc":
            let text = String(decoding: data, as: UTF8.self)
            let ok = text.hasPrefix("ISO-10303-21;") && text.contains("FILE_SCHEMA(('IFC4'))") && text.contains("END-ISO-10303-21;")
            let refsOK = IFCRefCheck.unresolved(text).isEmpty
            let walls = text.components(separatedBy: "=IFCWALL(").count - 1
            return r(ok && refsOK, ok ? (refsOK ? "IFC4, \(walls) wall(s)" : "unresolved references") : "STEP header broken")
        case "txt":
            return r(true, "text")
        default:
            return r(true, "copied")
        }
    }
}
