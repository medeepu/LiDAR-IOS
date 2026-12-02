#!/usr/bin/env python3
"""Validate a SiteScan export (folder or .zip): every file must open in a real reader.

    python3 tools/validate_exports.py <export-folder-or-zip>

Uses the standard library for structural checks, plus these optional readers
when installed (pip install pillow pypdf openpyxl ezdxf trimesh ifcopenshell lxml):
  PNG  -> Pillow        PDF  -> pypdf          XLSX -> openpyxl
  DXF  -> ezdxf         OBJ  -> trimesh        IFC  -> ifcopenshell
  SVG  -> lxml (else xml.etree)                USDZ -> zip layout per the USDZ spec
Exit code 0 when every file passes, 1 otherwise.
"""
import csv
import io
import json
import os
import re
import sys
import tempfile
import zipfile
import xml.etree.ElementTree as ET

RESULTS = []


def ok(path, note):
    RESULTS.append((True, path, note))


def bad(path, note):
    RESULTS.append((False, path, note))


def optional(mod):
    try:
        return __import__(mod)
    except Exception:
        return None


# ---------------------------------------------------------------- formats

def check_json(path, rel):
    with open(path, encoding="utf-8") as f:
        doc = json.load(f)
    if rel.startswith("assets/"):
        return ok(rel, "JSON parses")
    schema = doc.get("schema") or ""
    if not schema.startswith("sitemodel/"):
        return bad(rel, "schema is %r" % doc.get("schema"))
    problems = []
    for fl in doc.get("floors", []):
        wall_ids = {w["id"] for w in fl.get("walls", [])}
        for w in fl.get("walls", []):
            if not (0 < w["thickness_m"] < 1.5):
                problems.append("wall %s thickness %s" % (w["id"], w["thickness_m"]))
            for band in ("2.4", "5", "6"):
                if band not in w["attenuation_db"]:
                    problems.append("wall %s missing band %s" % (w["id"], band))
        for o in fl.get("openings", []):
            if o.get("wall") and o["wall"] not in wall_ids:
                problems.append("opening %s -> unknown wall %s" % (o["id"], o["wall"]))
        img = fl.get("image")
        if img and img["px_per_m"] <= 0:
            problems.append("floor %s px_per_m <= 0" % fl["id"])
    aps = {a["id"] for fl in doc.get("floors", []) for a in fl.get("access_points", [])}
    for p in doc.get("ap_pairs", []):
        if p["ap_a"] not in aps or p["ap_b"] not in aps:
            problems.append("pair refers to unknown AP")
    # sitemodel/0.2: closets and cable runs
    closets = {c["id"] for fl in doc.get("floors", []) for c in (fl.get("closets") or [])}
    models = {m.get("id", k) for k, m in (doc.get("ap_models") or {}).items()}
    for fl in doc.get("floors", []):
        for a in fl.get("access_points", []):
            if a.get("catalog_model") and models and a["catalog_model"] not in models:
                problems.append("AP %s -> unknown model %s" % (a["id"], a["catalog_model"]))
        for r in fl.get("cable_runs") or []:
            if r["ap"] not in aps:
                problems.append("cable %s -> unknown AP" % r["id"])
            if r["closet"] not in closets:
                problems.append("cable %s -> unknown closet" % r["id"])
            if r["channel_m"] + 1e-6 < r["permanent_link_m"]:
                problems.append("cable %s channel shorter than permanent link" % r["id"])
    # sitemodel/0.3: buildings, alignment, slab
    floor_ids = {fl["id"] for fl in doc.get("floors", [])}
    building_ids = {b["id"] for b in (doc.get("buildings") or [])}
    for b in doc.get("buildings") or []:
        for f in b.get("floors", []):
            if f not in floor_ids:
                problems.append("building %s -> unknown floor %s" % (b["id"], f))
    mats = doc.get("materials") or {}
    for fl in doc.get("floors", []):
        if fl.get("building") and building_ids and fl["building"] not in building_ids:
            problems.append("floor %s -> unknown building %s" % (fl["id"], fl["building"]))
        slab = fl.get("slab")
        if slab and mats and slab["material"] not in mats:
            problems.append("floor %s slab -> unknown material %s" % (fl["id"], slab["material"]))
    if problems:
        return bad(rel, "; ".join(problems[:5]))
    ok(rel, "%s, %d floor(s), %d AP pair(s)" % (schema, len(doc.get("floors", [])), len(doc.get("ap_pairs", []))))


def check_png(path, rel):
    with open(path, "rb") as f:
        head = f.read(8)
    if head != b"\x89PNG\r\n\x1a\n":
        return bad(rel, "not a PNG signature")
    PIL = optional("PIL.Image")
    if PIL:
        from PIL import Image
        with Image.open(path) as im:
            im.load()
            return ok(rel, "Pillow %dx%d %s" % (im.width, im.height, im.mode))
    ok(rel, "PNG signature (install Pillow for a full decode)")


def check_jpg(path, rel):
    from PIL import Image  # noqa
    with Image.open(path) as im:
        im.load()
    ok(rel, "JPEG decodes")


def check_svg(path, rel):
    lxml = optional("lxml.etree")
    if lxml:
        from lxml import etree
        root = etree.parse(path).getroot()
    else:
        root = ET.parse(path).getroot()
    tag = root.tag.split("}")[-1]
    if tag != "svg":
        return bad(rel, "root element is %s" % tag)
    n = sum(1 for _ in root.iter())
    ok(rel, "well-formed SVG, %d elements" % n)


def check_pdf(path, rel):
    with open(path, "rb") as f:
        data = f.read()
    if not data.startswith(b"%PDF-") or b"%%EOF" not in data[-2048:]:
        return bad(rel, "PDF header/trailer missing")
    pypdf = optional("pypdf")
    if pypdf:
        r = pypdf.PdfReader(io.BytesIO(data))
        pages = len(r.pages)
        text = r.pages[0].extract_text() or ""
        if pages == 0:
            return bad(rel, "no pages")
        return ok(rel, "pypdf: %d page(s), first page %d chars" % (pages, len(text)))
    ok(rel, "PDF header and trailer (install pypdf for a full parse)")


def check_dxf(path, rel):
    with open(path, encoding="ascii", errors="strict") as f:
        lines = f.read().split("\n")
    if lines and lines[-1] == "":
        lines = lines[:-1]
    if len(lines) % 2:
        return bad(rel, "odd number of lines (group code/value pairs broken)")
    for i in range(0, len(lines), 2):
        try:
            int(lines[i].strip())
        except ValueError:
            return bad(rel, "line %d is not a group code: %r" % (i + 1, lines[i]))
    if lines[-2:] != ["0", "EOF"]:
        return bad(rel, "no EOF")
    ezdxf = optional("ezdxf")
    if ezdxf:
        from ezdxf import recover
        doc, auditor = recover.readfile(path)
        msp = doc.modelspace()
        counts = {}
        for e in msp:
            counts[e.dxftype()] = counts.get(e.dxftype(), 0) + 1
        if auditor.has_errors:
            return bad(rel, "ezdxf audit errors: %d" % len(auditor.errors))
        layers = len(doc.layers)
        return ok(rel, "ezdxf: %d layers, %s" % (layers, ", ".join("%s %d" % kv for kv in sorted(counts.items()))))
    ok(rel, "group codes valid (install ezdxf for a full parse)")


def check_csv(path, rel):
    with open(path, encoding="utf-8-sig", newline="") as f:
        rows = list(csv.reader(f))
    if not rows:
        return bad(rel, "empty")
    width = len(rows[0])
    ragged = [i for i, r in enumerate(rows) if len(r) != width]
    if ragged:
        return bad(rel, "rows %s have %d columns, header has %d" % (ragged[:3], len(rows[ragged[0]]), width))
    ok(rel, "%d columns, %d row(s)" % (width, len(rows) - 1))


def check_xlsx(path, rel):
    with zipfile.ZipFile(path) as z:
        bad_crc = z.testzip()
        if bad_crc:
            return bad(rel, "CRC error in %s" % bad_crc)
        names = z.namelist()
        for need in ("[Content_Types].xml", "xl/workbook.xml", "_rels/.rels", "xl/_rels/workbook.xml.rels"):
            if need not in names:
                return bad(rel, "missing part %s" % need)
        for n in names:
            if n.endswith(".xml") or n.endswith(".rels"):
                ET.fromstring(z.read(n))
    openpyxl = optional("openpyxl")
    if openpyxl:
        wb = openpyxl.load_workbook(path, read_only=True)
        summary = ", ".join("%s %d" % (ws.title[:14], ws.max_row - 1) for ws in wb.worksheets)
        return ok(rel, "openpyxl: %d sheet(s): %s" % (len(wb.worksheets), summary))
    ok(rel, "zip + XML parts valid (install openpyxl for a full load)")


def check_obj(path, rel):
    v = f = 0
    mtllib = None
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            if line.startswith("v "):
                v += 1
                if len(line.split()) != 4:
                    return bad(rel, "bad vertex line")
            elif line.startswith("f "):
                f += 1
                for tok in line.split()[1:]:
                    i = int(tok.split("/")[0])
                    if i < 1 or i > v:
                        return bad(rel, "face index %d out of range (have %d vertices)" % (i, v))
            elif line.startswith("mtllib "):
                mtllib = line.split(None, 1)[1].strip()
    if mtllib and not os.path.exists(os.path.join(os.path.dirname(path), mtllib)):
        return bad(rel, "mtllib %s not found next to the OBJ" % mtllib)
    trimesh = optional("trimesh")
    if trimesh:
        scene = trimesh.load(path, force="scene")
        return ok(rel, "trimesh: %d geometries, bounds %s" % (len(scene.geometry), [[round(x, 1) for x in b] for b in scene.bounds]))
    ok(rel, "%d vertices, %d faces, indices valid" % (v, f))


def check_mtl(path, rel):
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    n = text.count("newmtl ")
    if n == 0:
        return bad(rel, "no materials")
    ok(rel, "%d material(s)" % n)


def check_ifc(path, rel):
    with open(path, encoding="ascii", errors="strict") as fh:
        text = fh.read()
    if not text.startswith("ISO-10303-21;") or "END-ISO-10303-21;" not in text:
        return bad(rel, "STEP header/footer missing")
    if "FILE_SCHEMA(('IFC4'))" not in text:
        return bad(rel, "not IFC4")
    defined, used = set(), set()
    for line in text.splitlines():
        m = re.match(r"#(\d+)=", line)
        if not m:
            continue
        defined.add(int(m.group(1)))
        body = re.sub(r"'(?:[^']|'')*'", "''", line[m.end():])
        used.update(int(x) for x in re.findall(r"#(\d+)", body))
        if not line.endswith(";"):
            return bad(rel, "entity line not terminated: %s" % line[:60])
    missing = used - defined
    if missing:
        return bad(rel, "unresolved references: %s" % sorted(missing)[:10])
    ifcopenshell = optional("ifcopenshell")
    if ifcopenshell:
        f = ifcopenshell.open(path)
        counts = {t: len(f.by_type(t)) for t in ("IfcBuildingStorey", "IfcWall", "IfcDoor", "IfcWindow", "IfcSpace", "IfcOpeningElement")}
        try:
            import ifcopenshell.validate as val
            logger = val.json_logger()
            val.validate(f, logger)
            errors = [s for s in logger.statements if s.get("level") == "Error"] if hasattr(logger, "statements") else []
            if errors:
                return bad(rel, "ifcopenshell.validate: %d error(s), first: %s" % (len(errors), str(errors[0])[:200]))
        except Exception as e:  # validate module optional across versions
            counts["validate"] = "skipped (%s)" % type(e).__name__
        return ok(rel, "ifcopenshell: %s" % counts)
    walls = text.count("=IFCWALL(")
    ok(rel, "STEP structure and references valid, %d walls (install ifcopenshell for schema checks)" % walls)


def check_usdz(path, rel):
    with zipfile.ZipFile(path) as z:
        infos = z.infolist()
        if not infos:
            return bad(rel, "empty package")
        if not infos[0].filename.lower().endswith((".usda", ".usdc", ".usd")):
            return bad(rel, "first file is %s, not a USD layer" % infos[0].filename)
        for i in infos:
            if i.compress_type != zipfile.ZIP_STORED:
                return bad(rel, "%s is compressed (USDZ must be stored)" % i.filename)
        with open(path, "rb") as fh:
            raw = fh.read()
        for i in infos:
            hdr = i.header_offset
            n = int.from_bytes(raw[hdr + 26:hdr + 28], "little")
            e = int.from_bytes(raw[hdr + 28:hdr + 30], "little")
            if (hdr + 30 + n + e) % 64:
                return bad(rel, "%s data not 64-byte aligned" % i.filename)
    ok(rel, "USDZ layout valid (%d file(s))" % len(infos))


def check_txt(path, rel):
    with open(path, encoding="utf-8") as fh:
        fh.read()
    ok(rel, "UTF-8 text")


CHECKS = {
    ".json": check_json, ".png": check_png, ".jpg": check_jpg, ".jpeg": check_jpg, ".svg": check_svg,
    ".pdf": check_pdf, ".dxf": check_dxf, ".csv": check_csv, ".xlsx": check_xlsx, ".obj": check_obj,
    ".mtl": check_mtl, ".ifc": check_ifc, ".usdz": check_usdz, ".txt": check_txt,
}


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    target = sys.argv[1]
    tmp = None
    if zipfile.is_zipfile(target) and not os.path.isdir(target):
        with zipfile.ZipFile(target) as z:
            badf = z.testzip()
            if badf:
                print("FAIL zip CRC error in", badf)
                return 1
            tmp = tempfile.mkdtemp(prefix="sitescan-validate-")
            z.extractall(tmp)
        target = tmp
    for root, _, files in os.walk(target):
        for name in sorted(files):
            path = os.path.join(root, name)
            rel = os.path.relpath(path, target).replace(os.sep, "/")
            fn = CHECKS.get(os.path.splitext(name)[1].lower())
            if not fn:
                ok(rel, "not checked (%s)" % (os.path.splitext(name)[1] or "no extension"))
                continue
            try:
                fn(path, rel)
            except Exception as e:
                bad(rel, "%s: %s" % (type(e).__name__, e))
    width = max((len(r[1]) for r in RESULTS), default=10)
    for good, rel, note in sorted(RESULTS, key=lambda r: r[1]):
        print("%s  %-*s  %s" % ("PASS" if good else "FAIL", width, rel, note))
    failed = sum(1 for r in RESULTS if not r[0])
    print("\n%d file(s), %d failed" % (len(RESULTS), failed))
    return 1 if failed or not RESULTS else 0


if __name__ == "__main__":
    sys.exit(main())
