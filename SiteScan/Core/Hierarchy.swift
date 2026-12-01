import Foundation

// Site > Building > Floor. A SiteProject is a site; its floors stay in one flat list
// (so every existing screen and exporter keeps working) and each floor points at its
// building through Floor.buildingId.

struct Building: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var address: String?
    var notes: String?
    var createdAt: Date
    /// An outdoor area (courtyard, car park) rather than a building. Phase 3 uses this.
    var isOutdoor: Bool?

    static func new(name: String) -> Building {
        Building(id: UUID().uuidString, name: name, address: nil, notes: nil, createdAt: Date(), isOutdoor: nil)
    }
}

enum SiteHierarchy {
    /// 1: Project > Floor (v0.1). 2: Site > Building > Floor with floor versions.
    static let currentSchema = 2
    static let defaultBuildingName = "Main building"

    /// Brings an older project up to the current layout. Returns true when anything changed.
    /// Every floor without a valid building goes into the first building, which is created
    /// from the old free-text `building` field when there is none.
    @discardableResult
    static func migrate(_ p: inout SiteProject) -> Bool {
        var changed = false
        var buildings = p.buildings ?? []
        if buildings.isEmpty {
            let name = p.building.trimmingCharacters(in: .whitespacesAndNewlines)
            var b = Building.new(name: name.isEmpty ? defaultBuildingName : name)
            b.address = p.address
            buildings = [b]
            changed = true
        }
        let ids = Set(buildings.map { $0.id })
        for i in p.floors.indices where p.floors[i].buildingId.map({ !ids.contains($0) }) ?? true {
            p.floors[i].buildingId = buildings[0].id
            changed = true
        }
        if p.buildings != buildings { p.buildings = buildings }
        if (p.schema ?? 1) < currentSchema { p.schema = currentSchema; changed = true }
        return changed
    }

    static func buildings(_ p: SiteProject) -> [Building] { p.buildings ?? [] }

    static func floors(_ p: SiteProject, building id: String) -> [Floor] {
        p.floors.filter { $0.buildingId == id }.sorted { $0.level > $1.level }
    }

    static func building(of floor: Floor, in p: SiteProject) -> Building? {
        p.buildings?.first { $0.id == floor.buildingId }
    }

    /// "Main building · Level 2" style label for lists that mix floors of several buildings.
    static func floorLabel(_ floor: Floor, in p: SiteProject) -> String {
        guard let b = building(of: floor, in: p), (p.buildings?.count ?? 0) > 1 else { return floor.name }
        return "\(b.name) · \(floor.name)"
    }

    /// Removes a building and all its floors. The last building can't be removed.
    @discardableResult
    static func removeBuilding(_ id: String, from p: inout SiteProject) -> Bool {
        guard var list = p.buildings, list.count > 1, list.contains(where: { $0.id == id }) else { return false }
        list.removeAll { $0.id == id }
        p.buildings = list
        p.floors.removeAll { $0.buildingId == id }
        return true
    }

    /// Copies a floor (a template for repeated floors in towers): same walls, rooms, openings and
    /// objects with new ids for the floor, no APs, no evidence and no version history.
    static func duplicateFloor(_ f: Floor, level: Int, elevationM: Double, name: String) -> Floor {
        var c = f
        c.id = UUID().uuidString
        c.name = name
        c.level = level
        c.elevationM = elevationM
        c.accessPoints = []
        c.evidence = nil
        c.scanFiles = []
        c.scanStats = nil
        c.coverage = nil
        c.versions = nil
        c.floorWorldY = nil
        c.scannedAt = nil
        c.notes = "Copied from \(f.name)"
        // Photos belong to the floor they were taken on.
        for i in c.walls.indices { c.walls[i].photoFiles = nil }
        for i in c.rooms.indices { c.rooms[i].photoFiles = nil }
        for i in c.openings.indices { c.openings[i].photoFiles = nil }
        for i in c.obstacles.indices { c.obstacles[i].photoFiles = nil }
        return c
    }
}
