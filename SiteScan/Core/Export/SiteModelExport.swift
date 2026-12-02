import Foundation

// The vendor-neutral export: sitemodel/0.3 JSON. 0.2 added RF settings, area types, AP models,
// orientation and radios, closets and cable runs; 0.3 adds buildings, how each floor lines up in
// its building, the slab under each floor and no-AP / mount zones. Every earlier field is
// unchanged, so 0.1 and 0.2 readers keep working. Field names follow the draft in
// the research doc, plus confidence/source fields on every inferred value and
// pre-computed AP pairs. See docs/sitemodel-0.1.md for the full description.

struct SiteModelDocument: Codable {
    var schema = SiteModelExporter.schema
    var generator: Generator
    var units = "m"
    var coordinateFrame: CoordinateFrame
    var site: SiteInfo
    var floors: [FloorDTO]
    var apPairs: [APPairDTO]
    var materials: [String: MaterialDTO]
    // 0.2
    var rf: RFDTO? = nil
    var requirementProfiles: [RequirementProfile]? = nil
    var areaTypes: [AreaType]? = nil
    /// Catalogue models used by APs in this export, by catalogue id.
    var apModels: [String: APModelDTO]? = nil
    // 0.3
    var buildings: [BuildingDTO]? = nil

    struct BuildingDTO: Codable {
        var id: String
        var name: String
        var outdoor: Bool
        /// Floor ids in this building, lowest level first.
        var floors: [String]
    }

    /// How a floor's plan sits in its building's shared frame, so floors can be stacked:
    /// building point = rotate the plan point clockwise by `rotation_deg` about the plan origin,
    /// then add `offset_m`. Identity (0, [0, 0]) when the floor hasn't been aligned.
    struct AlignmentDTO: Codable {
        var rotationDeg: Double
        var offsetM: Vec2
        var aligned: Bool
    }

    /// The slab under a floor (between it and the floor below).
    struct SlabDTO: Codable {
        var material: String
        /// "floor" when set on the floor, "site_default" otherwise.
        var source: String
        var thicknessM: Double
        var attenuationDb: BandValues
        /// "measured" when entered for the floor, "typical" for the material's usual thickness.
        var thicknessSource: String? = nil
    }

    struct ZoneDTO: Codable {
        var id: String
        var name: String
        /// "no_ap" or "mount_only".
        var kind: String
        var polygon: [Vec2]
    }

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
        // 0.3
        var uncertainty: WallUncertaintyDTO? = nil
        /// Composite construction, when the surveyor confirmed one. `attenuation_db` is then its layers' sum.
        var assembly: AssemblyDTO? = nil
    }

    struct AssemblyDTO: Codable {
        var id: String
        var name: String
        var totalThicknessM: Double
        /// Outside face first.
        var layers: [LayerDTO]
    }

    struct LayerDTO: Codable {
        var kind: String
        var name: String
        var thicknessM: Double
        var attenuationDb: BandValues
    }

    /// Where a wall's numbers came from and how far off they may be. Basis is one of
    /// measured, entered, confirmed, estimated, assumed.
    struct WallUncertaintyDTO: Codable {
        var thicknessBasis: String
        var thicknessSource: String
        var thicknessRangeM: ValueRange?
        var materialBasis: String
        var materialSource: String
        /// Loss range per band ("2.4", "5", "6") over the thickness range and the materials the wall could be.
        var attenuationRangeDb: [String: ValueRange]
    }

    struct CeilingDTO: Codable {
        var heightM: Double?
        var basis: String
        var source: String
        var rangeM: ValueRange?
    }

    struct APUncertaintyDTO: Codable {
        var positionBasis: String
        var positionSource: String
        /// Radius around position_m the AP is within.
        var positionRadiusM: Double
        var heightBasis: String
        var heightSource: String
        var heightRangeM: ValueRange?
    }

    struct ReadinessDTO: Codable {
        /// 0-100. RF readiness, not scan completeness.
        var score: Int
        /// ready, verify or incomplete.
        var state: String
        /// 0-100. Scan completeness (outline, coverage, scan quality).
        var completeness: Int
        /// Scanning mode the rules came from.
        var environment: String
        var categories: [ReadinessCategoryDTO]
        var actions: [ReadinessActionDTO]
    }

    struct ReadinessCategoryDTO: Codable {
        var id: String
        var score: Double
        var weight: Double
        var applies: Bool
        var note: String
    }

    struct ReadinessActionDTO: Codable {
        var id: String
        var title: String
        var detail: String
        var severity: String
        var category: String
        /// walls, openings, obstacles, room, access_points, slab, alignment, rescan
        var target: String
        var ids: [String]
        var room: String?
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
        // 0.2
        var areaType: String? = nil
        var requirement: String? = nil
        var ceilingHeightM: Double? = nil
        // 0.3
        var ceiling: CeilingDTO? = nil
        /// ready, verify or incomplete.
        var readiness: String? = nil
        var readinessIssues: [String]? = nil
        var ceilingType: String? = nil
        var ceilingLossDb: BandValues? = nil
        var plenumDepthM: Double? = nil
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
        // 0.2
        var vendor: String? = nil
        var catalogModel: String? = nil
        var status: String? = nil
        /// Direction the AP faces: 0° = plan +y, clockwise.
        var azimuthDeg: Double? = nil
        var tiltDeg: Double? = nil
        var radios: [APRadio]? = nil
        var ip: String? = nil
        // 0.3
        var uncertainty: APUncertaintyDTO? = nil
        /// Printed marker label ID; its QR code reads "SSAP:" + this.
        var markerId: String? = nil
        var evidence: APEvidenceDTO? = nil
    }

    /// What device detection saw for the AP, so it can be identified remotely.
    struct APEvidenceDTO: Codable {
        var device: String
        var confidence: Double
        var sources: [String]
        var observations: Int
        var photo: String?
        /// Close-up cut from the photo.
        var crop: String?
        var labelText: String?
        var mountingGuess: String?
        var facingDeg: Double?
        /// The sightings kept (at most 16): position in ARKit world metres, source, confidence, camera range.
        var sightings: [DeviceSighting]?
    }

    struct BandPlanDTO: Codable {
        var enabled: Bool
        var widthMhz: Int
        var channels: [Int]
        var minTxDbm: Double
        var maxTxDbm: Double
    }

    struct RFDTO: Codable {
        var country: String
        var allowDfs: Bool
        var bands: [String: BandPlanDTO]
        var defaultRequirement: String
    }

    struct PatternDTO: Codable {
        var peakGainDbi: Double
        var stepDeg: Double
        /// Gain relative to peak, dB, clockwise from boresight.
        var horizontal: [Double]
        /// Gain relative to peak, dB. 0 = horizon at boresight, 90 = straight down (Planet/MSI convention).
        var vertical: [Double]
        var source: String
    }

    struct APModelDTO: Codable {
        /// Same as the key in ap_models; access_points[].catalog_model refers to it.
        var id: String
        var vendor: String
        var model: String
        var generation: String
        var environment: String
        var antenna: String
        var bands: [String]
        var maxTxDbm: BandValues
        var peakGainDbi: BandValues
        var verified: Bool
        var patterns: [String: PatternDTO]
    }

    struct ClosetDTO: Codable {
        var id: String
        var name: String
        var kind: String
        var positionM: Vec2
        var rackHeightM: Double
        var racks: Int
    }

    struct CableRunDTO: Codable {
        var id: String
        var ap: String
        var closet: String
        var closetFloor: String?
        var routing: String
        var pathM: [Vec2]
        var horizontalM: Double
        var verticalM: Double
        var riserM: Double
        var slackM: Double
        var permanentLinkM: Double
        var channelM: Double
        var status: String
        var cableType: String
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
        // 0.2
        var closets: [ClosetDTO]? = nil
        var cableRuns: [CableRunDTO]? = nil
        /// Version of this floor the export was made from (nil: the current plan with unsaved changes).
        var version: Int? = nil
        /// IT and IoT devices found by the scan or added by hand (rejected ones are left out).
        var devices: [DeviceDTO]? = nil
        // 0.3
        var building: String? = nil
        var alignment: AlignmentDTO? = nil
        var slab: SlabDTO? = nil
        var zones: [ZoneDTO]? = nil
        var surveyEnvironment: String? = nil
        var readiness: ReadinessDTO? = nil
        /// RF measurements imported from another tool, for calibrating the propagation model.
        var rfMeasurements: [RFMeasurement]? = nil
        /// What changed since the survey before the latest one.
        var changesSinceLastSurvey: ChangesDTO? = nil
    }

    struct ChangesDTO: Codable {
        var baselineVersion: Int
        var baselineDate: String
        var added: Int
        var removed: Int
        var moved: Int
        var changed: Int
        var items: [ChangeItemDTO]
        /// True when more changes exist than are listed.
        var truncated: Bool?
    }

    struct ChangeItemDTO: Codable {
        var kind: String
        var status: String
        var id: String?
        var oldId: String?
        var name: String
        var detail: String
    }

    struct DeviceDTO: Codable {
        var id: String
        var category: String
        var family: String
        var name: String
        var status: String
        var confidence: Double
        var sources: [String]
        var positionM: Vec2
        var heightM: Double
        var vendor: String?
        var model: String?
        var mac: String?
        var serial: String?
        var photo: String?
        /// The AP this device became (access points), or its closet (racks).
        var accessPoint: String?
        var closet: String?
        var typicalPoeW: Double?
        /// Drawn on the blueprint and plan exports.
        var onPlan: Bool?
        // 0.3
        var markerId: String? = nil
        var positionUncertaintyM: Double? = nil
        var heightUncertaintyM: Double? = nil
        var crop: String? = nil
        var observations: Int? = nil
        var mountingGuess: String? = nil
        var facingDeg: Double? = nil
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
    static let appVersion = "0.3.0"
    static let schema = "sitemodel/0.3"

    /// - Parameter mappings: image mapping per floor id, when images were rendered.
    /// - Parameter catalog: AP models, to describe the ones the APs use.
    /// - Parameter versions: version number exported per floor id (0 or missing: current plan).
    static func document(project: SiteProject, mappings: [String: ImageMapping], now: Date = Date(),
                         catalog: [APModelSpec] = APCatalog.starter, versions: [String: Int] = [:],
                         baselines: [String: SurveyBaseline] = [:]) -> SiteModelDocument {
        let rf = project.rfSettings
        let lib = project.materials
        let iso = ISO8601DateFormatter()

        let floors: [SiteModelDocument.FloorDTO] = project.floors.sorted { $0.level < $1.level }.map { f in
            let files = FloorExportFiles(floor: f)
            let image = mappings[f.id].map {
                SiteModelDocument.ImageDTO(file: files.png, svg: files.svg, dxf: files.dxf, pxPerM: $0.pxPerM,
                                           originPx: $0.originPx, widthPx: $0.widthPx, heightPx: $0.heightPx)
            }
            var dto = SiteModelDocument.FloorDTO(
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
                        attenuationDb: lib.wallLoss(w),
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
                                              areaM2: abs(polygonArea(r.polygon)).rounded(toPlaces: 2),
                                              areaType: RFPlanning.areaType(of: r, rf: rf)?.id,
                                              requirement: RFPlanning.requirement(for: r, rf: rf).profile.id,
                                              ceilingHeightM: r.ceilingHeightM)
                },
                accessPoints: f.accessPoints.map { a in
                    SiteModelDocument.AccessPointDTO(
                        id: a.id, name: a.name, mac: a.mac, serial: a.serial, model: a.model,
                        positionM: a.position, mountHeightM: a.mountHeightM.rounded(toPlaces: 3),
                        mounting: a.mounting.rawValue, placement: a.placement.rawValue,
                        photo: a.photoFile, notes: a.notes,
                        vendor: a.vendor, catalogModel: a.catalogId, status: (a.status ?? .existing).rawValue,
                        azimuthDeg: a.azimuthDeg, tiltDeg: a.tiltDeg, radios: a.radios, ip: a.ipAddress)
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
                },
                closets: (f.closets ?? []).isEmpty ? nil : (f.closets ?? []).map(closetDTO),
                cableRuns: (f.cableRuns ?? []).isEmpty ? nil : (f.cableRuns ?? []).compactMap { cableDTO($0, floor: f, project: project) },
                version: versions[f.id].flatMap { $0 > 0 ? $0 : nil },
                devices: f.activeDevices.isEmpty ? nil : f.activeDevices.map(deviceDTO))
            dto.building = f.buildingId
            dto.alignment = .init(rotationDeg: (f.alignRotationDeg ?? 0).rounded(toPlaces: 3),
                                  offsetM: f.alignOffset ?? Vec2(0, 0), aligned: f.isAligned)
            dto.slab = slabDTO(f, project: project)
            let zones = f.zones ?? []
            dto.zones = zones.isEmpty ? nil : zones.map { .init(id: $0.id, name: $0.name, kind: $0.kind.rawValue, polygon: $0.polygon) }
            addProvenance(&dto, floor: f, project: project)
            if let b = baselines[f.id] { dto.changesSinceLastSurvey = changesDTO(old: b.floor, new: f, baseline: b.version, library: lib, iso: iso) }
            return dto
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
        var doc = SiteModelDocument(
            generator: .init(app: "SiteScan", version: appVersion, exportedAt: iso.string(from: now)),
            coordinateFrame: .init(),
            site: .init(name: project.name, building: project.building,
                        capturedAt: captured.map { iso.string(from: $0) }, notes: project.notes),
            floors: floors, apPairs: pairs, materials: mats)

        var bands: [String: SiteModelDocument.BandPlanDTO] = [:]
        for b in WiFiBand.allCases {
            let p = rf[b]
            bands[b.rawValue] = .init(enabled: p.enabled, widthMhz: p.widthMHz, channels: rf.usableChannels(b),
                                      minTxDbm: p.minTxDbm, maxTxDbm: p.maxTxDbm)
        }
        doc.rf = .init(country: rf.country, allowDfs: rf.allowDFS, bands: bands, defaultRequirement: rf.defaultProfileId)
        doc.requirementProfiles = rf.allProfiles
        doc.areaTypes = rf.allAreaTypes
        let used = Set(project.floors.flatMap { $0.accessPoints.compactMap { $0.catalogId } })
        var models: [String: SiteModelDocument.APModelDTO] = [:]
        for m in catalog where used.contains(m.id) { models[m.id] = modelDTO(m) }
        doc.apModels = models.isEmpty ? nil : models
        let buildings = project.buildings ?? []
        doc.buildings = buildings.isEmpty ? nil : buildings.map { b in
            .init(id: b.id, name: b.name, outdoor: b.isOutdoor ?? false,
                  floors: project.floors.filter { $0.buildingId == b.id }.sorted { $0.level < $1.level }.map { $0.id })
        }
        return doc
    }

    /// 0.3: where each number came from, uncertainty ranges, and the floor's RF readiness.
    static func addProvenance(_ dto: inout SiteModelDocument.FloorDTO, floor f: Floor, project: SiteProject) {
        let lib = project.materials
        for i in dto.walls.indices where i < f.walls.count && dto.walls[i].id == f.walls[i].id {
            let w = f.walls[i]
            let th = Uncertainty.thickness(w), m = Uncertainty.material(w, library: lib), loss = Uncertainty.attenuation(w, library: lib)
            var bands: [String: ValueRange] = [:]
            for b in WiFiBand.allCases { bands[b.rawValue] = loss.range(b) }
            if let a = lib.assembly(w.assemblyId) {
                dto.walls[i].assembly = .init(id: a.id, name: a.name, totalThicknessM: a.totalThicknessM.rounded(toPlaces: 4),
                                              layers: a.layers.map { l in
                                                  .init(kind: l.kind, name: LayerKind.kind(l.kind)?.name ?? l.kind,
                                                        thicknessM: l.thicknessM.rounded(toPlaces: 4), attenuationDb: a.layerLoss(l))
                                              })
            }
            dto.walls[i].uncertainty = .init(thicknessBasis: th.basis.rawValue, thicknessSource: th.source,
                                             thicknessRangeM: th.range?.rounded(3), materialBasis: m.basis.rawValue,
                                             materialSource: m.source, attenuationRangeDb: bands)
        }
        let readiness = SurveyReadiness.evaluate(floor: f, project: project)
        for i in dto.rooms.indices where i < f.rooms.count && dto.rooms[i].id == f.rooms[i].id {
            let c = Uncertainty.ceiling(f.rooms[i], floor: f)
            dto.rooms[i].ceiling = .init(heightM: c.heightM.map { $0.rounded(toPlaces: 3) }, basis: c.provenance.basis.rawValue,
                                         source: c.provenance.source, rangeM: c.provenance.range?.rounded(3))
            if let ct = f.rooms[i].ceilingType {
                dto.rooms[i].ceilingType = ct.rawValue
                dto.rooms[i].ceilingLossDb = ct.lossDb
            }
            dto.rooms[i].plenumDepthM = f.rooms[i].plenumDepthM.map { $0.rounded(toPlaces: 3) }
            if let r = readiness.room(f.rooms[i].id) {
                dto.rooms[i].readiness = r.state.rawValue
                dto.rooms[i].readinessIssues = r.issues.isEmpty ? nil : r.issues
            }
        }
        for i in dto.accessPoints.indices where i < f.accessPoints.count && dto.accessPoints[i].id == f.accessPoints[i].id {
            let a = f.accessPoints[i]
            let pos = Uncertainty.apPosition(a), h = Uncertainty.apHeight(a)
            dto.accessPoints[i].markerId = a.markerId
            if let e = a.evidence {
                dto.accessPoints[i].evidence = .init(device: e.deviceId, confidence: e.confidence, sources: e.sources.map { $0.rawValue },
                                                     observations: e.observations, photo: e.photoFile, crop: e.cropFile,
                                                     labelText: e.labelText, mountingGuess: e.mountingGuess?.rawValue,
                                                     facingDeg: e.facingDeg, sightings: e.sightings)
            }
            dto.accessPoints[i].uncertainty = .init(positionBasis: pos.basis.rawValue, positionSource: pos.source,
                                                    positionRadiusM: pos.range?.high ?? 0, heightBasis: h.basis.rawValue,
                                                    heightSource: h.source, heightRangeM: h.range?.rounded(3))
        }
        dto.surveyEnvironment = (f.surveyEnvironment ?? .office).rawValue
        dto.readiness = .init(
            score: readiness.score, state: readiness.state.rawValue, completeness: readiness.completeness,
            environment: readiness.environment.rawValue,
            categories: readiness.categories.map { .init(id: $0.category.rawValue, score: $0.score, weight: $0.category.weight,
                                                         applies: $0.applies, note: $0.note) },
            actions: readiness.actions.map { .init(id: $0.id, title: $0.title, detail: $0.detail, severity: $0.severity.rawValue,
                                                   category: $0.category.rawValue, target: $0.target.kind, ids: $0.target.ids,
                                                   room: $0.roomId) })
        let measurements = f.rfMeasurements ?? []
        dto.rfMeasurements = measurements.isEmpty ? nil : measurements
    }

    /// The slab under a floor: the floor's own material, else the site's default.
    static func changesDTO(old: Floor, new: Floor, baseline: ScanVersion, library: MaterialLibrary,
                           iso: ISO8601DateFormatter) -> SiteModelDocument.ChangesDTO {
        let d = PlanDiffer.diff(old: old, new: new, library: library)
        let changed = d.changed
        return .init(baselineVersion: baseline.number, baselineDate: iso.string(from: baseline.createdAt),
                     added: d.count(.added), removed: d.count(.removed), moved: d.count(.moved), changed: d.count(.changed),
                     items: changed.prefix(SurveyChanges.maxExportItems).map {
                         .init(kind: $0.kind.rawValue, status: $0.status.rawValue, id: $0.newId, oldId: $0.oldId, name: $0.name, detail: $0.detail)
                     },
                     truncated: changed.count > SurveyChanges.maxExportItems ? true : nil)
    }

    static func slabDTO(_ f: Floor, project: SiteProject) -> SiteModelDocument.SlabDTO {
        let fallback = project.rfSettings.propagation?.slabMaterialId ?? PropagationSettings().slabMaterialId
        let id = f.slabMaterialId ?? fallback
        let m = project.materials.material(id)
        let t = f.slabThicknessM
        return .init(material: id, source: f.slabMaterialId == nil ? "site_default" : "floor",
                     thicknessM: (t ?? m.typicalThicknessM).rounded(toPlaces: 3), attenuationDb: m.attenuation(thicknessM: t),
                     thicknessSource: t == nil ? "typical" : "measured")
    }

    static func modelDTO(_ m: APModelSpec) -> SiteModelDocument.APModelDTO {
        var patterns: [String: SiteModelDocument.PatternDTO] = [:]
        for b in m.bands {
            let p = m.pattern(for: b)
            patterns[b.rawValue] = .init(peakGainDbi: p.peakGainDbi, stepDeg: p.stepDeg,
                                         horizontal: p.horizontal.map { $0.rounded(toPlaces: 2) },
                                         vertical: p.vertical.map { $0.rounded(toPlaces: 2) }, source: p.source)
        }
        return .init(id: m.id, vendor: m.vendor, model: m.model, generation: m.generation.rawValue, environment: m.environment.rawValue,
                     antenna: m.antenna.rawValue, bands: m.bands.map { $0.rawValue }, maxTxDbm: m.maxTxDbm,
                     peakGainDbi: m.peakGainDbi, verified: m.verified, patterns: patterns)
    }

    static func deviceDTO(_ d: DetectedDevice) -> SiteModelDocument.DeviceDTO {
        SiteModelDocument.DeviceDTO(id: d.id, category: d.category.rawValue, family: d.family.rawValue, name: d.displayName,
                                    status: d.status.rawValue, confidence: d.confidence, sources: d.sources.map { $0.rawValue },
                                    positionM: d.position, heightM: d.heightM.rounded(toPlaces: 3), vendor: d.vendor, model: d.model,
                                    mac: d.mac, serial: d.serial, photo: d.photoFile, accessPoint: d.linkedAPId, closet: d.linkedClosetId,
                                    typicalPoeW: d.category.typicalPoEW > 0 ? d.category.typicalPoEW : nil, onPlan: d.isOnPlan,
                                    markerId: d.markerId, positionUncertaintyM: d.positionUncertaintyM,
                                    heightUncertaintyM: d.heightUncertaintyM, crop: d.cropFile, observations: d.observations,
                                    mountingGuess: d.mountingGuess?.rawValue, facingDeg: d.facingDeg)
    }

    static func closetDTO(_ c: Closet) -> SiteModelDocument.ClosetDTO {
        .init(id: c.id, name: c.name, kind: c.kind.rawValue, positionM: c.position, rackHeightM: c.rackHeightM, racks: c.racks)
    }

    static func cableDTO(_ r: CableRun, floor: Floor, project: SiteProject) -> SiteModelDocument.CableRunDTO? {
        guard let e = CablePlanner.estimate(r, floor: floor, in: project) else { return nil }
        return .init(id: r.id, ap: r.apId, closet: r.closetId, closetFloor: r.closetFloorId, routing: r.routing.rawValue,
                     pathM: e.path, horizontalM: e.horizontalM.rounded(toPlaces: 2), verticalM: e.verticalM.rounded(toPlaces: 2),
                     riserM: e.riserM.rounded(toPlaces: 2), slackM: e.slackM, permanentLinkM: e.permanentLinkM.rounded(toPlaces: 2),
                     channelM: e.channelM.rounded(toPlaces: 2), status: e.status.rawValue, cableType: r.cableType)
    }

    static func jsonData(_ doc: SiteModelDocument) throws -> Data {
        let enc = JSONEncoder()
        enc.keyEncodingStrategy = .convertToSnakeCase
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(doc)
    }
}
