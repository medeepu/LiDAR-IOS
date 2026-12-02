import XCTest
@testable import SiteScanCore

final class DeviceCatalogTests: XCTestCase {
    func testStarterIdsAreUniqueAndCoverAppliances() {
        let ids = DeviceCatalog.starter.map { $0.id }
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(DeviceCatalog.starter.contains { $0.category == .microwave && $0.affectsRF })
        XCTAssertTrue(DeviceCatalog.starter.contains { $0.category == .refrigerator })
        XCTAssertTrue(DeviceCatalog.starter.allSatisfy { $0.source == "starter" })
    }

    func testRoundTripAndTolerantDecode() throws {
        let data = try DeviceCatalog.encode(Array(DeviceCatalog.starter.prefix(3)))
        XCTAssertEqual(try DeviceCatalog.decode(data), Array(DeviceCatalog.starter.prefix(3)))
        // A bare array with only an id and a type.
        let bare = try DeviceCatalog.decode(Data(#"[{"id":"x","category":"microwave"}]"#.utf8))
        XCTAssertEqual(bare.first?.category, .microwave)
        XCTAssertEqual(bare.first?.mounting, .wall)
        XCTAssertEqual(bare.first?.title, "Microwave oven")
    }

    func testMergeCountsAndSearch() {
        var changed = DeviceCatalog.starter[0]
        changed.notes = "edited"
        let added = DeviceCatalog.blank(.camera, at: Date(timeIntervalSince1970: 1))
        let (list, r) = DeviceCatalog.merge([changed, added, DeviceCatalog.starter[1]], into: DeviceCatalog.starter)
        XCTAssertEqual(r.added, 1)
        XCTAssertEqual(r.updated, 1)
        XCTAssertEqual(r.unchanged, 1)
        XCTAssertEqual(list.count, DeviceCatalog.starter.count + 1)
        XCTAssertTrue(DeviceCatalog.search(list, text: "", family: .appliances).allSatisfy { $0.family == .appliances })
        XCTAssertTrue(DeviceCatalog.search(list, text: "", family: nil, rfOnly: true).allSatisfy { $0.affectsRF })
    }

    func testOldDevicesDecodeWithoutCatalogLink() throws {
        let json = #"{"id":"d1","category":"camera","confidence":0.5,"sources":["manual"],"status":"suggested","position":[1,2],"heightM":2.5}"#
        let d = try JSONDecoder().decode(DetectedDevice.self, from: Data(json.utf8))
        XCTAssertNil(d.catalogModelId)
    }
}
