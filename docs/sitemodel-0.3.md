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
