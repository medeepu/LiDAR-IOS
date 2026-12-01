import Foundation

/// Material libraries as files, so an organisation can keep one calibrated library and load it
/// into every project. JSON keeps everything (sources, ITU class, measurements); CSV is for
/// editing in a spreadsheet. Importing shows what would be added and changed before applying.
enum MaterialLibraryIO {
    static let format = "sitescan.materials"
    static let version = 1

    struct File: Codable {
        var format: String = MaterialLibraryIO.format
        var version: Int = MaterialLibraryIO.version
        var name: String?
        var exportedAt: Date?
        var materials: [Material]
    }

    enum IOError: LocalizedError, Equatable {
        case notALibrary
        case newerVersion(Int)
        case csvHeader(String)
        case csvRow(Int, String)
        case empty

        var errorDescription: String? {
            switch self {
            case .notALibrary: return "This file isn't a SiteScan material library (JSON) or a material CSV."
            case .newerVersion(let v): return "This library was saved by a newer version of SiteScan (format \(v))."
            case .csvHeader(let col): return "The CSV is missing the \"\(col)\" column."
            case .csvRow(let n, let why): return "CSV row \(n): \(why)"
            case .empty: return "The file has no materials."
            }
        }
    }

    // MARK: JSON

    static func json(_ materials: [Material], name: String?, at date: Date = Date()) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(File(name: name, exportedAt: date, materials: materials))
    }

    /// Reads a library file, a bare array of materials, or a whole SiteScan project's "materials".
    static func materials(fromJSON data: Data) throws -> [Material] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let f = try? dec.decode(File.self, from: data) {
            guard f.format == format else { throw IOError.notALibrary }
            guard f.version <= version else { throw IOError.newerVersion(f.version) }
            guard !f.materials.isEmpty else { throw IOError.empty }
            return f.materials
        }
        if let list = try? dec.decode([Material].self, from: data) {
            guard !list.isEmpty else { throw IOError.empty }
            return list
        }
        struct Wrapped: Decodable { var materials: MaterialLibrary }
        if let w = try? dec.decode(Wrapped.self, from: data), !w.materials.materials.isEmpty {
            return w.materials.materials
        }
        throw IOError.notALibrary
    }

    // MARK: CSV

    static let csvColumns = ["id", "name", "use", "category", "db_2_4ghz", "db_5ghz", "db_6ghz",
                             "reference_thickness_m", "typical_thickness_m", "scales_with_thickness",
                             "color", "itu_class", "source", "custom"]

    static func csv(_ materials: [Material]) -> String {
        var rows = [csvColumns.joined(separator: ",")]
        for m in materials {
            let a = m.attenuationDb
            let cells: [String] = [m.id, m.name, m.use.rawValue, m.category ?? "", num(a.ghz2_4), num(a.ghz5), num(a.ghz6),
                                   num(m.referenceThicknessM, 3), num(m.typicalThicknessM, 3), m.scalesWithThickness ? "yes" : "no",
                                   m.colorHex, m.ituClass?.rawValue ?? "", m.source, (m.custom ?? false) ? "yes" : "no"]
            rows.append(cells.map(quote).joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// Reads a CSV with at least id, name and the three dB columns. Other columns are optional;
    /// missing values fall back to `base` (the existing material with that id) or sensible defaults.
    static func materials(fromCSV text: String, base: MaterialLibrary = .defaults) throws -> [Material] {
        let table = parseCSV(text).filter { !$0.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard let header = table.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) else { throw IOError.empty }
        func col(_ n: String) -> Int? { header.firstIndex(of: n) }
        for req in ["id", "name", "db_2_4ghz", "db_5ghz", "db_6ghz"] where col(req) == nil { throw IOError.csvHeader(req) }
        var out: [Material] = []
        for (i, row) in table.dropFirst().enumerated() {
            let line = i + 2
            func cell(_ n: String) -> String? {
                guard let c = col(n), c < row.count else { return nil }
                let v = row[c].trimmingCharacters(in: .whitespaces)
                return v.isEmpty ? nil : v
            }
            func dbl(_ n: String) throws -> Double? {
                guard let v = cell(n) else { return nil }
                guard let d = Double(v.replacingOccurrences(of: ",", with: ".")) else { throw IOError.csvRow(line, "\"\(v)\" in \(n) is not a number") }
                return d
            }
            guard let id = cell("id") else { throw IOError.csvRow(line, "no id") }
            let existing = base.contains(id) ? base.material(id) : nil
            guard let name = cell("name") ?? existing?.name else { throw IOError.csvRow(line, "no name") }
            guard let b24 = try dbl("db_2_4ghz"), let b5 = try dbl("db_5ghz"), let b6 = try dbl("db_6ghz") else {
                throw IOError.csvRow(line, "needs all three dB values")
            }
            let use = cell("use").flatMap(MaterialUse.init(rawValue:)) ?? existing?.use ?? .wall
            let ref = try dbl("reference_thickness_m") ?? existing?.referenceThicknessM ?? 0.1
            var m = Material(id: id, name: name, use: use, attenuationDb: BandValues(b24, b5, b6),
                             referenceThicknessM: ref, typicalThicknessM: try dbl("typical_thickness_m") ?? existing?.typicalThicknessM ?? ref,
                             scalesWithThickness: cell("scales_with_thickness").map { ["yes", "true", "1", "y"].contains($0.lowercased()) }
                                ?? existing?.scalesWithThickness ?? false,
                             colorHex: cell("color") ?? existing?.colorHex ?? "#B07CF0",
                             source: cell("source") ?? existing?.source ?? "Imported from CSV",
                             category: cell("category") ?? existing?.category ?? MaterialCategory.other.rawValue,
                             ituClass: cell("itu_class").flatMap(ITUMaterialClass.init(rawValue:)) ?? existing?.ituClass,
                             references: existing?.references ?? ["Surveyor"], measuredNote: existing?.measuredNote)
            m.custom = cell("custom").map { ["yes", "true", "1", "y"].contains($0.lowercased()) } ?? (existing == nil ? true : existing?.custom)
            out.append(m)
        }
        guard !out.isEmpty else { throw IOError.empty }
        return out
    }

    /// Reads JSON or CSV, whichever the data is.
    static func materials(from data: Data, base: MaterialLibrary = .defaults) throws -> [Material] {
        let head = data.prefix(64).drop { [0x20, 0x0A, 0x0D, 0x09, 0xEF, 0xBB, 0xBF].contains($0) }
        if let first = head.first, first == UInt8(ascii: "{") || first == UInt8(ascii: "[") {
            return try materials(fromJSON: data)
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw IOError.notALibrary }
        return try materials(fromCSV: text, base: base)
    }

    // MARK: Merge

    struct Plan: Equatable {
        var added: [Material] = []
        /// Incoming materials whose id exists but whose values differ.
        var changed: [Material] = []
        var unchanged = 0
        var problems: [String] = []
        var isEmpty: Bool { added.isEmpty && changed.isEmpty }
    }

    static func plan(_ incoming: [Material], into lib: MaterialLibrary) -> Plan {
        var p = Plan()
        var seen = Set<String>()
        for m in incoming {
            guard seen.insert(m.id).inserted else { p.problems.append("\(m.id): listed twice, the first one is used"); continue }
            p.problems += problems(m)
            if lib.contains(m.id) {
                if lib.material(m.id) == m { p.unchanged += 1 } else { p.changed.append(m) }
            } else {
                p.added.append(m)
            }
        }
        return p
    }

    /// Adds new materials and, if `replaceChanged`, overwrites existing ones with the imported values.
    static func apply(_ p: Plan, to lib: inout MaterialLibrary, replaceChanged: Bool) {
        for m in p.added { lib.upsert(m) }
        if replaceChanged { for m in p.changed { lib.upsert(m) } }
    }

    /// Values that are probably mistakes (still imported; shown to the surveyor).
    static func problems(_ m: Material) -> [String] {
        var out: [String] = []
        if m.name.trimmingCharacters(in: .whitespaces).isEmpty { out.append("\(m.id): no name") }
        for b in WiFiBand.allCases where m.attenuationDb[b] < 0 || m.attenuationDb[b] > 100 {
            out.append("\(m.id): \(b.label) loss \(num(m.attenuationDb[b])) dB is outside 0 to 100")
        }
        if m.typicalThicknessM < 0 || m.typicalThicknessM > 5 { out.append("\(m.id): thickness \(num(m.typicalThicknessM, 3)) m looks wrong") }
        if !isHex(m.colorHex) { out.append("\(m.id): colour \(m.colorHex) is not #RRGGBB") }
        return out
    }

    // MARK: Helpers

    static func isHex(_ s: String) -> Bool {
        s.count == 7 && s.hasPrefix("#") && s.dropFirst().allSatisfy { $0.isHexDigit }
    }

    private static func num(_ v: Double, _ places: Int = 1) -> String {
        let r = v.rounded(toPlaces: places)
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    private static func quote(_ s: String) -> String {
        s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    /// RFC 4180-style parsing: quoted fields, doubled quotes, commas and newlines inside quotes.
    static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var it = text.makeIterator()
        var pending: Character? = nil
        while let c = pending ?? it.next() {
            pending = nil
            if quoted {
                if c == "\"" {
                    if let n = it.next() {
                        if n == "\"" { field.append("\"") } else { quoted = false; pending = n }
                    } else { quoted = false }
                } else { field.append(c) }
            } else {
                switch c {
                case "\"": quoted = true
                case ",": row.append(field); field = ""
                case "\n", "\r\n": row.append(field); rows.append(row); row = []; field = ""
                case "\r": break
                default: field.append(c)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
}
