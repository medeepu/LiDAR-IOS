import XCTest
@testable import SiteScanCore

/// The extended catalog, custom materials and library import / export.
final class MaterialLibraryTests: XCTestCase {

    func testCatalogIsLargeUniqueAndSane() {
        let lib = MaterialLibrary.defaults
        XCTAssertGreaterThanOrEqual(lib.materials.count, 250)
        XCTAssertEqual(Set(lib.materials.map(\.id)).count, lib.materials.count, "ids are unique")
        for m in lib.materials {
            XCTAssertTrue(MaterialLibraryIO.problems(m).isEmpty, "\(m.id): \(MaterialLibraryIO.problems(m))")
            XCTAssertNotNil(MaterialCategory(rawValue: m.category ?? ""), "\(m.id) has a known category")
            XCTAssertFalse(m.source.isEmpty)
        }
        // Every new category has entries, and the families the request named are there.
        for c in [MaterialCategory.industrial, .healthcare, .transport] {
            XCTAssertGreaterThanOrEqual(lib.materials.filter { $0.categoryValue == c }.count, 6, c.label)
        }
        for id in ["concrete_400", "concrete_reinforced_300", "glass_laminated_088", "glass_lowe_triple", "door_sectional",
                   "rack_liquids", "drywall_lead", "lift_car", "metal_steel_plate", "slab_raised_floor"] {
            XCTAssertTrue(lib.contains(id), id)
        }
    }

    func testThicknessVariantsIncreaseWithThickness() {
        let lib = MaterialLibrary.defaults
        let series = ["concrete_050", "concrete_100", "concrete_150", "concrete", "concrete_250", "concrete_300", "concrete_400", "concrete_500", "concrete_600"]
        let db = series.map { lib.material($0).attenuationDb.ghz5 }
        XCTAssertEqual(db, db.sorted(), "loss grows with thickness: \(db)")
        // Liquids in racking cost far more than empty racking; metal is flat across bands.
        XCTAssertGreaterThan(lib.material("rack_liquids").attenuationDb.ghz5, 3 * lib.material("rack_empty").attenuationDb.ghz5)
        let steel = lib.material("metal_steel_plate").attenuationDb
        XCTAssertEqual(steel.ghz2_4, steel.ghz6)
    }

    func testOldProjectGainsNewMaterialsKeepingEdits() {
        var lib = MaterialLibrary(materials: Array(MaterialLibrary.defaults.materials.prefix(20)))
        lib.materials[3].attenuationDb = BandValues(1, 2, 3)
        let edited = lib.materials[3]
        lib.mergeMissingDefaults()
        XCTAssertEqual(lib.materials.count, MaterialLibrary.defaults.materials.count)
        XCTAssertEqual(lib.material(edited.id).attenuationDb, edited.attenuationDb)
    }

    func testJSONRoundTripAndMergePlan() throws {
        var mine = MaterialLibrary.defaults
        var custom = mine.material("drywall")
        custom.id = "acme_partition"; custom.name = "ACME acoustic partition"; custom.custom = true
        custom.attenuationDb = BandValues(4, 6.5, 7)
        var changed = mine.material("concrete")
        changed.attenuationDb = BandValues(12, 18, 21)    // site calibration
        let data = try MaterialLibraryIO.json([custom, changed, mine.material("brick")], name: "ACME")
        let back = try MaterialLibraryIO.materials(from: data)
        XCTAssertEqual(back, [custom, changed, mine.material("brick")])

        let plan = MaterialLibraryIO.plan(back, into: mine)
        XCTAssertEqual(plan.added.map(\.id), ["acme_partition"])
        XCTAssertEqual(plan.changed.map(\.id), ["concrete"])
        XCTAssertEqual(plan.unchanged, 1)

        var keep = mine
        MaterialLibraryIO.apply(plan, to: &keep, replaceChanged: false)
        XCTAssertEqual(keep.material("concrete").attenuationDb.ghz5, 15)
        XCTAssertTrue(keep.contains("acme_partition"))
        MaterialLibraryIO.apply(plan, to: &mine, replaceChanged: true)
        XCTAssertEqual(mine.material("concrete").attenuationDb.ghz5, 18)
        XCTAssertEqual(mine.material("acme_partition").custom, true)
    }

    func testCSVRoundTripWithQuotesAndPartialColumns() throws {
        var m = MaterialLibrary.defaults.material("glass_double")
        m.id = "lab_glass"; m.name = "Lab glass, \"type B\", 24 mm"; m.custom = true; m.source = "Calibration walk, 3 Dec"
        let csv = MaterialLibraryIO.csv([m])
        let back = try MaterialLibraryIO.materials(from: Data(csv.utf8))
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back[0].name, m.name)
        XCTAssertEqual(back[0].attenuationDb, m.attenuationDb)
        XCTAssertEqual(back[0].use, m.use)
        XCTAssertEqual(back[0].custom, true)

        // A spreadsheet with only the required columns: existing ids keep their other fields.
        let sheet = "id,name,db_2_4ghz,db_5ghz,db_6ghz\r\nconcrete,Concrete (site),11,17,20\r\nnew_wall,New wall,3,4,5\r\n"
        let rows = try MaterialLibraryIO.materials(fromCSV: sheet)
        XCTAssertEqual(rows.map(\.id), ["concrete", "new_wall"])
        XCTAssertEqual(rows[0].typicalThicknessM, MaterialLibrary.defaults.material("concrete").typicalThicknessM)
        XCTAssertEqual(rows[0].custom, nil)
        XCTAssertEqual(rows[1].custom, true)
        XCTAssertEqual(rows[1].attenuationDb, BandValues(3, 4, 5))
    }

    func testBadFilesAreRejectedClearly() {
        XCTAssertThrowsError(try MaterialLibraryIO.materials(from: Data("{\"hello\": 1}".utf8))) {
            XCTAssertEqual($0 as? MaterialLibraryIO.IOError, .notALibrary)
        }
        XCTAssertThrowsError(try MaterialLibraryIO.materials(fromCSV: "id,name,db_5ghz\nx,y,3\n")) {
            XCTAssertEqual($0 as? MaterialLibraryIO.IOError, .csvHeader("db_2_4ghz"))
        }
        XCTAssertThrowsError(try MaterialLibraryIO.materials(fromCSV: "id,name,db_2_4ghz,db_5ghz,db_6ghz\nx,y,3,abc,4\n")) {
            XCTAssertEqual($0 as? MaterialLibraryIO.IOError, .csvRow(2, "\"abc\" in db_5ghz is not a number"))
        }
        var odd = MaterialLibrary.defaults.material("drywall"); odd.attenuationDb = BandValues(-1, 3, 400); odd.colorHex = "red"
        XCTAssertEqual(MaterialLibraryIO.problems(odd).count, 3)
    }

    func testOldProjectJSONWithoutCustomFieldStillDecodes() throws {
        let m = MaterialLibrary.defaults.material("brick")
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as! [String: Any]
        obj["custom"] = nil
        let back = try JSONDecoder().decode(Material.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertNil(back.custom)
        XCTAssertEqual(back.id, "brick")
    }
}
