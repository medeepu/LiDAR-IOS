import Foundation

// A site backup is one .sitescan file: a ZIP (stored, as ZipWriter writes) holding
//   manifest.json                 BackupManifest
//   project.json                  the SiteProject
//   assets/…                      photos, meshes, raw RoomPlan files, blueprints
//   versions/<floorId>/v<n>.json  floor version snapshots
// BackupZipReader reads archives written by ZipWriter (and any other stored-only ZIP).

struct BackupManifest: Codable, Hashable {
    static let formatName = "sitescan-backup"
    static let currentVersion = 1
    static let fileExtension = "sitescan"

    var format: String = BackupManifest.formatName
    var version: Int = BackupManifest.currentVersion
    var siteId: String
    var siteName: String
    var createdAt: Date
    var createdBy: String
    var appVersion: String
    var floors: Int
    var versions: Int
    var files: Int
}

enum BackupZipError: Error, LocalizedError {
    case notAZip, unsupportedCompression(String), corrupt(String), crcMismatch(String)
    var errorDescription: String? {
        switch self {
        case .notAZip: return "This file is not a SiteScan backup (not a ZIP archive)."
        case .unsupportedCompression(let p): return "\(p) is compressed in a way SiteScan can't read. Restore only files made by SiteScan."
        case .corrupt(let p): return "The backup is damaged near \(p)."
        case .crcMismatch(let p): return "\(p) failed its checksum. The backup may be incomplete."
        }
    }
}

struct BackupZipReader {
    struct Entry: Hashable {
        var path: String
        var method: UInt16
        var crc: UInt32
        var size: Int
        var localHeaderOffset: Int
    }

    let data: Data
    private(set) var entries: [Entry] = []

    init(data: Data) throws {
        self.data = data
        entries = try Self.readCentralDirectory(data)
    }

    var paths: [String] { entries.map { $0.path } }

    func contains(_ path: String) -> Bool { entries.contains { $0.path == path } }

    /// The file's bytes, CRC-checked.
    func read(_ path: String) throws -> Data {
        guard let e = entries.first(where: { $0.path == path }) else { throw BackupZipError.corrupt(path) }
        return try read(e)
    }

    func read(_ e: Entry) throws -> Data {
        guard e.method == 0 else { throw BackupZipError.unsupportedCompression(e.path) }
        let o = e.localHeaderOffset
        guard o + 30 <= data.count, Self.u32(data, o) == 0x04034b50 else { throw BackupZipError.corrupt(e.path) }
        let nameLen = Int(Self.u16(data, o + 26)), extraLen = Int(Self.u16(data, o + 28))
        let start = o + 30 + nameLen + extraLen
        guard start + e.size <= data.count else { throw BackupZipError.corrupt(e.path) }
        let bytes = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + e.size))
        guard CRC32.checksum(bytes) == e.crc else { throw BackupZipError.crcMismatch(e.path) }
        return bytes
    }

    private static func readCentralDirectory(_ d: Data) throws -> [Entry] {
        guard d.count >= 22 else { throw BackupZipError.notAZip }
        // End of central directory: search back over a possible comment (max 64 KB).
        var eocd = -1
        var i = d.count - 22
        let lowest = max(0, d.count - 22 - 65_535)
        while i >= lowest {
            if u32(d, i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw BackupZipError.notAZip }
        let count = Int(u16(d, eocd + 10))
        var p = Int(u32(d, eocd + 16))
        var out: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= d.count, u32(d, p) == 0x02014b50 else { throw BackupZipError.corrupt("entry \(out.count + 1)") }
            let method = u16(d, p + 10)
            let crc = u32(d, p + 16)
            let size = Int(u32(d, p + 24))
            let nameLen = Int(u16(d, p + 28)), extraLen = Int(u16(d, p + 30)), commentLen = Int(u16(d, p + 32))
            let offset = Int(u32(d, p + 42))
            guard p + 46 + nameLen <= d.count else { throw BackupZipError.corrupt("entry \(out.count + 1)") }
            let nameData = d.subdata(in: (d.startIndex + p + 46)..<(d.startIndex + p + 46 + nameLen))
            let name = String(decoding: nameData, as: UTF8.self)
            if !name.hasSuffix("/") {
                out.append(Entry(path: name, method: method, crc: crc, size: size, localHeaderOffset: offset))
            }
            p += 46 + nameLen + extraLen + commentLen
        }
        return out
    }

    private static func u16(_ d: Data, _ o: Int) -> UInt16 {
        UInt16(d[d.startIndex + o]) | UInt16(d[d.startIndex + o + 1]) << 8
    }

    private static func u32(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[d.startIndex + o]) | UInt32(d[d.startIndex + o + 1]) << 8
            | UInt32(d[d.startIndex + o + 2]) << 16 | UInt32(d[d.startIndex + o + 3]) << 24
    }
}

enum BackupPaths {
    /// Rejects absolute paths and ".." so a crafted archive can't write outside the site folder.
    static func isSafe(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.split(separator: "/").contains("..") && !path.contains("\\")
    }

    static func snapshotPath(floorId: String, number: Int) -> String { "versions/\(floorId)/v\(number).json" }

    /// "Acme HQ 2026-12-01 0930.sitescan"
    static func fileName(siteName: String, date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmm"
        let safe = siteName.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return "\(safe.isEmpty ? "Site" : safe) \(f.string(from: date)).\(BackupManifest.fileExtension)"
    }
}
