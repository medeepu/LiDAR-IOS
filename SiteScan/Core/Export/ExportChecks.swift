import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

// Format checks shared by the in-app export validator and the unit tests.

/// Checks that every #ref in a STEP file is defined.
enum IFCRefCheck {
    static func unresolved(_ text: String) -> Set<Int> {
        var defined = Set<Int>(), used = Set<Int>()
        for line in text.split(separator: "\n") where line.hasPrefix("#") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if let id = Int(parts[0].dropFirst()) { defined.insert(id) }
            guard parts.count == 2 else { continue }
            var inString = false
            var num = ""
            var reading = false
            for ch in parts[1] {
                if ch == "'" { inString.toggle(); continue }
                if inString { continue }
                if reading {
                    if ch.isNumber { num.append(ch); continue }
                    if let n = Int(num) { used.insert(n) }
                    reading = false; num = ""
                }
                if ch == "#" { reading = true }
            }
            if reading, let n = Int(num) { used.insert(n) }
        }
        return used.subtracting(defined)
    }
}

/// Lists entry names in a ZIP's central directory (enough to sanity-check XLSX/USDZ).
enum ZipReader {
    static func entryNames(_ data: Data) -> [String] {
        let b = [UInt8](data)
        guard b.count >= 22 else { return [] }
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        var eocd = -1
        var i = b.count - 22
        while i >= max(0, b.count - 65_557) {
            if b[i] == 0x50 && b[i + 1] == 0x4b && b[i + 2] == 0x05 && b[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return [] }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        var names: [String] = []
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(p) == 0x02014b50 else { break }
            let n = u16(p + 28), e = u16(p + 30), c = u16(p + 32)
            guard p + 46 + n <= b.count else { break }
            names.append(String(decoding: b[(p + 46)..<(p + 46 + n)], as: UTF8.self))
            p += 46 + n + e + c
        }
        return names
    }
}

/// XML well-formedness via Foundation's XMLParser.
enum XMLWellFormed {
    static func check(_ data: Data) -> Bool {
        let parser = XMLParser(data: data)
        return parser.parse()
    }
}
