import Foundation

// The vendor-neutral export: sitemodel/0.1 JSON. Field names follow the draft in
// the research doc, plus confidence/source fields on every inferred value and
// pre-computed AP pairs. See docs/sitemodel-0.1.md for the full description.

struct SiteModelDocument: Codable {
    var schema = "sitemodel/0.1"
    var generator: Generator
    var units = "m"
    var coordinateFrame: CoordinateFrame
    var site: SiteInfo
    var floors: [FloorDTO]
    var apPairs: [APPairDTO]
    var materials: [String: MaterialDTO]

    struct Generator: Codable {
        var app: String
        var version: String
        var exportedAt: String
    }

    struct CoordinateFrame: Codable {
        var description = "Per-floor 2D plan in metres. x = ARKit world x, y = -(ARKit world z), so y points up as in CAD. Heights are metres above that floor's floor plane. Origin is where the scan session started (arbitrary)."
        var yAxis = "up"
    }

    struct SiteInfo: Codable {
        var name: String
        var building: String
        var capturedAt: String?
        var notes: String
    }

    struct ImageDTO: Codable {
        var file: String
        var svg: String
        var dxf: String
        var pxPerM: Double
        /// Pixel position of plan (0, 0). px = origin_px[0] + x * px_per_m; py = origin_px[1] - y * px_per_m.
        var originPx: Vec2
        var widthPx: Int
        var heightPx: Int
    }

    struct WallDTO: Codable {
        var id: String
        var p1: Vec2
        var p2: Vec2
        var lengthM: Double
        var heightM: Double
        var baseM: Double
        var thicknessM: Double
        var thicknessSource: String
        var thicknessConfidence: Double
        var material: String
        var materialSource: String
        var materialConfidence: Double
        var materialConfirmed: Bool
        var attenuationDb: BandValues
        var detectionConfidence: String
        var pairGroup: String?
        var roomplanIds: [String]
    }

    struct OpeningDTO: Codable {
        var id: String
        var wall: String?
        var type: String
        var material: String
        var materialConfirmed: Bool
        /// Distance from the wall's p1 to the opening's centre, along the wall.
        var offsetM: Double
        var widthM: Double
        var heightM: Double
        var sillM: Double
        var center: Vec2
        var isOpen: Bool?
        var attenuationDb: BandValues
        var detectionConfidence: String
    }

    struct ObstacleDTO: Codable {
        var id: String
        var type: String
        var material: String
        var materialConfirmed: Bool
        var polygon: [Vec2]
        var heightM: Double
        var baseM: Double
        var attenuationDb: BandValues
        var detectionConfidence: String
        /// Category group ("furniture", "storage", ...), for filtering in the NMS.
        var group: String? = nil
        /// True outline traced from the LiDAR mesh, when measured. `polygon` is RoomPlan's box.
        var footprint: [Vec2]? = nil
        var shapeSource: String? = nil
    }

    struct RoomDTO: Codable {
        var id: String
        var name: String
        var polygon: [Vec2]
        var areaM2: Double
    }

    struct AccessPointDTO: Codable {
        var id: String
        var name: String
        var mac: String
        var serial: String
        var model: String
        var positionM: Vec2
        var mountHeightM: Double
        var mounting: String
        var placement: String
        var photo: String?
        var notes: String
    }

    struct FloorDTO: Codable {
        var id: String
        var name: String
        var level: Int
        var elevationM: Double
        var ceilingHeightM: Double?
        var image: ImageDTO?
        var walls: [WallDTO]
        var openings: [OpeningDTO]
        var obstacles: [ObstacleDTO]
        var rooms: [RoomDTO]
        var accessPoints: [AccessPointDTO]
        var scanFiles: [String]
        /// How the floor was scanned and how much of it LiDAR covered (new scan flows).
        var scan: ScanDTO? = nil
        /// Photos, mesh files and measurement records captured as evidence.
        var evidence: [EvidenceDTO]? = nil
    }

    struct ScanDTO: Codable {
        var mode: String?
        var coverage: Double?
        var blueprint: String?
        var blueprintAligned: Bool
        /// Blueprint pixel -> plan metres: plan = t + s * R(theta) * (px, -py).
        var blueprintTransform: Similarity2D?
    }

    struct EvidenceDTO: Codable {
        var id: String
        var kind: String
        var file: String?
        var objectType: String
        var objectId: String?
        var at: String
        var cameraPositionM: Vec2?
        var detail: String
    }

    struct CrossingDTO: Codable {
        var wall: String
        var opening: String?
        var through: String
        var material: String
        var point: Vec2
        var attenuationDb: BandValues
    }

    struct APPairDTO: Codable {
        var apA: String
        var apB: String
        var sameFloor: Bool
        var distance2dM: Double
        var distance3dM: Double
        var wallsCrossed: [CrossingDTO]
        var slabsCrossed: Int
        var obstructionDb: BandValues
        var freeSpaceLossDb: BandValues
        var estimatedPathLossDb: BandValues
    }

    struct MaterialDTO: Codable {
        var name: String
        var use: String
        var attenuationDb: BandValues
        var referenceThicknessM: Double
        var scalesWithThickness: Bool
        var source: String
    }
}

/// File names used inside the export bundle, shared by the JSON and the file writers.
struct FloorExportFiles {
    var png: String
    var svg: String
    var dxf: String

    init(floor: Floor) {
        let base = "floor_L\(floor.level)_" + FloorExportFiles.slug(floor.name)
        png = base + ".png"; svg = base + ".svg"; dxf = base + ".dxf"
    }

    static func slug(_ s: String) -> String {
        let allowed = s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let joined = String(allowed).split(separator: "-").joined(separator: "-")
        return joined.isEmpty ? "floor" : joined
    }
}

enum SiteModelExporter {
    static let appVersion = "0.1.0"

    /// - Parameter mappings: image mapping per floor id, when images were rendered.
    static func document(project: SiteProject, mappings: [String: ImageMapping], now: Date = Date()) -> SiteModelDocument {
        let lib = project.materials
        let iso = ISO8601DateFormatter()

        let floors: [SiteModelDocument.FloorDTO] = project.floors.sorted { $0.level < $1.level }.map { f in
            let files = FloorExportFiles(floor: f)
            let image = mappings[f.id].map {
                SiteModelDocument.ImageDTO(file: files.png, svg: files.svg, dxf: files.dxf, pxPerM: $0.pxPerM,
                                           originPx: $0.originPx, widthPx: $0.widthPx, heightPx: $0.heightPx)
            }
            return SiteModelDocument.FloorDTO(
                id: f.id, name: f.name, level: f.level, elevationM: f.elevationM, ceilingHeightM: f.ceilingHeightM,
                image: image,
                walls: f.walls.map { w in
                    SiteModelDocument.WallDTO(
                        id: w.id, p1: w.start, p2: w.end, lengthM: w.length.rounded(toPlaces: 3),
                        heightM: w.heightM.rounded(toPlaces: 3), baseM: w.baseM.rounded(toPlaces: 3),
                        thicknessM: w.thicknessM.rounded(toPlaces: 3), thicknessSource: w.thicknessSource.rawValue,
                        thicknessConfidence: w.thicknessConfidence.rounded(toPlaces: 2),
                        material: w.materialId, materialSource: w.materialSource.rawValue,
                        materialConfidence: w.materialConfidence.rounded(toPlaces: 2),
                        materialConfirmed: w.materialSource == .confirmed,
                        attenuationDb: lib.material(w.materialId).attenuation(thicknessM: w.thicknessM),
                        detectionConfidence: w.detectionConfidence, pairGroup: w.pairGroup, roomplanIds: w.sourceIds)
                },
                openings: f.openings.map { o in
                    SiteModelDocument.OpeningDTO(
                        id: o.id, wall: o.wallId, type: o.kind.rawValue, material: o.materialId,
                        materialConfirmed: o.materialSource == .confirmed,
                        offsetM: o.offsetM.rounded(toPlaces: 3), widthM: o.widthM.rounded(toPlaces: 3),
                        heightM: o.heightM.rounded(toPlaces: 3), sillM: o.sillM.rounded(toPlaces: 3),
                        center: o.center, isOpen: o.isOpen,
                        attenuationDb: lib.material(o.materialId).attenuation(thicknessM: nil),
                        detectionConfidence: o.detectionConfidence)
                },
                obstacles: f.obstacles.map { o in
                    SiteModelDocument.ObstacleDTO(
                        id: o.id, type: o.category, material: o.materialId,
                        materialConfirmed: o.materialSource == .confirmed, polygon: o.polygon,
                        heightM: o.heightM.rounded(toPlaces: 3), baseM: o.baseM.rounded(toPlaces: 3),
                        attenuationDb: lib.material(o.materialId).attenuation(thicknessM: nil),
                        detectionConfidence: o.detectionConfidence,
                        group: o.group.rawValue, footprint: o.footprint, shapeSource: o.shapeSource ?? "roomplan_box")
                },
                rooms: f.rooms.map { r in
                    SiteModelDocument.RoomDTO(id: r.id, name: r.name, polygon: r.polygon,
                                              areaM2: abs(polygonArea(r.polygon)).rounded(toPlaces: 2))
                },
                accessPoints: f.accessPoints.map { a in
                    SiteModelDocument.AccessPointDTO(
                        id: a.id, name: a.name, mac: a.mac, serial: a.serial, model: a.model,
                        positionM: a.position, mountHeightM: a.mountHeightM.rounded(toPlaces: 3),
                        mounting: a.mounting.rawValue, placement: a.placement.rawValue,
                        photo: a.photoFile, notes: a.notes)
                },
                scanFiles: f.scanFiles,
                scan: (f.scanStats?.mode != nil || f.underlay != nil)
                    ? SiteModelDocument.ScanDTO(mode: f.scanStats?.mode, coverage: f.scanStats?.coverage,
                                                blueprint: f.underlay?.imageFile, blueprintAligned: f.underlay?.isAligned ?? false,
                                                blueprintTransform: f.underlay?.transform)
                    : nil,
                evidence: f.evidence.map { list in
                    list.map { e in
                        SiteModelDocument.EvidenceDTO(id: e.id, kind: e.kind.rawValue, file: e.file, objectType: e.objectType,
                                                      objectId: e.objectId, at: iso.string(from: e.at), cameraPositionM: e.cameraPosition, detail: e.detail)
                    }
                })
        }

        let pairs = APAnalysis.pairs(project: project).map { p in
            SiteModelDocument.APPairDTO(
                apA: p.apA, apB: p.apB, sameFloor: p.floorA == p.floorB,
                distance2dM: p.distance2dM, distance3dM: p.distance3dM,
                wallsCrossed: p.crossings.map {
                    SiteModelDocument.CrossingDTO(wall: $0.wallId, opening: $0.openingId, through: $0.through.rawValue,
                                                  material: $0.materialId, point: $0.point, attenuationDb: $0.attenuationDb)
                },
                slabsCrossed: p.slabsCrossed, obstructionDb: p.obstructionDb,
                freeSpaceLossDb: p.freeSpaceLossDb, estimatedPathLossDb: p.estimatedPathLossDb)
        }

        var mats: [String: SiteModelDocument.MaterialDTO] = [:]
        for m in lib.materials {
            mats[m.id] = SiteModelDocument.MaterialDTO(name: m.name, use: m.use.rawValue, attenuationDb: m.attenuationDb,
                                                       referenceThicknessM: m.referenceThicknessM,
                                                       scalesWithThickness: m.scalesWithThickness, source: m.source)
        }

        let captured = project.floors.compactMap { $0.scannedAt }.min()
        return SiteModelDocument(
            generator: .init(app: "SiteScan", version: appVersion, exportedAt: iso.string(from: now)),
            coordinateFrame: .init(),
            site: .init(name: project.name, building: project.building,
                        capturedAt: captured.map { iso.string(from: $0) }, notes: project.notes),
            floors: floors, apPairs: pairs, materials: mats)
    }

    static func jsonData(_ doc: SiteModelDocument) throws -> Data {
        let enc = JSONEncoder()
        enc.keyEncodingStrategy = .convertToSnakeCase
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(doc)
    }
}
