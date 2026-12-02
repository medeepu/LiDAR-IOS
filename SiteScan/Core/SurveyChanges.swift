import Foundation

// "Changed since last survey": what is new, gone, moved or different on a floor compared with
// the survey before the latest one. A survey is a scan version (a full scan or a room patch).
// Uses the version diff (PlanDiffer), which matches re-scanned objects by position, so it is
// reliable once re-scans share the floor's coordinates.
//
// Cost: one plan diff per floor, when the floor page shows it (cached per version) or at export.

/// The earlier survey a floor is compared with: its version and its plan.
struct SurveyBaseline {
    var version: ScanVersion
    var floor: Floor
}

enum SurveyChanges {
    /// The scan version before the newest one, or nil when the floor has been surveyed once.
    static func baselineVersion(_ f: Floor) -> ScanVersion? {
        let scans = (f.versions ?? []).filter { $0.kind == .scan }.sorted { $0.number < $1.number }
        guard scans.count >= 2 else { return nil }
        return scans[scans.count - 2]
    }

    /// The newest scan version.
    static func latestSurvey(_ f: Floor) -> ScanVersion? {
        (f.versions ?? []).filter { $0.kind == .scan }.max { $0.number < $1.number }
    }

    struct KindCount: Hashable {
        var kind: DiffObjectKind
        var added = 0, removed = 0, moved = 0, changed = 0
    }

    /// Counts per kind of object, for kinds with any change.
    static func byKind(_ d: PlanDiff) -> [KindCount] {
        DiffObjectKind.allCases.compactMap { k in
            let c = KindCount(kind: k, added: d.count(.added, k), removed: d.count(.removed, k),
                              moved: d.count(.moved, k), changed: d.count(.changed, k))
            return c.added + c.removed + c.moved + c.changed > 0 ? c : nil
        }
    }

    /// Most items listed in the export (the counts are always complete).
    static let maxExportItems = 500
}
