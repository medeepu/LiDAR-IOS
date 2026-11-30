# sitemodel/0.1: the export format

One zip per site. Inside:

| File | What it is |
|---|---|
| `sitemodel.json` | The site model described below |
| `floor_L<level>_<name>.png` | Floor plan image at `px_per_m` pixels per metre, with a scale bar and legend |
| `floor_L<level>_<name>.svg` | The same plan as vector graphics |
| `floor_L<level>_<name>.dxf` | CAD plan (AutoCAD R12 ASCII), metres, one layer per wall material |
| `assets/` | AP photos and raw Apple RoomPlan output (`CapturedRoom` JSON and USDZ per room) |
| `README.txt` | Short import notes |

## Conventions

- Units are metres and dB.
- Each floor has its own 2D frame: `x` = ARKit world x, `y` = −(ARKit world z). `y` points up, as in CAD. The origin is wherever the scan started, so it's arbitrary per floor.
- Heights (`height_m`, `mount_height_m`, `sill_m`, `base_m`) are measured from that floor's floor plane.
- Floors are stacked by `elevation_m`, which the surveyor enters. A single scan can't measure it.
- Every inferred value says where it came from and how much to trust it:
  - walls: `thickness_source`, `thickness_confidence`, `material_source`, `material_confidence`, `material_confirmed`
  - everything RoomPlan detected: `detection_confidence` (`high` / `medium` / `low`)
- `attenuation_db` on a wall is the effective loss for one pass through it, per band (`"2.4"`, `"5"`, `"6"` GHz). It comes from the material table and, where the material scales with thickness, from the wall's thickness.

## Image to plan mapping

```
px = image.origin_px[0] + x * image.px_per_m
py = image.origin_px[1] - y * image.px_per_m
```

Use this to place APs on the PNG in tools that only take a background image (SolarWinds, Zabbix, OpManager maps).

## Example (shortened)

```json
{
  "schema": "sitemodel/0.1",
  "generator": {"app": "SiteScan", "version": "0.1.0", "exported_at": "2026-12-01T10:00:00Z"},
  "units": "m",
  "coordinate_frame": {"description": "...", "y_axis": "up"},
  "site": {"name": "HQ", "building": "Tower A", "captured_at": "2026-12-01T09:12:00Z", "notes": ""},
  "floors": [{
    "id": "8F1C...", "name": "3rd floor", "level": 3, "elevation_m": 10.5, "ceiling_height_m": 2.7,
    "image": {"file": "floor_L3_3rd-floor.png", "svg": "floor_L3_3rd-floor.svg", "dxf": "floor_L3_3rd-floor.dxf",
              "px_per_m": 50, "origin_px": [212.5, 640.0], "width_px": 980, "height_px": 760},
    "walls": [{
      "id": "w12", "p1": [0.0, 0.0], "p2": [8.4, 0.0], "length_m": 8.4, "height_m": 2.7, "base_m": 0,
      "thickness_m": 0.23, "thickness_source": "measured_two_sided", "thickness_confidence": 0.8,
      "material": "brick", "material_source": "confirmed", "material_confidence": 1, "material_confirmed": true,
      "attenuation_db": {"2.4": 8, "5": 12, "6": 14},
      "detection_confidence": "high", "roomplan_ids": ["3B0A...", "77C2..."]
    }],
    "openings": [{"id": "d1", "wall": "w12", "type": "door", "material": "door_wood", "material_confirmed": false,
                  "offset_m": 2.1, "width_m": 0.9, "height_m": 2.05, "sill_m": 0, "center": [2.1, 0.0],
                  "is_open": false, "attenuation_db": {"2.4": 3, "5": 4, "6": 5}, "detection_confidence": "high"}],
    "obstacles": [{"id": "o7", "type": "storage", "material": "furniture_light", "material_confirmed": false,
                   "polygon": [[1, 1], [1.6, 1], [1.6, 2], [1, 2]], "height_m": 2.0, "base_m": 0,
                   "attenuation_db": {"2.4": 2, "5": 3, "6": 3}, "detection_confidence": "medium"}],
    "rooms": [{"id": "r2", "name": "Room 2", "polygon": [[0, 0], [8.4, 0], [8.4, 6], [0, 6]], "area_m2": 50.4}],
    "access_points": [{"id": "ap1", "name": "AP-L3-01", "mac": "aa:bb:cc:dd:ee:ff", "serial": "", "model": "",
                       "position_m": [4.2, 3.0], "mount_height_m": 2.68, "mounting": "ceiling",
                       "placement": "ar_tap", "photo": "ap1_8F1C0000.jpg", "notes": ""}],
    "scan_files": ["scan_8F1C0000_room1.json", "scan_8F1C0000_room1.usdz"]
  }],
  "ap_pairs": [{
    "ap_a": "ap1", "ap_b": "ap2", "same_floor": true, "distance2d_m": 7.9, "distance3d_m": 7.9,
    "walls_crossed": [{"wall": "w12", "through": "wall", "material": "brick", "point": [5.0, 3.1],
                       "attenuation_db": {"2.4": 8, "5": 12, "6": 14}}],
    "slabs_crossed": 0,
    "obstruction_db": {"2.4": 8, "5": 12, "6": 14},
    "free_space_loss_db": {"2.4": 58.1, "5": 65.2, "6": 66.7},
    "estimated_path_loss_db": {"2.4": 66.1, "5": 77.2, "6": 80.7}
  }],
  "materials": {
    "brick": {"name": "Brick", "use": "wall", "attenuation_db": {"2.4": 8, "5": 12, "6": 14},
              "reference_thickness_m": 0.23, "scales_with_thickness": true,
              "source": "Typical planning value (approximate, not lab-verified). Calibrate on site."}
  }
}
```

## Field notes

- `thickness_source`: `measured_two_sided` (both faces scanned and paired), `measured_reveal` (tapped across a door or window reveal in AR), `manual`, or `material_default` (not measured).
- `pair_group` (optional, on walls): two faces of one physical wall that couldn't be merged. Count a crossing of the group once.
- `opening.offset_m`: distance from the wall's `p1` to the opening's centre, along the wall.
- `access_points[].placement`: `ar_tap` (LiDAR raycast, about 5 cm, which is my estimate) or `plan_tap` (tapped on the 2D plan, approximate).
- `ap_pairs` covers every AP pair in the site. Wall crossings are 2D and same-floor only. Cross-floor pairs count slabs, `abs(level difference)`, and ignore walls.
- `estimated_path_loss_db` = free-space loss over `distance3d_m` + `obstruction_db`. It's a planning estimate, not a measurement, and it doesn't include antenna gain or transmit power.

## Changes from the research-doc draft

Added: `generator`, `coordinate_frame`, `image.svg/dxf/width_px/height_px`, per-wall `length_m`, `base_m`, `thickness_confidence`, `material_source`, `detection_confidence`, `roomplan_ids`, `pair_group`, opening `height_m`/`sill_m`/`center`/`is_open`, per-object `attenuation_db`, room `area_m2`, AP `placement`/`notes`, `ap_pairs`, and material `use`/`reference_thickness_m`/`scales_with_thickness`/`source`. The draft's field names are unchanged.
