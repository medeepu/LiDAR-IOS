import Foundation

// Minimal ZIP writer (stored, no compression) with CRC-32. Used for XLSX
// workbooks, USDZ packages and the export bundle, so no third-party zip library
// is needed. Supports aligning file data to N bytes (USDZ requires 64).

struct ZipWriter {
    private(set) var data = Data()
    private var central = Data()
    private var count: UInt16 = 0
    /// Fixed DOS timestamp (1 Jan 2026 00:00) so output is reproducible.
    private let dosTime: UInt16 = 0
    private let dosDate: UInt16 = UInt16((2026 - 1980) << 9 | 1 << 5 | 1)

    var alignment: Int = 1

    init(alignment: Int = 1) { self.alignment = max(1, alignment) }

    mutating func add(_ path: String, _ content: Data) {
        let name = Data(path.utf8)
        let crc = CRC32.checksum(content)
        let offset = UInt32(data.count)

        // Pad the local header's extra field so file data starts on an aligned offset.
        let headerLen = 30 + name.count
        var extra = Data()
        if alignment > 1 {
            var pad = (alignment - (data.count + headerLen) % alignment) % alignment
            if pad > 0 && pad < 4 { pad += alignment }       // an extra field needs at least 4 bytes
            if pad > 0 {
                extra.appendLE(UInt16(0x1986))                // private padding id (as used by USDZ tools)
                extra.appendLE(UInt16(pad - 4))
                extra.append(Data(repeating: 0, count: pad - 4))
            }
        }

        var local = Data()
        local.appendLE(UInt32(0x04034b50))
        local.appendLE(UInt16(20))            // version needed
        local.appendLE(UInt16(0x0800))        // flags: UTF-8 names
        local.appendLE(UInt16(0))             // method: stored
        local.appendLE(dosTime)
        local.appendLE(dosDate)
        local.appendLE(crc)
        local.appendLE(UInt32(content.count))
        local.appendLE(UInt32(content.count))
        local.appendLE(UInt16(name.count))
        local.appendLE(UInt16(extra.count))
        local.append(name)
        local.append(extra)
        data.append(local)
        data.append(content)

        var c = Data()
        c.appendLE(UInt32(0x02014b50))
        c.appendLE(UInt16(0x031E))            // made by: Unix, spec 3.0
        c.appendLE(UInt16(20))
        c.appendLE(UInt16(0x0800))
        c.appendLE(UInt16(0))
        c.appendLE(dosTime)
        c.appendLE(dosDate)
        c.appendLE(crc)
        c.appendLE(UInt32(content.count))
        c.appendLE(UInt32(content.count))
        c.appendLE(UInt16(name.count))
        c.appendLE(UInt16(0))                 // extra
        c.appendLE(UInt16(0))                 // comment
        c.appendLE(UInt16(0))                 // disk
        c.appendLE(UInt16(0))                 // internal attrs
        c.appendLE(UInt32(0o100644) << 16)    // external attrs: regular file rw-r--r--
        c.appendLE(offset)
        c.append(name)
        central.append(c)
        count += 1
    }

    mutating func add(_ path: String, _ text: String) { add(path, Data(text.utf8)) }

    /// Finishes the archive and returns its bytes.
    func finish() -> Data {
        var out = data
        let cdOffset = UInt32(out.count)
        out.append(central)
        out.appendLE(UInt32(0x06054b50))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(count)
        out.appendLE(count)
        out.appendLE(UInt32(central.count))
        out.appendLE(cdOffset)
        out.appendLE(UInt16(0))
        return out
    }

    /// Zips a folder recursively (paths relative to the folder, sorted).
    static func zip(folder: URL) throws -> Data {
        let fm = FileManager.default
        var zip = ZipWriter()
        let base = folder.standardizedFileURL.path
        guard let e = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return zip.finish() }
        var files: [(String, URL)] = []
        for case let url as URL in e {
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isFile else { continue }
            var rel = url.standardizedFileURL.path
            if rel.hasPrefix(base) { rel.removeFirst(base.count) }
            while rel.hasPrefix("/") { rel.removeFirst() }
            files.append((rel, url))
        }
        for (rel, url) in files.sorted(by: { $0.0 < $1.0 }) {
            zip.add(rel, try Data(contentsOf: url))
        }
        return zip.finish()
    }
}

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            for b in buf { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFFFFFF
    }
}

extension Data {
    mutating func appendLE(_ v: UInt16) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
    mutating func appendLE(_ v: UInt32) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
}
