# sitemodel/0.2: what's new since 0.1

`sitemodel/0.2` keeps every 0.1 field with the same meaning (see [sitemodel-0.1.md](sitemodel-0.1.md)), so a reader
written for 0.1 keeps working if it ignores keys it doesn't know. Everything below is new, and every new key is optional:
a site with no RF settings, catalogue models or cabling simply leaves them out. Keys are snake_case, lengths are metres,
angles are degrees.

## Top level

| Key | What it is |
|---|---|
| `rf` | The site's RF settings: `country` (ISO code), `allow_dfs`, `default_requirement` (a profile id), and `bands` keyed by `"2.4"`, `"5"`, `"6"` with `enabled`, `width_mhz`, `channels` (the 20 MHz channels the plan may use, after country, DFS and the surveyor's picks), `min_tx_dbm`, `max_tx_dbm`. |
| `requirement_profiles` | Coverage targets: `id`, `name`, `min_signal_dbm`, `min_secondary_signal_dbm` (second AP, for roaming), `min_snr_db`, `min_data_rate_mbps`, `max_co_channel_aps`, location fields and `bands`. The built-in ones are `basic`, `office_data`, `voice`, `high_density`, `location`, `scanners` and `none`, and a site can edit its own copy. |
| `area_types` | Kinds of area (`office`, `meeting`, `corridor`, `warehouse` …) and the `profile_id` each uses. |
| `ap_models` | Only the catalogue models the site's APs use, keyed by model id (the same id is also in `id`): `vendor`, `model`, `generation`, `environment`, `antenna`, `bands`, `max_tx_dbm` and `peak_gain_dbi` per band, `verified`, and `patterns` per band. |

A pattern has `peak_gain_dbi`, `step_deg` and two cuts in dB relative to the peak: `horizontal`, clockwise from boresight,
and `vertical`, where 0 is the horizon at boresight and 90 is straight down (the Planet/MSI convention). `source` is
`generic` (built from the model's class) or `imported: <file>` (a vendor pattern file). `verified: false` means the
gain and power are typical values for that class of AP, not checked against the vendor's datasheet.

## Floors

| Key | What it is |
|---|---|
| `version` | The saved version this floor was exported from. `0` or missing means the current plan, including unsaved changes. Pin a version on the Export screen to export that one. |
| `rooms[].area_type`, `rooms[].requirement`, `rooms[].ceiling_height_m` | The room's area type, the id of the profile it is planned against (its own, else its area type's, else the site default; look it up in `requirement_profiles`), and its measured ceiling height. |
| `access_points[].catalog_model`, `vendor`, `ip` | Id in `ap_models`, the vendor, and the AP's IP address when known. |
| `access_points[].azimuth_deg`, `tilt_deg` | Facing: 0 points to plan +y (up the plan), clockwise. For a directional antenna, where its beam points; for a ceiling AP, its front edge. `tilt_deg` is downtilt. |
| `access_points[].radios` | One per band: `band`, `enabled`, `channel` (primary 20 MHz; missing = auto), `width_mhz`, `tx_power_dbm` (missing = auto). |
| `access_points[].status` | `existing`, `planned`, `to_install`, `to_move` or `to_remove`. Planned APs can be left out of an export. |
| `closets` | IDF and MDF rooms: `id`, `name`, `kind` (`idf`/`mdf`), `position_m`, `rack_height_m`, `racks`. |
| `cable_runs` | One per wired AP: `ap`, `closet`, `closet_floor` (when the closet is on another floor), `routing` (`auto` right-angle or `drawn`), `path_m` (plan points from the closet or riser to the AP), `horizontal_m`, `vertical_m` (rack to tray, tray to AP), `riser_m`, `slack_m`, `permanent_link_m`, `channel_m` (permanent link plus patch cords), `status` (`ok`, `near` from 80 m, `over` past 90 m permanent link or 100 m channel) and `cable_type`. |

## OpManager files

The OpManager preset (and the *AP positions for OpManager* format) adds `opmanager/ap_positions.csv`: one row per AP
with the floor, the floor PNG it belongs to, name, MAC, serial, IP, vendor, model, status, the AP's position in
**pixels on that PNG** (`X (px)`, `Y (px)`, origin top left) and in metres, the mount height, its closet and the
cable length. Upload the PNG as the floor map in OpManager and place each AP at its pixel position, or match APs to
live devices by MAC.

## Reading both versions

Check that `schema` starts with `sitemodel/`. Treat a missing key as "not surveyed" rather than as zero.
