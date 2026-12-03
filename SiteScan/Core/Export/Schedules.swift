import Foundation

// Tabular "schedules" of the site (walls, openings, rooms, APs, AP pairs,
// objects, materials, floors, measurements, audit). The CSV and XLSX exporters
// and the PDF report all read from these, so the numbers always match.

enum Cell: Hashable {
    case text(String)
    case number(Double, decimals: Int)
    case int(Int)
    case bool(Bool)
    case empty

    var plain: String {
        switch self {
        case .text(let s): return s
        case .number(let v, let d): return String(format: "%.\(d)f", v)
        case .int(let i): return String(i)
        case .bool(let b): return b ? "yes" : "no"
        case .empty: return ""
        }
    }
}

struct Schedule: Hashable {
    var id: String          // file / sheet name: "walls", "rooms", ...
    var title: String       // human title
    var columns: [String]
    var rows: [[Cell]]
}

enum ScheduleBuilder {
    static func all(project: SiteProject) -> [Schedule] {
        let floors = project.floors.sorted { $0.level < $1.level }
        let measurements = Dictionary(uniqueKeysWithValues: floors.map { ($0.id, FloorMeasurements(floor: $0, library: project.materials)) })
        return [
            floorsSchedule(floors, measurements),
            walls(project, floors, measurements),
            openings(project, floors, measurements),
            rooms(floors, measurements, rf: project.rfSettings),
            accessPoints(floors, measurements),
            cables(project),
            apPairs(project),
            objects(project, floors),
            devices(floors),
            dimensions(floors),
            materials(project),
            audit(project),
        ]
    }

    private static func n(_ v: Double, _ d: Int = 2) -> Cell { .number(v, decimals: d) }
    private static func pct(_ v: Double) -> Cell { .number(v, decimals: 0) }

    static func floorsSchedule(_ floors: [Floor], _ m: [String: FloorMeasurements]) -> Schedule {
        Schedule(id: "floors", title: "Floors",
                 columns: ["floor_id", "floor", "level", "elevation_m", "gross_area_m2", "net_room_area_m2", "perimeter_m",
                           "footprint_l_m", "footprint_w_m", "avg_ceiling_m", "volume_m3", "walls", "wall_length_m",
                           "exterior_wall_m", "interior_wall_m", "doors", "windows", "openings", "window_area_m2",
                           "glazing_pct", "rooms", "objects", "aps", "area_per_ap_m2", "thickness_measured_pct",
                           "material_confirmed_pct", "scan_gaps", "outline_closed", "scanned_at", "notes"],
                 rows: floors.map { f in
                     let s = m[f.id]!.summary!
                     let o = m[f.id]!.outline
                     return [.text(f.id), .text(f.name), .int(f.level), n(f.elevationM), n(s.grossArea.value, 1),
                             n(s.netRoomArea.value, 1), n(s.outlinePerimeter.value, 1), n(s.footprintLength.value),
                             n(s.footprintWidth.value), n(s.averageCeilingHeight.value), n(s.volume.value, 0),
                             .int(f.walls.count), n(s.wallLength.value, 1), n(s.exteriorWallLength.value, 1),
                             n(s.interiorWallLength.value, 1), .int(s.doorCount), .int(s.windowCount), .int(s.openingCount),
                             n(s.windowArea.value, 1), pct(s.glazingRatio.value), .int(f.rooms.count), .int(f.obstacles.count),
                             .int(s.apCount), s.areaPerAP.map { n($0.value, 0) } ?? .empty,
                             pct(s.thicknessMeasuredShare.value), pct(s.materialConfirmedShare.value), .int(s.scanGaps),
                             .bool(o.isClosed), .text(f.scannedAt.map { ISO8601DateFormatter().string(from: $0) } ?? ""),
                             .text(f.notes ?? "")]
                 })
    }

    static func walls(_ p: SiteProject, _ floors: [Floor], _ m: [String: FloorMeasurements]) -> Schedule {
        let lib = p.materials
        var rows: [[Cell]] = []
        for f in floors {
            for w in f.walls {
                guard let x = m[f.id]?.walls[w.id] else { continue }
                let mat = lib.material(w.materialId)
                rows.append([.text(f.name), .text(w.id), .text(mat.name), .text(w.materialId), .text(w.materialSource.rawValue),
                             n(w.materialConfidence), n(x.length.value), n(x.height.value), n(w.thicknessM, 3),
                             .text(w.thicknessSource.rawValue), n(w.thicknessConfidence), n(x.grossArea.value),
                             n(x.openingArea.value), n(x.netArea.value), n(x.volume.value, 3), n(x.planAngleDeg, 0),
                             .text(x.facing), .bool(x.isExterior), .int(x.doorCount), .int(x.windowCount),
                             .text(x.adjacentRoomIds.joined(separator: " ")), n(x.lossDb.ghz2_4, 1), n(x.lossDb.ghz5, 1),
                             n(x.lossDb.ghz6, 1), .text(w.detectionConfidence), n(w.start.x, 3), n(w.start.y, 3),
                             n(w.end.x, 3), n(w.end.y, 3), .text((w.tags ?? []).joined(separator: ", ")), .text(w.notes ?? "")])
            }
        }
        return Schedule(id: "walls", title: "Wall schedule",
                        columns: ["floor", "wall_id", "material", "material_id", "material_source", "material_confidence",
                                  "length_m", "height_m", "thickness_m", "thickness_source", "thickness_confidence",
                                  "gross_area_m2", "opening_area_m2", "net_area_m2", "volume_m3", "plan_angle_deg", "facing",
                                  "exterior", "doors", "windows", "rooms", "loss_2_4ghz_db", "loss_5ghz_db", "loss_6ghz_db",
                                  "scan_confidence", "x1", "y1", "x2", "y2", "tags", "notes"],
                        rows: rows)
    }

    static func openings(_ p: SiteProject, _ floors: [Floor], _ m: [String: FloorMeasurements]) -> Schedule {
        var rows: [[Cell]] = []
        for f in floors {
            for o in f.openings {
                guard let x = m[f.id]?.openings[o.id] else { continue }
                rows.append([.text(f.name), .text(o.id), .text(o.kind.rawValue), .text(o.wallId ?? ""),
                             .text(p.materials.material(o.materialId).name), .bool(o.materialSource == .confirmed),
                             n(o.widthM), n(o.heightM), n(x.area.value), n(o.sillM), n(x.head.value), n(x.revealDepth.value, 3),
                             .text(o.isOpen.map { $0 ? "open" : "closed" } ?? ""),
                             .text(x.connectsRoomIds.joined(separator: " ")), n(x.lossDb.ghz5, 1),
                             .text(o.detectionConfidence), n(o.center.x, 3), n(o.center.y, 3), .text(o.notes ?? "")])
            }
        }
        return Schedule(id: "openings", title: "Door and window schedule",
                        columns: ["floor", "id", "type", "wall_id", "material", "material_confirmed", "width_m", "height_m",
                                  "area_m2", "sill_m", "head_m", "reveal_depth_m", "state", "connects_rooms", "loss_5ghz_db",
                                  "scan_confidence", "x", "y", "notes"],
                        rows: rows)
    }

    static func rooms(_ floors: [Floor], _ m: [String: FloorMeasurements], rf: RFSettings = RFSettings()) -> Schedule {
        var rows: [[Cell]] = []
        for f in floors {
            for r in f.rooms {
                guard let x = m[f.id]?.rooms[r.id] else { continue }
                rows.append([.text(f.name), .text(r.id), .text(r.name), .text(r.category ?? ""), n(x.area.value), n(x.perimeter.value),
                             n(x.length.value), n(x.width.value), n(x.ceilingHeight.value), .text(x.ceilingHeight.source),
                             n(x.volume.value, 1), n(x.wallArea.value, 1), n(x.windowArea.value), pct(x.glazingRatio.value),
                             .int(x.wallIds.count), .int(x.doorIds.count), .int(x.windowIds.count), .int(x.apIds.count),
                             .text(x.apIds.joined(separator: " ")), .int(x.objectIds.count), n(x.area.confidence),
                             .text(r.notes ?? ""), .text(RFPlanning.areaType(of: r, rf: rf)?.name ?? ""),
                             .text(RFPlanning.requirement(for: r, rf: rf).profile.name),
                             n(RFPlanning.requirement(for: r, rf: rf).profile.minSignalDbm, 0)])
            }
        }
        return Schedule(id: "rooms", title: "Room schedule",
                        columns: ["floor", "room_id", "name", "use", "area_m2", "perimeter_m", "length_m", "width_m",
                                  "ceiling_m", "ceiling_source", "volume_m3", "wall_area_m2", "window_area_m2", "glazing_pct",
                                  "walls", "doors", "windows", "aps", "ap_ids", "objects", "confidence", "notes",
                                  "area_type", "requirement", "min_signal_dbm"],
                        rows: rows)
    }

    static func accessPoints(_ floors: [Floor], _ m: [String: FloorMeasurements]) -> Schedule {
        var rows: [[Cell]] = []
        for f in floors {
            for a in f.accessPoints {
                let x = m[f.id]?.aps[a.id]
                let roomName = x?.roomId.flatMap { id in f.rooms.first { $0.id == id }?.name } ?? ""
                rows.append([.text(f.name), .text(a.id), .text(a.name), .text((a.status ?? .existing).label), .text(a.vendor ?? ""),
                             .text(a.model), .text(a.mac), .text(a.serial), .text(a.assetTag ?? ""), .text(a.ipAddress ?? ""),
                             .text(a.channels ?? ""), n(a.position.x, 3), n(a.position.y, 3), n(a.mountHeightM),
                             .text(a.mounting.rawValue), .text(a.placement.rawValue), .text(roomName),
                             x?.ceilingClearance.map { n($0.value) } ?? .empty, .text(x?.nearestWallId ?? ""),
                             x?.nearestWallDistance.map { n($0.value) } ?? .empty, .text(x?.nearestAPId ?? ""),
                             x?.nearestAPDistance.map { n($0.value) } ?? .empty, x?.wallsToNearestAP.map { .int($0) } ?? .empty,
                             n(x?.mountHeight.confidence ?? 0), .text(a.allPhotos.joined(separator: " ")), .text(a.notes),
                             .text(a.catalogId ?? ""), a.azimuthDeg.map { n($0, 0) } ?? .empty, a.tiltDeg.map { n($0, 0) } ?? .empty,
                             .text(radioText(a))])
            }
        }
        return Schedule(id: "access_points", title: "Access point schedule",
                        columns: ["floor", "ap_id", "name", "status", "vendor", "model", "mac", "serial", "asset_tag", "ip",
                                  "channels", "x_m", "y_m", "mount_height_m", "mounting", "placement", "room",
                                  "ceiling_clearance_m", "nearest_wall", "nearest_wall_m", "nearest_ap", "nearest_ap_m",
                                  "walls_to_nearest_ap", "height_confidence", "photos", "notes",
                                  "catalog_model", "azimuth_deg", "tilt_deg", "radios"],
                        rows: rows)
    }

    /// "5 GHz ch 36 20 MHz 17 dBm; 6 GHz ch 37 80 MHz" for an AP's enabled radios.
    static func radioText(_ a: AccessPoint) -> String {
        (a.radios ?? []).filter { $0.enabled }.map { r -> String in
            var parts: [String] = [r.band.label]
            if let c = r.channel { parts.append("ch \(c)") }
            if let w = r.widthMHz { parts.append("\(w) MHz") }
            if let p = r.txPowerDbm { parts.append("\(Int(p)) dBm") }
            return parts.joined(separator: " ")
        }.joined(separator: "; ")
    }

    static func cables(_ p: SiteProject) -> Schedule {
        let rows: [[Cell]] = CablePlanner.schedule(p).map { r in
            [.text(r.floor), .text(r.ap), .text(r.closet), .text(r.switchName), .text(r.port), .text(r.routing),
             n(r.horizontalM, 1), n(r.verticalM, 1), n(r.riserM, 1), n(r.slackM, 1), n(r.permanentLinkM, 1), n(r.channelM, 1),
             .text(r.status.rawValue)]
        }
        return Schedule(id: "cables", title: "Cable schedule",
                        columns: ["floor", "ap", "closet", "switch", "port", "routing", "horizontal_m", "vertical_m", "riser_m",
                                  "slack_m", "permanent_link_m", "channel_m", "status"],
                        rows: rows)
    }

    static func apPairs(_ p: SiteProject) -> Schedule {
        let names = Dictionary(p.floors.flatMap { $0.accessPoints }.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let rows: [[Cell]] = APAnalysis.pairs(project: p).map { x in
            [.text(names[x.apA] ?? x.apA), .text(names[x.apB] ?? x.apB), .bool(x.floorA == x.floorB), n(x.distance2dM),
             n(x.distance3dM), .int(x.crossings.count), .int(x.slabsCrossed),
             .text(x.crossings.map { $0.wallId }.joined(separator: " ")),
             n(x.obstructionDb.ghz2_4, 1), n(x.obstructionDb.ghz5, 1), n(x.obstructionDb.ghz6, 1),
             n(x.estimatedPathLossDb.ghz2_4, 1), n(x.estimatedPathLossDb.ghz5, 1), n(x.estimatedPathLossDb.ghz6, 1)]
        }
        return Schedule(id: "ap_pairs", title: "AP-to-AP distances and walls between",
                        columns: ["ap_a", "ap_b", "same_floor", "distance_2d_m", "distance_3d_m", "walls_crossed", "slabs",
                                  "wall_ids", "wall_loss_2_4_db", "wall_loss_5_db", "wall_loss_6_db",
                                  "path_loss_2_4_db", "path_loss_5_db", "path_loss_6_db"],
                        rows: rows)
    }

    static func objects(_ p: SiteProject, _ floors: [Floor]) -> Schedule {
        var rows: [[Cell]] = []
        for f in floors {
            for o in f.obstacles {
                let c = polygonCentroid(o.outline)
                let dims = FloorMeasurements.minAreaRect(o.outline)
                rows.append([.text(f.name), .text(o.id), .text(o.category), .text(o.group.title),
                             .text(p.materials.material(o.materialId).name),
                             n(dims.length), n(dims.width), n(o.measuredHeightM ?? o.heightM), n(o.baseM), n(abs(polygonArea(o.outline))),
                             .text(o.shapeSource ?? "roomplan_box"),
                             n(p.materials.material(o.materialId).attenuationDb.ghz5, 1), .text(o.detectionConfidence),
                             n(c.x, 3), n(c.y, 3), .text(o.notes ?? "")])
            }
        }
        return Schedule(id: "objects", title: "Objects and obstacles",
                        columns: ["floor", "id", "category", "group", "material", "length_m", "width_m", "height_m", "base_m",
                                  "footprint_m2", "shape", "loss_5ghz_db", "scan_confidence", "x", "y", "notes"],
                        rows: rows)
    }

    static func devices(_ floors: [Floor]) -> Schedule {
        var rows: [[Cell]] = []
        for f in floors {
            for d in f.activeDevices {
                rows.append([.text(f.name), .text(d.id), .text(d.displayName), .text(d.category.title), .text(d.family.title),
                             .text(d.status.label), pct(d.confidence * 100), .text(d.sources.map { $0.label }.joined(separator: "; ")),
                             .text(d.vendor ?? ""), .text(d.model ?? ""), .text(d.mac ?? ""), .text(d.serial ?? ""),
                             n(d.position.x, 3), n(d.position.y, 3), n(d.heightM), .text(d.linkedAPId ?? ""), .text(d.linkedClosetId ?? ""),
                             n(d.category.typicalPoEW, 0), .text(d.isOnPlan ? "yes" : "no"), .text(d.photoFile ?? ""), .text(d.notes ?? "")])
            }
        }
        return Schedule(id: "devices", title: "IT and IoT devices",
                        columns: ["floor", "id", "name", "category", "family", "status", "confidence_pct", "found_by", "vendor", "model",
                                  "mac", "serial", "x", "y", "height_m", "access_point", "closet", "typical_poe_w", "on_plan", "photo", "notes"],
                        rows: rows)
    }

    static func dimensions(_ floors: [Floor]) -> Schedule {
        var rows: [[Cell]] = []
        for f in floors {
            for d in f.dimensions ?? [] {
                rows.append([.text(f.name), .text(d.id), .text(d.label), n(d.distance2dM, 3), n(d.distance3dM, 3),
                             n(d.heightA), n(d.heightB), .text(d.source), n(d.a.x, 3), n(d.a.y, 3), n(d.b.x, 3), n(d.b.y, 3)])
            }
        }
        return Schedule(id: "dimensions", title: "Measured dimensions",
                        columns: ["floor", "id", "label", "distance_2d_m", "distance_3d_m", "height_a_m", "height_b_m",
                                  "source", "xa", "ya", "xb", "yb"],
                        rows: rows)
    }

    static func materials(_ p: SiteProject) -> Schedule {
        let used = Set(p.floors.flatMap { $0.walls.map { $0.materialId } + $0.openings.map { $0.materialId } + $0.obstacles.map { $0.materialId } })
        let rows: [[Cell]] = p.materials.materials.filter { used.contains($0.id) }.map { m in
            [.text(m.id), .text(m.name), .text(m.categoryValue.label), .text(m.use.rawValue), n(m.attenuationDb.ghz2_4, 1),
             n(m.attenuationDb.ghz5, 1), n(m.attenuationDb.ghz6, 1), n(m.referenceThicknessM, 3),
             .bool(m.scalesWithThickness), .text(m.source)]
        }
        return Schedule(id: "materials", title: "Materials used",
                        columns: ["material_id", "name", "category", "use", "loss_2_4ghz_db", "loss_5ghz_db", "loss_6ghz_db",
                                  "reference_thickness_m", "scales_with_thickness", "source"],
                        rows: rows)
    }

    static func audit(_ p: SiteProject) -> Schedule {
        let iso = ISO8601DateFormatter()
        let floorNames = Dictionary(p.floors.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let rows: [[Cell]] = (p.audit ?? []).map { e in
            [.text(iso.string(from: e.at)), .text(e.user), .text(e.floorId.flatMap { floorNames[$0] } ?? ""),
             .text(e.objectType), .text(e.objectId), .text(e.action), .text(e.detail)]
        }
        return Schedule(id: "audit_log", title: "Audit log",
                        columns: ["time_utc", "user", "floor", "object_type", "object_id", "action", "detail"], rows: rows)
    }
}

// MARK: CSV

enum CSVExporter {
    /// RFC 4180 CSV with a UTF-8 BOM (so Excel opens accents correctly) and CRLF line ends.
    static func csv(_ s: Schedule) -> String {
        var out = "\u{FEFF}"
        out += s.columns.map(escape).joined(separator: ",") + "\r\n"
        for r in s.rows { out += r.map { escape($0.plain) }.joined(separator: ",") + "\r\n" }
        return out
    }

    static func escape(_ v: String) -> String {
        // Neutralise spreadsheet formulas in text fields (CSV injection).
        var v = v
        if let f = v.first, "=+-@".contains(f), Double(v) == nil { v = "'" + v }
        if v.contains(",") || v.contains("\"") || v.contains("\n") || v.contains("\r") {
            return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return v
    }
}
