import Foundation

// Writes an Office Open XML workbook (.xlsx) with one sheet per schedule.
// Plain SpreadsheetML: inline strings, numbers, a bold frozen header row,
// auto-filter and column widths. Opens in Excel, Numbers, LibreOffice and Google Sheets.

enum XLSXExporter {
    static func workbook(_ schedules: [Schedule], title: String) -> Data {
        var zip = ZipWriter()
        let sheets = schedules.enumerated().map { (i, s) in (index: i + 1, name: sheetName(s.title, i), schedule: s) }

        zip.add("[Content_Types].xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\
        <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>\
        <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>\
        \(sheets.map { "<Override PartName=\"/xl/worksheets/sheet\($0.index).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.joined())\
        </Types>
        """)

        zip.add("_rels/.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
        <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>\
        <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>\
        </Relationships>
        """)

        let now = ISO8601DateFormatter().string(from: Date())
        zip.add("docProps/core.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
        xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">\
        <dc:title>\(xml(title))</dc:title><dc:creator>SiteScan</dc:creator>\
        <dcterms:created xsi:type="dcterms:W3CDTF">\(now)</dcterms:created>\
        </cp:coreProperties>
        """)
        zip.add("docProps/app.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>SiteScan</Application></Properties>
        """)

        zip.add("xl/workbook.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
        <sheets>\(sheets.map { "<sheet name=\"\(xml($0.name))\" sheetId=\"\($0.index)\" r:id=\"rId\($0.index)\"/>" }.joined())</sheets>\
        </workbook>
        """)

        zip.add("xl/_rels/workbook.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        \(sheets.map { "<Relationship Id=\"rId\($0.index)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\($0.index).xml\"/>" }.joined())\
        <Relationship Id="rId\(sheets.count + 1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
        </Relationships>
        """)

        // Styles: 0 default, 1 bold header with fill, 2 number 0.00, 3 integer.
        zip.add("xl/styles.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <numFmts count="1"><numFmt numFmtId="164" formatCode="0.000"/></numFmts>\
        <fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>\
        <fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>\
        <fill><patternFill patternType="solid"><fgColor rgb="FFEFE6D6"/><bgColor indexed="64"/></patternFill></fill></fills>\
        <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>\
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>\
        <cellXfs count="5">\
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>\
        <xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/>\
        <xf numFmtId="2" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>\
        <xf numFmtId="1" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>\
        <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>\
        </cellXfs>\
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>\
        </styleSheet>
        """)

        for s in sheets { zip.add("xl/worksheets/sheet\(s.index).xml", sheetXML(s.schedule)) }
        return zip.finish()
    }

    static func sheetXML(_ s: Schedule) -> String {
        let nCols = max(1, s.columns.count)
        var widths = s.columns.map { Double($0.count) }
        for r in s.rows {
            for (i, c) in r.enumerated() where i < widths.count { widths[i] = max(widths[i], Double(min(60, c.plain.count))) }
        }
        var out = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <dimension ref="A1:\(column(nCols - 1))\(s.rows.count + 1)"/>\
        <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>\
        <sheetFormatPr defaultRowHeight="15"/>\
        <cols>\(widths.enumerated().map { "<col min=\"\($0.offset + 1)\" max=\"\($0.offset + 1)\" width=\"\(String(format: "%.1f", min(62, $0.element + 3)))\" customWidth=\"1\"/>" }.joined())</cols>\
        <sheetData>
        """
        out += "<row r=\"1\">"
        for (i, c) in s.columns.enumerated() { out += inlineString("\(column(i))1", c, style: 1) }
        out += "</row>"
        for (ri, r) in s.rows.enumerated() {
            let rn = ri + 2
            out += "<row r=\"\(rn)\">"
            for (ci, c) in r.enumerated() {
                let ref = "\(column(ci))\(rn)"
                switch c {
                case .text(let t): out += inlineString(ref, t, style: 0)
                case .number(let v, let d):
                    if v.isFinite { out += "<c r=\"\(ref)\" s=\"\(d >= 3 ? 4 : (d == 0 ? 3 : 2))\"><v>\(String(format: "%.\(d)f", v))</v></c>" }
                case .int(let v): out += "<c r=\"\(ref)\" s=\"3\"><v>\(v)</v></c>"
                case .bool(let b): out += "<c r=\"\(ref)\" t=\"b\"><v>\(b ? 1 : 0)</v></c>"
                case .empty: break
                }
            }
            out += "</row>"
        }
        out += "</sheetData>"
        if !s.rows.isEmpty { out += "<autoFilter ref=\"A1:\(column(nCols - 1))\(s.rows.count + 1)\"/>" }
        out += "</worksheet>"
        return out
    }

    private static func inlineString(_ ref: String, _ t: String, style: Int) -> String {
        "<c r=\"\(ref)\" t=\"inlineStr\"\(style > 0 ? " s=\"\(style)\"" : "")><is><t xml:space=\"preserve\">\(xml(t))</t></is></c>"
    }

    /// 0 -> A, 25 -> Z, 26 -> AA.
    static func column(_ i: Int) -> String {
        var n = i + 1, s = ""
        while n > 0 {
            let r = (n - 1) % 26
            s = String(UnicodeScalar(UInt8(65 + r))) + s
            n = (n - 1) / 26
        }
        return s
    }

    /// Excel sheet names: max 31 chars, no []:*?/\ characters, unique.
    static func sheetName(_ title: String, _ i: Int) -> String {
        let bad = Set("[]:*?/\\")
        let clean = String(title.filter { !bad.contains($0) }.prefix(28))
        return clean.isEmpty ? "Sheet\(i + 1)" : clean
    }

    /// XML-escapes text and drops characters XML 1.0 forbids.
    static func xml(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                let v = u.value
                if v == 0x9 || v == 0xA || v == 0xD || (v >= 0x20 && v <= 0xD7FF) || (v >= 0xE000 && v <= 0xFFFD) || v >= 0x10000 {
                    out.unicodeScalars.append(u)
                }
            }
        }
        return out
    }
}
