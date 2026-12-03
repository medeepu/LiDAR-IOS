import Foundation

// How plans are shown: the 2D plan, the 3D model built from the plan, or the raw LiDAR mesh,
// and which layers each view shows. Settings holds the defaults; each viewer can change them
// for the moment or save its choice as the new default.

enum PlanViewMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case plan2D = "2d", model3D = "3d", scanMesh = "mesh"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .plan2D: return "2D plan"
        case .model3D: return "3D model"
        case .scanMesh: return "Real scan (LiDAR mesh)"
        }
    }
    var short: String {
        switch self {
        case .plan2D: return "2D"
        case .model3D: return "3D"
        case .scanMesh: return "Real scan"
        }
    }
    var symbol: String {
        switch self {
        case .plan2D: return "square.grid.2x2"
        case .model3D: return "cube"
        case .scanMesh: return "cube.transparent"
        }
    }
}

enum ViewLayer: String, Codable, CaseIterable, Identifiable, Hashable {
    case walls, openings, rooms, objects, aps, plannedAPs = "planned_aps", devices, unconfirmedDevices = "unconfirmed_devices"
    case dimensions, labels, grid, coverage, rings, orientation, infrastructure, trays, zones, ghostFloors = "ghost_floors", legend
    // 3D only
    case slabs, allFloors = "all_floors", cutaway

    var id: String { rawValue }

    var title: String {
        switch self {
        case .walls: return "Walls"
        case .openings: return "Doors & windows"
        case .rooms: return "Rooms"
        case .objects: return "Objects"
        case .aps: return "Access points"
        case .plannedAPs: return "Planned APs"
        case .devices: return "IT & IoT devices"
        case .unconfirmedDevices: return "Devices not yet reviewed"
        case .dimensions: return "Dimensions"
        case .labels: return "Labels"
        case .grid: return "Grid"
        case .coverage: return "Scan coverage"
        case .rings: return "AP range rings"
        case .orientation: return "AP facing"
        case .infrastructure: return "Closets and cables"
        case .trays: return "Cable trays"
        case .zones: return "No-AP and mounting zones"
        case .ghostFloors: return "Floors above and below"
        case .legend: return "Material legend"
        case .slabs: return "Floor slabs"
        case .allFloors: return "All floors stacked"
        case .cutaway: return "Cut walls at 1.2 m"
        }
    }

    var in2D: Bool {
        switch self {
        case .slabs, .allFloors, .cutaway: return false
        default: return true
        }
    }

    var in3D: Bool {
        switch self {
        case .walls, .openings, .objects, .aps, .plannedAPs, .devices, .unconfirmedDevices, .slabs, .allFloors, .cutaway: return true
        default: return false
        }
    }

    static var layers2D: [ViewLayer] { allCases.filter { $0.in2D } }
    static var layers3D: [ViewLayer] { allCases.filter { $0.in3D } }
}

struct ViewPrefs: Codable, Hashable {
    var defaultMode: PlanViewMode = .plan2D
    var plan: Set<ViewLayer> = ViewPrefs.defaultPlan
    var model: Set<ViewLayer> = ViewPrefs.defaultModel
    var hiddenGroups: Set<ObjectGroup> = []
    var hiddenDeviceFamilies: Set<DeviceFamily> = []

    static let defaultPlan: Set<ViewLayer> = [.walls, .openings, .rooms, .objects, .aps, .plannedAPs, .devices, .unconfirmedDevices,
                                              .dimensions, .labels, .grid, .orientation, .infrastructure, .trays, .zones]
    static let defaultModel: Set<ViewLayer> = [.walls, .openings, .objects, .aps, .plannedAPs, .devices, .unconfirmedDevices, .slabs]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ViewPrefs()
        defaultMode = (try? c.decode(PlanViewMode.self, forKey: .defaultMode)) ?? d.defaultMode
        plan = (try? c.decode(Set<ViewLayer>.self, forKey: .plan)) ?? d.plan
        model = (try? c.decode(Set<ViewLayer>.self, forKey: .model)) ?? d.model
        hiddenGroups = (try? c.decode(Set<ObjectGroup>.self, forKey: .hiddenGroups)) ?? d.hiddenGroups
        hiddenDeviceFamilies = (try? c.decode(Set<DeviceFamily>.self, forKey: .hiddenDeviceFamilies)) ?? d.hiddenDeviceFamilies
    }

    /// Options for the 3D model from the 3D layer set.
    func meshOptions(floorId: String?) -> Mesh3D.Options {
        var o = Mesh3D.Options()
        o.includeWalls = model.contains(.walls)
        o.includeOpenings = model.contains(.openings)
        o.includeObjects = model.contains(.objects)
        o.includeAPs = model.contains(.aps)
        o.includePlannedAPs = model.contains(.plannedAPs)
        o.includeDevices = model.contains(.devices)
        o.includeUnconfirmedDevices = model.contains(.unconfirmedDevices)
        o.includeSlabs = model.contains(.slabs)
        o.hiddenGroups = hiddenGroups
        o.hiddenDeviceFamilies = hiddenDeviceFamilies
        o.wallCutM = model.contains(.cutaway) ? 1.2 : nil
        if let floorId, !model.contains(.allFloors) { o.floorIds = [floorId] }
        return o
    }
}

/// When device detection runs.
enum DetectionMode: String, Codable, CaseIterable, Identifiable {
    /// Nothing is detected.
    case off
    /// After the scan only, from RoomPlan's objects and the LiDAR mesh. No extra camera work.
    case afterScan = "after_scan"
    /// Also reads labels, QR codes and (with a model) devices from the camera during the scan,
    /// paced by the phone's heat.
    case live
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Off"
        case .afterScan: return "After the scan (no extra camera work)"
        case .live: return "During the scan, paced by heat"
        }
    }
}
