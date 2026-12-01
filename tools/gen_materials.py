#!/usr/bin/env python3
"""Generates the extended material catalog.

Writes SiteScan/Core/MaterialCatalogExtended.swift (the materials, built with the same
MaterialCatalog.make as the base catalog) and docs/materials-extended.md (the same table,
with the 2.4 / 6 GHz values the app derives and the ITU-R P.2040 slab reference).

The 5 GHz values are planning numbers (IND unless noted), chosen to sit consistently with the
base catalog's anchors (Hamina / Ekahau defaults, 3GPP TR 38.901): thickness variants scale
from the anchor of their family with exponent 0.8 (planning losses grow a little slower than
linearly with thickness, as the base catalog's 10 / 20 / 30 cm concrete do).

Run:  python3 tools/gen_materials.py
"""
import cmath, math, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ---- ITU-R P.2040-3 single-slab model (port of Core/ITUP2040.swift) -------------------------
ITU = {
    "concrete": (5.24, 0, 0.0462, 0.7822), "brick": (3.91, 0, 0.0238, 0.16),
    "plasterboard": (2.73, 0, 0.0085, 0.9395), "wood": (1.99, 0, 0.0047, 1.0718),
    "glass": (6.31, 0, 0.0036, 1.3394), "ceilingBoard": (1.48, 0, 0.0011, 1.0750),
    "chipboard": (2.58, 0, 0.0217, 0.78), "plywood": (2.71, 0, 0.33, 0),
    "marble": (7.074, 0, 0.0055, 0.9262), "floorboard": (3.66, 0, 0.0044, 1.3515),
}
BANDS = (2.437, 5.5, 6.5)
LABEL = {"concrete": "concrete", "brick": "brick", "plasterboard": "plasterboard", "wood": "wood",
         "glass": "glass", "ceilingBoard": "ceiling board", "chipboard": "chipboard", "plywood": "plywood",
         "marble": "marble", "floorboard": "floorboard"}


def slab(cls, d, f):
    if d <= 0:
        return 0.0
    a, b, c, dd = ITU[cls]
    eps = complex(a * f ** b, -17.98 * c * f ** dd / f)
    n = cmath.sqrt(eps)
    g = (1 - n) / (1 + n)
    r = abs(g) ** 2
    k0 = 2 * math.pi * f / 0.299792458
    att = math.exp(-2 * k0 * abs(n.imag) * d)
    t = (1 - r) ** 2 * att / (1 - r * r * att * att)
    return 80.0 if t <= 0 else min(80.0, -10 * math.log10(t))


def ratios(cls, d):
    l = [slab(cls, d, f) for f in BANDS]
    if l[1] <= 0.5:
        return (1.0, 1.0)
    return (l[0] / l[1], l[2] / l[1])


def half(v):
    return round(v * 2) / 2


# ---- Entries ---------------------------------------------------------------------------------
FLAT, WATER = (1.0, 1.0), (0.65, 1.1)
E = []   # (id, name, use, cat, at5, t, itu, scales, color, refs, generic, measured)


def m(id, name, use, cat, at5, t, itu=None, scales=False, color="#888888", refs=("IND",), generic=None, measured=None):
    if itu is None and generic is None:
        generic = FLAT
    E.append((id, name, use, cat, at5, t, itu, scales, color, list(refs), generic, measured))


def series(prefix, label, use, cat, anchor_db, anchor_t, cms, itu, color, refs=("IND",), generic=None, scales=True):
    for cm in cms:
        t = cm / 100
        at5 = half(anchor_db * (t / anchor_t) ** 0.8)
        m(f"{prefix}_{int(round(cm * 10)):03d}", label.format(cm=fmt_cm(cm)), use, cat, at5, t, itu, scales, color, refs, generic)


def fmt_cm(cm):
    return f"{cm:g} cm"


# Gypsum & boards
m("drywall_triple", "Drywall, triple layer", "wall", "gypsum", 7, 0.075, "plasterboard", color="#8696A3")
m("drywall_stud_100", "Stud partition, 100 mm, one layer each side", "wall", "gypsum", 4, 0.10, "plasterboard", color="#A0AEB9")
m("drywall_stud_150", "Stud partition, 150 mm, two layers each side, insulated", "wall", "gypsum", 7, 0.15, "plasterboard", color="#8899A6")
m("drywall_metal_stud", "Drywall on metal studs (dense stud grid)", "wall", "gypsum", 5, 0.10, color="#7E8E9B", generic=(0.9, 1.05))
m("drywall_fire_rated", "Fire-rated board (Type X), double layer", "wall", "gypsum", 6, 0.05, "plasterboard", color="#94A3AF")
m("drywall_moisture", "Moisture-resistant board (wet areas)", "wall", "gypsum", 3.5, 0.025, "plasterboard", color="#9FB4B5")
m("drywall_shaftwall", "Shaft wall (shaftliner + board)", "wall", "gypsum", 8, 0.10, "plasterboard", color="#76858F")
m("drywall_acoustic_twin", "Acoustic twin-frame partition", "wall", "gypsum", 9, 0.20, "plasterboard", color="#6F7F8B")
m("cement_board", "Cement / fibre-cement board", "wall", "gypsum", 5, 0.02, "concrete", color="#A5A29C")
m("osb_panel", "OSB panel", "wall", "wood", 3, 0.018, "chipboard", color="#C4A06E")
m("hpl_partition", "HPL / compact laminate partition (toilets, lockers)", "wall", "gypsum", 3, 0.013, "chipboard", color="#BFC6CC")
m("demountable_solid", "Demountable office partition, solid panel", "wall", "gypsum", 4, 0.10, "chipboard", color="#B4BDC4")
m("demountable_glazed", "Demountable office partition, glazed (aluminium frame)", "wall", "glass", 5, 0.10, color="#72B9DD", generic=(0.95, 1.02))
m("acoustic_panel", "Acoustic wall panel (fabric on mineral wool)", "wall", "gypsum", 1.5, 0.05, "ceilingBoard", color="#C7CBD0")
m("plaster_render", "Lime / cement plaster render on masonry (per layer)", "wall", "gypsum", 2, 0.02, "concrete", color="#CBC4B8")

# Concrete (thickness series)
series("concrete", "Concrete, {cm}", "wall", "concrete", 15, 0.20, [5, 15, 25, 40, 50, 60], "concrete", "#56646E")
series("concrete_reinforced", "Reinforced concrete, {cm}", "wall", "concrete", 20, 0.20, [15, 25, 30, 40, 50], "concrete", "#3D4850", ("IND", "3GPP"))
series("block", "Concrete block (CMU, hollow), {cm}", "wall", "concrete", 10, 0.20, [10, 15, 25, 30], "concrete", "#7D6A5E")
series("block_filled", "Concrete block, grout-filled, {cm}", "wall", "concrete", 15, 0.20, [15, 25, 30], "concrete", "#6B5A4F")
series("aac_block", "Aerated concrete block (AAC), {cm}", "wall", "concrete", 8, 0.20, [10, 15, 25, 30], "concrete", "#968A80")
m("concrete_tiltup", "Tilt-up concrete panel (warehouse shell)", "wall", "concrete", 18, 0.20, "concrete", True, "#4F5C66")
m("concrete_shear_core", "Concrete shear core (stairs / lifts)", "wall", "concrete", 28, 0.35, "concrete", True, "#36414A")
m("concrete_wet", "Concrete, newly poured / wet", "wall", "concrete", 22, 0.20, "concrete", True, "#4A5761")
m("icf_wall", "Insulated concrete form (ICF) wall", "wall", "concrete", 16, 0.25, "concrete", True, "#62707A")
m("concrete_parking", "Car-park concrete with steel deck beams", "wall", "concrete", 25, 0.25, color="#414C55", generic=(0.95, 1.02))

# Brick & stone
m("brick_triple", "Brick, triple leaf (34 cm)", "wall", "masonry", 14.5, 0.34, "brick", True, "#8F3A27")
series("brick_hollow", "Hollow clay brick, {cm}", "wall", "masonry", 5, 0.115, [11.5, 17.5, 24], "brick", "#C96A4E")
m("brick_cavity", "Brick cavity wall (two leaves, air gap)", "wall", "masonry", 11, 0.27, "brick", True, "#A84F38")
m("brick_cavity_foil", "Brick cavity wall with foil-faced insulation", "wall", "masonry", 25, 0.30, color="#7E3A2A", generic=FLAT)
m("stone_300", "Natural stone wall, 30 cm", "wall", "masonry", 14.5, 0.30, "marble", True, "#958C80")
m("stone_600", "Natural stone wall, 60 cm (heritage)", "wall", "masonry", 25, 0.60, "marble", True, "#7A7166")
m("granite_cladding", "Granite cladding on block", "wall", "masonry", 13, 0.15, "marble", color="#8D8781")
m("rammed_earth", "Rammed earth wall", "wall", "masonry", 16, 0.35, "brick", True, "#B08A64")
m("adobe", "Adobe / mud brick", "wall", "masonry", 12, 0.30, "brick", True, "#B9926A")
m("terracotta_block", "Terracotta block partition", "wall", "masonry", 6, 0.10, "brick", True, "#C4775A")
m("tile_ceramic", "Ceramic tile on board (wet areas)", "wall", "masonry", 4, 0.03, "brick", color="#CFC7BA")

# Wood
series("clt", "Cross-laminated timber (CLT), {cm}", "wall", "wood", 8, 0.20, [10, 16, 24], "wood", "#8A6446")
m("timber_frame_ext", "Timber-frame external wall (sheathing, insulation)", "wall", "wood", 7, 0.20, "wood", color="#9B7454")
m("timber_frame_foil", "Timber-frame wall with foil-faced insulation", "wall", "wood", 22, 0.20, color="#6E5240", generic=FLAT)
m("wood_paneling", "Wood paneling on studs", "wall", "wood", 3, 0.03, "wood", color="#B0805A")
m("bamboo_screen", "Bamboo / slatted wood screen", "wall", "wood", 1.5, 0.03, "wood", color="#C9A66B")
m("cork_panel", "Cork panel", "wall", "wood", 1, 0.03, "wood", color="#C49A6C")

# Glass
for mm, db in [(6.4, 2), (8.8, 2.5), (10.8, 3), (12.8, 3.5), (16.8, 4.5)]:
    m(f"glass_laminated_{int(round(mm * 10)):03d}", f"Laminated glass, {mm:g} mm", "wall", "glass", db, mm / 1000, "glass", color="#56B8E8")
for mm, db in [(8, 2), (10, 2.5), (12, 3), (15, 3.5)]:
    m(f"glass_tempered_{mm:02d}", f"Toughened (tempered) glass, {mm} mm", "wall", "glass", db, mm / 1000, "glass", color="#68C2EE")
m("glass_triple", "Triple glazing (uncoated)", "wall", "glass", 6, 0.036, "glass", color="#3596CF")
m("glass_lowe_triple", "Triple glazing, low-E coated", "wall", "glass", 30, 0.036, color="#16578A", refs=("3GPP", "IND"), generic=(0.95, 1.02))
m("glass_solar_control", "Solar-control coated glass", "wall", "glass", 18, 0.012, color="#2470A6", generic=(0.95, 1.02))
m("glass_fire_rated", "Fire-rated glass (intumescent laminate)", "wall", "glass", 12, 0.03, "glass", color="#4A93BF")
m("glass_electrochromic", "Electrochromic / smart glass", "wall", "glass", 28, 0.03, color="#1D4F78", generic=(0.95, 1.02))
m("glass_pdlc", "Switchable privacy glass (PDLC)", "wall", "glass", 4, 0.012, "glass", color="#7FB8D6")
m("glass_acoustic", "Acoustic laminated glass", "wall", "glass", 4, 0.013, "glass", color="#4FAEDB")
m("glass_security_film", "Glass with security / safety film", "wall", "glass", 4, 0.007, "glass", color="#5BAFD8")
m("glass_metal_film", "Glass with metallised solar film", "wall", "glass", 20, 0.007, color="#2A6E9C", generic=(0.95, 1.02))
m("glass_curtain_wall", "Curtain wall, vision panel (coated IGU)", "wall", "glass", 25, 0.03, color="#1B5F92", refs=("3GPP", "IND"), generic=(0.95, 1.02))
m("glass_spandrel", "Curtain wall spandrel (metal-backed)", "wall", "glass", 30, 0.10, color="#24384A", generic=FLAT)
m("polycarbonate", "Polycarbonate / acrylic sheet", "wall", "glass", 1.5, 0.01, "glass", color="#9DD5EE")
m("glass_mirror_wall", "Mirror wall (silvered glass)", "wall", "glass", 8, 0.006, color="#9BB0BD", generic=FLAT)

# Metal & shielding
m("metal_aluminium", "Aluminium sheet / panel", "wall", "metal", 25, 0.003, color="#5F6870")
m("metal_steel_plate", "Steel plate, 6 mm or more", "wall", "metal", 35, 0.006, color="#2F363C")
m("metal_stainless", "Stainless steel cladding", "wall", "metal", 30, 0.002, color="#6C757C")
m("metal_corrugated", "Corrugated steel sheet", "wall", "metal", 28, 0.002, color="#4E575F")
m("metal_perforated", "Perforated metal panel", "wall", "metal", 12, 0.002, color="#68737B", generic=(0.85, 1.05))
m("metal_expanded_mesh", "Expanded metal mesh / grating", "wall", "metal", 8, 0.004, color="#707A82", generic=(0.8, 1.05))
m("metal_copper", "Copper sheet / cladding", "wall", "metal", 40, 0.002, color="#9A5B3A")
m("metal_stud_foil", "Metal stud wall with foil insulation", "wall", "metal", 18, 0.10, color="#4B545B")
m("metal_louvre", "Metal louvres", "wall", "metal", 6, 0.05, color="#79838B", generic=(0.85, 1.05))
m("metal_composite", "Aluminium composite panel (ACM)", "wall", "metal", 22, 0.004, color="#56606A")
m("metal_container_wall", "Shipping container wall (corrugated steel)", "wall", "metal", 35, 0.002, color="#3E4A54")
m("rf_shield_mesh", "RF shielding mesh / paint", "wall", "metal", 30, 0.001, color="#232A30")

# Doors
m("door_wood_glazed", "Wooden door with vision panel", "door", "door", 4, 0.045, "wood", color="#A57650")
m("door_fire_glazed", "Fire door with wired-glass panel", "door", "door", 10, 0.055, color="#6E5643", generic=(0.9, 1.03))
m("door_aluminium_glass", "Aluminium-framed glass door", "door", "door", 4, 0.012, color="#64BBE3", generic=(0.95, 1.02))
m("door_sliding_glass", "Sliding glass door", "door", "door", 3, 0.010, "glass", color="#6CC4EC")
m("door_automatic_glass", "Automatic sliding glass entrance", "door", "door", 3, 0.012, "glass", color="#58B6E2")
m("door_revolving", "Revolving door (glass, metal frame)", "door", "door", 6, 0.012, color="#4FA6D2", generic=(0.95, 1.02))
m("door_sectional", "Sectional overhead door (insulated steel)", "door", "door", 25, 0.04, color="#39424A")
m("door_dock", "Loading dock door (steel)", "door", "door", 25, 0.04, color="#353D44")
m("door_rapid_roll", "High-speed roll-up door (PVC)", "door", "door", 1.5, 0.003, color="#D08A3C", generic=WATER)
m("door_strip_curtain", "PVC strip curtain", "door", "door", 1, 0.003, color="#CDE1E8", generic=WATER)
m("door_cold_room", "Cold-room door (insulated steel skin)", "door", "door", 28, 0.10, color="#4A5660")
m("door_lead_lined", "Lead-lined door (X-ray / radiology)", "door", "door", 40, 0.06, color="#2A3035")
m("door_acoustic", "Acoustic door (steel, seals)", "door", "door", 14, 0.08, color="#454E56")
m("door_security_steel", "Security steel door", "door", "door", 20, 0.06, color="#2E353B")
m("door_vault", "Vault / strongroom door", "door", "door", 60, 0.20, color="#1C2125")
m("door_metal_glazed", "Hollow metal door with glass panel", "door", "door", 9, 0.05, color="#55606A", generic=(0.9, 1.03))
m("door_hpl", "HPL / laminate door (toilet cubicle)", "door", "door", 3, 0.013, "chipboard", color="#B9C0C6")
m("door_partition_folding", "Folding / operable partition wall", "door", "door", 8, 0.10, color="#7D7A72", generic=(0.9, 1.03))

# Windows
m("window_triple", "Window, triple glazing", "window", "window", 6, 0.036, "glass", color="#3B9AD1")
m("window_lowe_triple", "Window, triple glazing, low-E", "window", "window", 30, 0.036, color="#164F80", refs=("3GPP", "IND"), generic=(0.95, 1.02))
m("window_laminated", "Window, laminated safety glass", "window", "window", 3, 0.009, "glass", color="#5FBCE8")
m("window_tinted", "Window, tinted / reflective", "window", "window", 12, 0.012, "glass", color="#2C7DB2")
m("window_wired", "Window, wired glass", "window", "window", 8, 0.007, color="#5896BB")
m("window_blinds_metal", "Window with closed metal blinds", "window", "window", 9, 0.03, color="#4C88AE", generic=(0.9, 1.03))
m("window_skylight", "Skylight / roof light", "window", "window", 4, 0.024, "glass", color="#7BC8EE")
m("window_film", "Window with metallised film", "window", "window", 20, 0.007, color="#245E86", generic=(0.95, 1.02))
m("window_shopfront", "Shopfront glazing (laminated)", "window", "window", 3.5, 0.013, "glass", color="#56B4E0")

# Openings
m("opening_door_open", "Doorway, door left open", "opening", "opening", 0, 0, color="#FFFFFF")
m("opening_service_hatch", "Service hatch / pass-through", "opening", "opening", 0, 0, color="#F4F4F4")

# Floors & ceilings
series("slab", "Floor slab, reinforced concrete, {cm}", "slab", "floor_ceiling", 25, 0.20, [15, 25, 30, 40], "concrete", "#3D4850")
m("slab_post_tensioned", "Post-tensioned slab (steel tendons)", "slab", "floor_ceiling", 30, 0.25, color="#333D45", generic=(0.95, 1.02))
m("slab_screed", "Slab with screed and floor finish", "slab", "floor_ceiling", 28, 0.25, "concrete", True, "#3A454E")
m("slab_raised_floor", "Raised access floor (steel panels) over slab", "slab", "floor_ceiling", 33, 0.30, color="#2D353C")
m("slab_clt", "CLT floor panel", "slab", "floor_ceiling", 10, 0.20, "wood", True, "#80603F")
m("slab_steel_grating", "Steel grating / mezzanine floor", "slab", "floor_ceiling", 10, 0.04, color="#5E6870", generic=(0.85, 1.05))
m("ceiling_mineral", "Mineral-fibre ceiling tile", "slab", "floor_ceiling", 1.5, 0.02, "ceilingBoard", color="#DADCDE")
m("ceiling_metal_tile", "Metal ceiling tile (perforated)", "slab", "floor_ceiling", 12, 0.002, color="#A9B0B5", generic=(0.85, 1.05))
m("ceiling_plasterboard", "Plasterboard ceiling", "slab", "floor_ceiling", 3, 0.0125, "plasterboard", color="#CDD3D8")
m("ceiling_open_grid", "Open-cell / grid ceiling", "slab", "floor_ceiling", 0.5, 0.01, color="#E2E4E6")
m("roof_metal_deck", "Metal roof deck", "slab", "floor_ceiling", 30, 0.05, color="#30383F")
m("roof_insulated_panel", "Insulated metal roof panel", "slab", "floor_ceiling", 32, 0.10, color="#2C343A")
m("roof_concrete", "Concrete roof slab", "slab", "floor_ceiling", 25, 0.20, "concrete", True, "#3F4A53")
m("roof_green", "Green roof (wet soil on slab)", "slab", "floor_ceiling", 38, 0.40, color="#3F5A3E", generic=WATER)
m("roof_timber", "Timber roof with membrane", "slab", "floor_ceiling", 8, 0.20, "wood", color="#7B5B40")

# Industrial & warehouse (loss for one pass through the object)
m("rack_empty", "Pallet racking, empty", "obstacle", "industrial", 3, 1.1, color="#C77B2E", generic=(0.9, 1.03))
m("rack_cardboard", "Pallet racking, boxed dry goods", "obstacle", "industrial", 10, 1.1, "chipboard", color="#B9874E")
m("rack_paper", "Pallet racking, paper / packaged paper goods", "obstacle", "industrial", 15, 1.1, "chipboard", color="#AE8A5E")
m("rack_liquids", "Pallet racking, liquids / beverages", "obstacle", "industrial", 28, 1.1, color="#2F6F9A", generic=WATER)
m("rack_metal_goods", "Pallet racking, metal goods / parts", "obstacle", "industrial", 30, 1.1, color="#3B444B")
m("rack_frozen", "Pallet racking, frozen food", "obstacle", "industrial", 22, 1.1, color="#5F8DA8", generic=WATER)
m("shelving_steel", "Steel shelving, stocked", "obstacle", "industrial", 12, 0.6, color="#56616A", generic=(0.9, 1.03))
m("cold_room_panel", "Cold-room insulated panel (steel skins)", "wall", "industrial", 28, 0.10, color="#7C8B95")
m("freezer_panel", "Freezer-room panel (thick, steel skins)", "wall", "industrial", 30, 0.15, color="#6D7D88")
m("shipping_container", "Shipping container", "obstacle", "industrial", 35, 2.4, color="#8C4A2F")
m("machinery", "Production machinery", "obstacle", "industrial", 20, 1.5, color="#4C565E")
m("conveyor", "Conveyor line", "obstacle", "industrial", 6, 0.8, color="#7A848C", generic=(0.9, 1.03))
m("mezzanine_steel", "Steel mezzanine structure", "obstacle", "industrial", 8, 0.5, color="#66717A", generic=(0.9, 1.03))
m("tank_metal", "Metal tank / silo", "obstacle", "industrial", 40, 2.0, color="#394249")
m("cage_mesh", "Wire-mesh storage cage", "wall", "industrial", 6, 0.005, color="#8A949C", generic=(0.8, 1.05))
m("cardboard_stack", "Stacked cardboard boxes (empty)", "obstacle", "industrial", 4, 1.0, "chipboard", color="#C49B66")
m("paper_rolls", "Paper rolls / reels", "obstacle", "industrial", 20, 1.2, "chipboard", color="#D8CBB4")
m("textile_bales", "Textile / fabric bales", "obstacle", "industrial", 6, 1.0, "wood", color="#B7A48C")
m("timber_stock", "Timber stock (stacked)", "obstacle", "industrial", 12, 1.0, "wood", color="#9C7A55")
m("forklift", "Forklift / material handler", "obstacle", "industrial", 15, 1.2, color="#D6A02E")
m("spray_booth", "Spray / paint booth (steel)", "obstacle", "industrial", 30, 3.0, color="#59646D")
m("battery_charging", "Battery charging bay (lead-acid racks)", "obstacle", "industrial", 25, 1.0, color="#3E4950")
m("agv_rack", "Automated storage (AS/RS) steel rack", "obstacle", "industrial", 25, 1.2, color="#444F57")

# Healthcare & labs
m("drywall_lead", "Lead-lined drywall (X-ray room)", "wall", "healthcare", 40, 0.02, color="#2B3338")
m("glass_lead", "Lead glass viewing window", "window", "healthcare", 25, 0.02, color="#2D6E8F", generic=(0.95, 1.02))
m("mri_shield", "MRI RF-shielded room", "wall", "healthcare", 60, 0.10, color="#1A1F23")
m("theatre_panel", "Operating theatre wall panel (steel-faced)", "wall", "healthcare", 20, 0.08, color="#6F8590")
m("cleanroom_panel", "Clean-room wall panel (aluminium skins)", "wall", "healthcare", 25, 0.05, color="#8899A3")
m("hospital_bed", "Hospital bed (steel frame)", "obstacle", "healthcare", 6, 1.0, color="#9AA9B2", generic=(0.9, 1.03))
m("medical_cabinet", "Medical / supply cabinet (steel)", "obstacle", "healthcare", 15, 0.6, color="#738690")
m("fume_hood", "Laboratory fume hood", "obstacle", "healthcare", 18, 1.0, color="#5E717C")
m("imaging_equipment", "Imaging equipment (CT / X-ray)", "obstacle", "healthcare", 25, 2.0, color="#3E4F59")
m("pharmacy_fridge", "Pharmacy / vaccine fridge", "obstacle", "healthcare", 15, 0.7, color="#7B8C96")
m("privacy_curtain", "Patient privacy curtain", "obstacle", "healthcare", 0.5, 0.002, "wood", color="#D2DEE4")
m("lab_bench", "Lab bench with steel frame and services", "obstacle", "healthcare", 8, 0.8, color="#8597A1", generic=(0.9, 1.03))

# Lifts, stairs & shafts
m("lift_shaft_concrete", "Lift shaft, concrete", "wall", "transport", 25, 0.20, "concrete", True, "#2F373E")
m("lift_shaft_glass", "Lift shaft, glazed (scenic lift)", "wall", "transport", 6, 0.02, color="#3F8DBA", generic=(0.95, 1.02))
m("lift_car", "Lift car (steel)", "obstacle", "transport", 30, 1.5, color="#252B30")
m("escalator", "Escalator / travelator", "obstacle", "transport", 20, 1.0, color="#3A434A")
m("stair_core", "Stair core, concrete", "wall", "transport", 25, 0.25, "concrete", True, "#38434B")
m("stair_steel", "Steel stair (stringers, treads)", "obstacle", "transport", 8, 0.3, color="#5A646C", generic=(0.9, 1.03))
m("service_riser", "Service riser (pipes, cables, ducts)", "wall", "transport", 15, 0.5, color="#4C565E", generic=(0.9, 1.03))

# Objects & clutter
m("filing_cabinet_steel", "Steel filing cabinet", "obstacle", "object", 15, 0.6, color="#5E6A73")
m("lockers_metal", "Metal lockers", "obstacle", "object", 18, 0.5, color="#56636C")
m("safe", "Safe / strongbox", "obstacle", "object", 40, 0.6, color="#262C31")
m("vending_machine", "Vending machine", "obstacle", "object", 20, 0.8, color="#B13E3E")
m("gondola_shelving", "Retail gondola shelving (stocked)", "obstacle", "object", 10, 1.2, color="#8C7A62", generic=(0.9, 1.03))
m("display_fridge", "Refrigerated display case", "obstacle", "object", 18, 0.9, color="#7E95A2")
m("checkout_counter", "Checkout counter", "obstacle", "object", 8, 0.8, color="#8F7D68", generic=(0.9, 1.03))
m("sofa", "Sofa / upholstered seating", "obstacle", "object", 3, 0.9, "wood", color="#A88B73")
m("desk_steel", "Desk with steel frame / modesty panel", "obstacle", "object", 6, 0.8, color="#8C7F70", generic=(0.9, 1.03))
m("tv_display", "TV / large display", "obstacle", "object", 10, 0.1, color="#2B2F33")
m("copier", "Printer / copier", "obstacle", "object", 10, 0.6, color="#B8BEC3")
m("kitchen_steel", "Commercial kitchen equipment (stainless)", "obstacle", "object", 20, 0.8, color="#A7B0B6")
m("dishwasher", "Dishwasher / washing machine", "obstacle", "object", 15, 0.6, color="#C2C8CC")
m("oven", "Oven / range", "obstacle", "object", 20, 0.6, color="#6A7177")
m("boiler", "Boiler / water heater", "obstacle", "object", 25, 0.8, color="#6D757B", generic=(0.9, 1.05))
m("hvac_unit", "HVAC unit / air handler", "obstacle", "object", 25, 1.5, color="#5B656D")
m("ductwork", "Metal ductwork", "obstacle", "object", 15, 0.5, color="#8B959C")
m("cable_tray", "Cable tray (loaded)", "obstacle", "object", 5, 0.3, color="#727C84", generic=(0.9, 1.03))
m("ups_unit", "UPS cabinet", "obstacle", "object", 25, 0.8, color="#2E353A")
m("battery_cabinet", "Battery cabinet", "obstacle", "object", 25, 0.8, color="#2A3136")
m("server_rack_empty", "Server rack (empty)", "obstacle", "object", 8, 1.0, color="#3A4148", generic=(0.9, 1.03))
m("network_cabinet", "Network / comms cabinet (wall-mounted)", "obstacle", "object", 15, 0.6, color="#343B41")
m("library_stacks", "Library stacks (books)", "obstacle", "object", 8, 0.6, "chipboard", color="#94775D")
m("piano", "Piano", "obstacle", "object", 6, 0.7, "wood", color="#3A2A22")
m("gym_equipment", "Gym equipment", "obstacle", "object", 10, 1.0, color="#4F5960", generic=(0.9, 1.03))
m("pool_water", "Swimming pool / water body", "obstacle", "object", 40, 1.5, color="#2B88B5", generic=WATER)
m("vehicle", "Parked car / vehicle", "obstacle", "object", 20, 1.8, color="#59626A")
m("christmas_tree", "Large plant / tree (seasonal)", "obstacle", "object", 4, 1.0, color="#4C8B52", generic=WATER)
m("bookcase_glass", "Display cabinet (glass, wood)", "obstacle", "object", 4, 0.5, "glass", color="#8FB6C4")
m("aquarium_large", "Large aquarium", "obstacle", "object", 30, 0.8, color="#2779A2", generic=WATER)

CATS = {"gypsum": ".gypsum", "concrete": ".concrete", "masonry": ".masonry", "wood": ".wood", "glass": ".glass",
        "metal": ".metal", "door": ".door", "window": ".window", "opening": ".opening", "floor_ceiling": ".floorCeiling",
        "object": ".object", "industrial": ".industrial", "healthcare": ".healthcare", "transport": ".transport"}


def swift_str(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


def swift():
    lines = [
        "import Foundation",
        "",
        "// GENERATED by tools/gen_materials.py. Edit the script, not this file.",
        "// The extended catalog: thickness variants, more glass, metals, doors and windows, floors and",
        "// roofs, industrial / warehouse, healthcare, lifts and shafts, and more objects. Same method as",
        "// MaterialCatalog.all (5 GHz planning anchor, ITU-R P.2040 curve or a stated generic curve).",
        "// See docs/materials-extended.md.",
        "",
        "extension MaterialCatalog {",
        "    static let extended: [Material] = [",
    ]
    for (id, name, use, cat, at5, t, itu, scales, color, refs, generic, measured) in E:
        args = [swift_str(id), swift_str(name), "." + use, CATS[cat], f"at5: {at5:g}", f"thickness: {t:g}",
                "itu: " + ("." + itu if itu else "nil")]
        if scales:
            args.append("scales: true")
        args.append(f"color: {swift_str(color)}")
        args.append("refs: [" + ", ".join(swift_str(r) for r in refs) + "]")
        if generic is not None and itu is None:
            args.append(f"generic: ({generic[0]:g}, {generic[1]:g})")
        if measured:
            args.append(f"measured: {swift_str(measured)}")
        lines.append("        make(" + ", ".join(args) + "),")
    lines += ["    ]", "}", ""]
    return "\n".join(lines)


CAT_LABEL = {"gypsum": "Gypsum & boards", "concrete": "Concrete", "masonry": "Brick & stone", "wood": "Wood",
             "glass": "Glass", "metal": "Metal & shielding", "door": "Doors", "window": "Windows", "opening": "Openings",
             "floor_ceiling": "Floors, ceilings & roofs", "industrial": "Industrial & warehouse",
             "healthcare": "Healthcare & labs", "transport": "Lifts, stairs & shafts", "object": "Objects & clutter"}


def values(at5, t, itu, generic):
    if itu and generic is None:
        r = ratios(itu, t) if t > 0 else (1, 1)
        curve = f"ITU {LABEL[itu]}"
    elif generic is not None:
        r = generic
        curve = "flat" if generic == FLAT else ("water-like" if generic == WATER else f"generic ×{generic[0]:g} / ×{generic[1]:g}")
    else:
        r, curve = (1, 1), "flat"
    return half(at5 * r[0]), half(at5), half(at5 * r[1]), curve


def doc():
    out = ["# Extended material catalog", "",
           f"{len(E)} materials added to the 65 in [materials.md](materials.md), for {len(E) + 65} in the built-in library "
           "(plus \"Unknown\"). Generated by `tools/gen_materials.py`; the same method as the base catalog applies.", "",
           "- **5 GHz** is a planning value. Unless the Sources column says otherwise it is **IND**: an industry-typical value "
           "chosen to sit consistently with the base catalog's anchors (Hamina and Ekahau defaults, 3GPP TR 38.901).",
           "- **Thickness variants** (concrete, block, AAC, CLT, slabs and so on) scale from their family's anchor with "
           "exponent 0.8, so 40 cm of concrete is not simply twice 20 cm. That mirrors how planning tools and the base "
           "catalog's 10 / 20 / 30 cm concrete behave. Measured walls still scale from the material's own thickness.",
           "- **2.4 and 6 GHz** come from the ITU-R P.2040 curve of the material's class, or from a stated generic curve "
           "(metal and shielding flat; water-bearing goods ×0.65 / ×1.1; mesh, perforated and framed items a mild slope).",
           "- **Objects** are the loss for one pass through the object. Racking with liquids or metal goods is close to a "
           "wall; empty racking is not.",
           "- Everything here is editable per project, and libraries can be exported and imported as JSON or CSV.", ""]
    by = {}
    for e in E:
        by.setdefault(e[3], []).append(e)
    for cat in ["gypsum", "concrete", "masonry", "wood", "glass", "metal", "door", "window", "opening", "floor_ceiling",
                "industrial", "healthcare", "transport", "object"]:
        if cat not in by:
            continue
        out += [f"## {CAT_LABEL[cat]}", "", "| ID | Material | Thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU slab model (2.4 / 5 / 6) | Sources |",
                "|---|---|---|---|---|---|---|---|---|"]
        for (id, name, use, c, at5, t, itu, scales, color, refs, generic, measured) in by[cat]:
            a, b, cc, curve = values(at5, t, itu, generic)
            ref = " / ".join(f"{slab(itu, t, f):.1f}" for f in BANDS) if itu and t > 0 else "–"
            thick = f"{t * 100:g} cm" if t > 0 else "–"
            srcs = ", ".join(refs + (["ITU"] if itu and generic is None else []))
            out.append(f"| `{id}` | {name} | {thick} | {a:g} | {b:g} | {cc:g} | {curve} | {ref} | {srcs} |")
        out.append("")
    return "\n".join(out)


if __name__ == "__main__":
    ids = [e[0] for e in E]
    assert len(ids) == len(set(ids)), "duplicate ids"
    with open(os.path.join(ROOT, "SiteScan/Core/MaterialCatalogExtended.swift"), "w") as f:
        f.write(swift())
    with open(os.path.join(ROOT, "docs/materials-extended.md"), "w") as f:
        f.write(doc())
    print(len(E), "materials")
