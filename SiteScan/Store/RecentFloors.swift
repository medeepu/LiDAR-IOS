import Foundation
import SwiftUI

/// The floors opened most recently, for Home. Kept in UserDefaults on this phone only.
final class RecentFloors: ObservableObject {
    static let shared = RecentFloors()

    struct Entry: Codable, Hashable, Identifiable {
        var projectId: String
        var floorId: String
        var openedAt: Date
        var id: String { "\(projectId)/\(floorId)" }
    }

    private static let key = "recentFloors.v1"
    private static let limit = 12

    @Published private(set) var entries: [Entry] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = saved
        }
    }

    func touch(projectId: String, floorId: String) {
        var list = entries.filter { !($0.projectId == projectId && $0.floorId == floorId) }
        list.insert(Entry(projectId: projectId, floorId: floorId, openedAt: Date()), at: 0)
        entries = Array(list.prefix(Self.limit))
        persist()
    }

    func forget(projectId: String, floorId: String? = nil) {
        entries.removeAll { $0.projectId == projectId && (floorId == nil || $0.floorId == floorId) }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
