# sitemodel/0.3: what's new since 0.2

`sitemodel/0.3` keeps every 0.2 field with the same meaning (see [sitemodel-0.2.md](sitemodel-0.2.md)). Everything
below is additive: a reader written for 0.2 keeps working if it ignores keys it doesn't know. Keys are snake_case,
lengths are metres, angles are degrees.

## Top level

| Key | What it is |
|---|---|
| `buildings` | The site's buildings and outdoor areas: `id`, `name`, `outdoor`, and `floors` (floor ids in that building, lowest level first). Missing when the site has no buildings set up. |

## Floors

| Key | What it is |
|---|---|
| `building` | The id of the building this floor belongs to, if any. |
| `alignment` | How the floor's plan sits in its building's shared frame, so floors can be stacked: `rotation_deg`, `offset_m` (`[x, y]`) and `aligned`. Building point = rotate the plan point clockwise by `rotation_deg` about the plan origin, then add `offset_m`. `aligned: false` with zero values means the floor hasn't been lined up with the others yet, so cross-floor positions are only as good as the scans' own frames. |
| `slab` | The slab under this floor (between it and the floor below): `material` (an id in `materials`), `source` (`floor` when set on this floor, `site_default` otherwise), `thickness_m` (the material's typical thickness), and `attenuation_db` per band. |
| `zones` | Planning zones drawn on the floor: `id`, `name`, `kind` (`no_ap`: APs can't go here; `mount_only`: APs may only go in these areas when any are drawn) and `polygon` in plan metres. |

## Re-scans and coordinates

A floor keeps the same plan coordinates across re-scans. A re-scan first lines up with the floor's saved ARKit map;
when it can't, the app fits the new walls onto the old plan. If neither works, the new scan replaces the plan in its
own coordinates and nothing (materials, thickness, device decisions) is carried over by position. The scan summary
in the app says which of these happened. AP positions placed before such a re-scan should be checked on the plan.

## Provenance and uncertainty

Each value that drives the RF model says where it came from. `basis` is one of `measured` (LiDAR), `entered`
(typed by the surveyor), `confirmed` (picked or confirmed by the surveyor), `estimated` (suggested by the app, not
confirmed) or `assumed` (not known; a default was used). Ranges are `[low, high]`.

| Key | What it is |
|---|---|
| `walls[].uncertainty` | `thickness_basis`, `thickness_source`, `thickness_range_m`, `material_basis`, `material_source`, and `attenuation_range_db` per band (`"2.4"`, `"5"`, `"6"`): the loss over the thickness range and the materials the wall could be. A confirmed, measured wall has a narrow range; an unknown one spans the library's common wall materials. |
| `rooms[].ceiling` | `height_m`, `basis`, `source`, `range_m`. A ceiling taken from the floor's wall height is `estimated`. |
| `access_points[].uncertainty` | `position_basis`, `position_source`, `position_radius_m` (the AP is within this distance of `position_m`), `height_basis`, `height_source`, `height_range_m`. |

The ranges are engineering estimates, not a calibrated error model.

## Readiness

Scan completeness (was the space captured?) and RF readiness (can the RF model trust it?) are reported separately.

| Key | What it is |
|---|---|
| `floors[].survey_environment` | Scanning mode: `office`, `warehouse`, `data_center`, `hospital`, `campus`, `home`. It sets the readiness rules. |
| `floors[].readiness` | `score` (0-100), `state` (`ready` at 85 and above, `verify`, `incomplete` below 70), `completeness` (0-100), `environment`, `categories` (`id`, `score`, `weight`, `applies`, `note`) and `actions` (`id`, `title`, `detail`, `severity`, `category`, `target`, `ids`, `room`). `target` is `walls`, `openings`, `obstacles`, `room`, `access_points`, `slab`, `alignment` or `rescan`, and `ids` names the objects. |
| `rooms[].readiness`, `rooms[].readiness_issues` | The room's state and short reasons ("Material unknown", "Ceiling not scanned"). |

## Wall constructions

A wall can have a construction the surveyor confirmed: layers from the outside face in. Its loss is the sum of
its layers' losses per band, and it replaces the material's loss for that wall.

| Key | What it is |
|---|---|
| `walls[].assembly` | `id`, `name`, `total_thickness_m`, `attenuation_db` (per band, the wall's loss) and `layers`. Each layer has `kind` (`gypsum`, `mineral_wool`, `metal_studs`, `timber_studs`, `air_gap`, `plaster`, `brick`, `concrete_block`, `concrete`, `timber`, `glass`, `low_e_coating`, `foil_barrier`, `lead_lining`, `sheet_metal`), `name`, `thickness_m` and `attenuation_db`. Left out when the wall has none. |

The layer values are typical planning numbers, not measurements of the building.

## AP markers and detection evidence

| Key | What it is |
|---|---|
| `access_points[].marker_id` | The ID on the AP's printed label, like `AP-7K3M-Q9TD` (Crockford base32, no I, L, O or U). Its QR code reads `SSAP:` followed by the ID. Stable across re-scans. |
| `access_points[].evidence` | What detection saw: `device` (the detection id), `confidence`, `sources`, `observations` (sightings in total), `photo`, `crop` (a close-up cut from the photo), `label_text`, `mounting_guess` (`ceiling`, `wall`, `desk`, `drop_rod`), `facing_deg` (clockwise from plan up, for wall mounts) and `sightings` (at most 16: `world` position in scan metres, `source`, `confidence`, `at` seconds into the scan, `range_m` from the camera). |
| `devices[]` | Detections also carry `marker_id`, `position_uncertainty_m`, `height_uncertainty_m`, `crop`, `observations`, `mounting_guess` and `facing_deg`. |

The OpManager CSV adds the columns `Marker ID`, `Position within (m)` and `Photo`.

## Changes since the last survey

`floors[].changes_since_last_survey` compares the exported plan with the survey before the latest one (scan
versions, including room patches): `baseline_version`, `baseline_date`, the counts `added`, `removed`, `moved` and
`changed`, and `items` (`kind`, `status`, `id`, `old_id`, `name`, `detail`), at most 500 with `truncated` set when
there are more. Left out when the floor has been surveyed once.

## Ceilings and slab

| Key | What it is |
|---|---|
| `rooms[].ceiling_type` | `suspended_tile`, `plasterboard`, `exposed_slab`, `open_deck`, `metal_panel` or `timber`, with `ceiling_loss_db` per band (one pass). |
| `rooms[].plenum_depth_m` | Space between the ceiling and the slab above. |
| `floors[].slab.thickness_source` | `measured` when the surveyor entered the slab thickness for the floor, `typical` otherwise. |

## RF calibration measurements

`floors[].rf_measurements` holds RF readings taken with another tool and imported, so an NMS can calibrate its
propagation model against them. SiteScan does not measure RF itself (iOS has no API for it). Each entry has `id`,
`position_m`, `height_m`, `band`, `channel`, `bssid`, `access_point` (plan AP id, when known), `rssi_dbm`,
`snr_db`, `noise_dbm`, `tool` and `measured_at`. The key is left out when there are none.
