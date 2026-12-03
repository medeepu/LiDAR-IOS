# SiteScan: iPhone LiDAR blueprints for Wi-Fi planning

SiteScan turns a LiDAR iPhone or iPad into a floor-plan scanner for Wi-Fi planning. You walk each floor and it builds a blueprint: walls, doors, windows, openings and objects, all with real dimensions. It estimates wall thickness and suggests wall materials, which you confirm. You mark access points by tapping them in AR. It works out AP-to-AP distances and which walls lie between each pair. It stitches the rooms into a floor and building outline, flags scan gaps, and derives every measurement it can (areas, perimeters, volumes, ceiling heights, wall and opening sizes, glazing, AP heights and clearances), each with a confidence. Everything exports as a survey report (PDF), a vendor-neutral JSON model (`sitemodel/0.3`), PNG/SVG/DXF plans per floor, CSV and Excel schedules, and OBJ, USDZ and IFC4 3D models, ready for an NMS such as ManageEngine OpManager, CAD and BIM tools. Each exported file is opened and checked before you share it.

The phone does **not** measure Wi-Fi, because iOS gives apps no RSSI access. Signal measurement (the Android walk app) is later on the roadmap.

> **Status: first version, untested on a device.** I wrote this without a Mac, so it has never been compiled or run. Expect a few compile fixes the first time you build it. Apple's RoomPlan/ARKit APIs can't be checked off-device. Section 6 lists the places most likely to need attention.

---

## 1. What you need

| | |
|---|---|
| Mac | macOS 14.5 or later with **Xcode 16 or later**. The project uses Xcode 16's folder-synced project format. |
| Device | iPhone 12 Pro or later Pro/Pro Max, or an iPad Pro with LiDAR, on **iOS 17 or later**. The Simulator has no LiDAR, so scanning won't run there. |
| Apple ID | A free Apple ID works for running on your own phone (the app expires after 7 days). A paid developer account ($99/yr) gives 1-year installs and TestFlight. |

## 2. Build and run

1. Copy this folder to the Mac and open `SiteScan.xcodeproj` in Xcode.
2. Select the **SiteScan** target, open **Signing & Capabilities**, choose your **Team**, and change the **Bundle Identifier** from `com.example.sitescan` to something unique, such as `com.yourname.sitescan`.
3. Connect the iPhone by cable. On the phone, turn on **Settings › Privacy & Security › Developer Mode** (it asks you to restart).
4. Pick the phone as the run destination at the top of Xcode and press **⌘R**.
5. The first time, the phone may say "Untrusted Developer". Go to **Settings › General › VPN & Device Management**, trust your Apple ID, and run again.

If the project won't open (for example, in an older Xcode), regenerate it with XcodeGen:

```bash
brew install xcodegen
xcodegen          # reads project.yml and writes SiteScan.xcodeproj
```

### Try it in the Simulator (demo mode)

You can see the UI and the whole flow without an iPhone:

1. Open `SiteScan.xcodeproj` and pick any **iPhone simulator** (e.g. iPhone 16 Pro) as the run destination.
2. Press **⌘R**. No signing team is needed for the Simulator.
3. Open **Settings › App › Demo site** and tap **Add and open** (the welcome screens offer it too). It opens a made-up two-floor office (20 × 12 m) with concrete, brick, block, drywall and glass walls, doors, windows, objects and six APs.
4. Things to try:
   - Open a floor and **tap walls on the plan** to see the material, thickness source and confidence. Confirm the suggested material on the glass walls.
   - **Simulate a scan (demo)** on a floor. It plays back a room-by-room scan, then pairs wall faces to measure thickness, the same way the real scan does. The floor's walls start with unknown material. Use **Suggest material (simulated camera)** in the wall sheet, then confirm.
   - **New scan over a blueprint (demo):** on a floor, tap *New scan*, pick *Scan over a blueprint*, tap *Use the sample drawing* (or import your own PDF or image, then set its scale), and start. It simulates the two-point alignment, then the scan draws over the drawing while coverage fills in red, amber and green, objects appear with their traced outlines, and the object-type chips hide or show furniture, storage and so on. Afterwards open *Scan evidence* on the floor and the *Objects* list.
   - Turn on **Place APs by tapping the plan** and add an AP.
   - **AP distances and walls between**, at project level, shows walls crossed and estimated loss per band.
   - **Export for NMS** builds the zip. Share it to Files on the simulator (or AirDrop to the Mac), then open the JSON, PNG, SVG and DXF.

What the Simulator can't do: the real RoomPlan scan, the AR view (AP taps, camera material hint, reveal thickness) and label scanning all need a LiDAR device. Those buttons are disabled there.

### Testing the core logic without a phone

The platform-independent code (geometry, thickness pairing, outline stitching, measurements, LiDAR mesh analysis, material suggestion, AP analysis, audit trail, and the JSON/SVG/DXF/CSV/XLSX/OBJ/IFC writers) also builds as a Swift package with unit tests:

```bash
swift test        # from this folder, on a Mac (or Linux with a Swift toolchain)
```

### Validating the exports

Every export is checked inside the app (the Export screen lists each file with a pass/fail note: PDF page count, image size, XML well-formed, DXF structure, workbook parts, OBJ face indices, IFC references, USDZ opens in SceneKit). To check files with independent readers:

```bash
SITESCAN_EXPORT_DIR=/tmp/sitescan-out swift test --filter EnterpriseTests   # writes the demo site's Core exports
pip install pillow pypdf openpyxl ezdxf trimesh ifcopenshell lxml           # optional, deeper checks
python3 tools/validate_exports.py /tmp/sitescan-out                         # or an exported .zip from the app
```

The validator opens PNG with Pillow, PDF with pypdf, XLSX with openpyxl, DXF with ezdxf (with its auditor), OBJ with trimesh and IFC with IfcOpenShell, and checks the USDZ zip layout (stored, 64-byte aligned). Without those packages it still runs the structural checks.

## 3. Using the app

### The app shell (Phase 1)

Five tabs:

- **Home:** search across every site (names, rooms, APs by MAC with or without colons, serials, materials), quick actions, **drafts** (floors edited since their last saved version), **recent floors**, **needs attention** (duplicate MACs or serials, APs without an ID or mount photo, outline gaps, unconfirmed walls), your sites with a completeness figure, and storage used.
- **Sites:** Site › Building › Floor. Projects from v0.1 become sites with one building automatically on first launch. A site can have several buildings (or outdoor areas); floors can be added, duplicated as a template for repeated floors, moved between buildings (Floor settings) and deleted.
- **Scan:** pick a site and floor and the New Scan sheet opens with your default mode and focus, or continue the floor you had open last.
- **Library:** each site's material library, the AP catalogue, requirement profiles and area types.
- **Settings:** your name and company, units (metric or imperial on screen; exports stay in metres), scan defaults, AP defaults (vendor, model, mounting, plan-tap height, a name pattern such as `{building}-{floor}-AP{nn}`, mount photo required), export defaults and presets, the country for new sites, cabling defaults, automatic backup, how many backups to keep and how many versions keep their photos and meshes. A first-run setup asks for your name, units and country, and offers the sample office.

**Versions.** Each floor keeps numbered versions (v1, v2 …). Finishing a scan saves one automatically; *Save version* on the floor saves edits with a label and notes. The floor's **timeline** lists every version with author, date and what changed (walls added or moved, materials confirmed, APs moved …). Any version can be opened (its plan, counts and change list) and **restored**: restoring saves the old plan as a new version, after saving any unsaved changes first, so history is never lost. Snapshots live in `versions/<floorId>/v<n>.json` beside `project.json`. Floors that had a plan before versioning get a v1 *Baseline*.

**Backup and restore.** *Back up site* writes one `.sitescan` file (a ZIP of the site's data, photos, meshes, blueprints and version snapshots) to *Files › On My iPhone › SiteScan › Backups*, and offers to share it. Backups can run automatically after each saved version or once a day, keeping the newest N per site. Opening a `.sitescan` file (from Files, AirDrop or mail, or *Restore* in the app) shows what's in it, then restores it. If the same site is already on the phone, *Add to my site* adds the backup's new floors and versions to each floor's history without touching the current plans, so two surveyors can work on the same site and combine their work; *Separate copy* restores it as a second site.

**AP labels.** *Scan the AP's label* reads MAC and serial together from a QR code, barcode or printed text (labelled fields like `SN:` and `MAC:`, setup URLs with `sn=`/`mac=`, or a bare MAC or serial). Each AP has a mount photo and a label photo, taken with the camera or picked from the library. Duplicate MACs and serials across the site are flagged on the AP and under Needs attention.

### Wi-Fi planning and cabling (Phase 2)

- **AP catalogue:** about 70 current indoor and outdoor models from Cisco, Cisco Meraki, HPE Aruba, Juniper Mist, Ruckus, Extreme, Ubiquiti and Fortinet, each with bands, power, antenna gain and a pattern. Starter values are typical for the class of AP and marked *typical values* until checked. Import a vendor's pattern file (Planet/MSI `.msi`, `.pln`, `.ant`, or CSV) per band, add your own models, mark favourites, and export or import the whole catalogue as one JSON file to keep a team's phones in step.
- **APs:** each AP links to a catalogue model, with facing (a compass dial; directional models draw their beam on the plan), downtilt, and a radio per band with channel, width and power (or Auto). Radios are checked against the site's RF settings and the model. Status now includes *To install*.
- **RF settings per site:** country (13 regulatory domains), bands in use, channels and widths, DFS on or off, and power limits, with warnings such as "only 2 channels at 80 MHz without DFS". Channel lists are a planning guide: check the local regulator and the vendor's country code.
- **Requirement profiles and area types:** coverage targets (signal, SNR, overlap) such as −67 dBm for voice, and which profile each kind of area uses. Each room shows its target and where it comes from (its own, its area type's or the site default).
- **Compare versions:** any two versions of a floor, or a version against the current plan, as an overlay (added green, removed red, moved or changed amber), side by side, or a change list that links to each object. Re-scanned walls are matched by position, APs by MAC or serial.
- **Closets and cabling:** place IDF and MDF closets with their switches (ports, PoE budget). *Connect APs* runs a cable from every AP to the nearest closet, through a riser when the closet is on another floor, or draw a route on the plan. Each run shows its length (route, verticals, riser and service loop), with a warning from 80 m and an error past the 90 m permanent link or 100 m channel. The cable schedule lists every run with PoE and port checks, and exports as CSV and XLSX.
- **Export presets and history:** the *ManageEngine OpManager* preset writes the floor PNGs, AP pixel positions (`opmanager/ap_positions.csv`), schedules and the site model. Others: survey pack, CAD and BIM, everything, plus your own. Pick which floors to export and pin a saved version per floor. Each export is recorded with its preset, author and floor versions, and the Export screen says what changed since the last one.
- **Interrupted scans:** each finished room is saved as you go. If the app closes mid-scan, the floor offers to finish with the saved rooms, keep scanning (a new AR session, so check the rooms line up) or discard them.

### Coverage planning (Phase 3)

- **Prediction:** a multi-wall model: free-space loss to 1 m, a distance exponent beyond it (indoor 2.5, outdoor 2.1, set per area type), plus every wall, door and window the line crosses, rack rows by how full they are (empty, half, full), and the slab between floors. Antenna patterns, client height, noise floor and a fade margin are set in *RF settings → Prediction*. These are planning estimates, not a survey.
- **Coverage per room:** *Coverage and planner* on a floor checks every room against its requirement profile (signal, SNR, second AP) and colours it pass, near or fail, with its weakest spots. Signal from the floors above and below counts. Heatmaps stay in the NMS.
- **Auto-planner:** pick an AP model, bands, mount height and a cap, and the planner adds APs where they close the biggest gaps, then nudges each one to a better spot. It keeps out of *No APs here* zones, stays inside *Mount APs here only* zones when there are any, can skip spots more than 90 m of cable from a closet, and avoids stacking right above or below another floor's AP. Plans are saved per floor, can be compared, and *Accept* adds the APs as planned.
- **Channel plan:** channels and power for every radio across the site, with neighbours (including through slabs) on different channels and power stepped down where co-channel APs are loud. Apply writes them into each AP.
- **Floors and slabs:** each floor's slab material, an offset to line it up with the floor below (shown as a faint ghost on the plan), and a warning for ceilings over about 5 m, which LiDAR can't measure reliably, so type the height in. Outdoor areas use the outdoor exponent.

### Settings additions

- **General:** date format (match iPhone, ISO, day/month/year, month/day/year) for screens and PDF reports, and appearance (dark, light or match iPhone). Plans and the live scan stay dark. English only for now.
- **RF:** a *PSC channels only* option for 6 GHz, and indoor EIRP limits per country (typical values; check the regulator). Radios, the planner and the channel plan cap power so power plus antenna gain stays within the limit, and new sites start within it.
- **Cabling:** the warning, permanent link and channel lengths are editable (standard 80, 90 and 100 m).
- **Storage:** photo size (full, 3024, 2048 or 1280 px on the long edge) and JPEG quality for new photos.

### Power and heat

The live scan used to run the glow, the coverage refresh, the plan sketch and the coaching all at full rate on the main thread, which made an iPhone 15 Pro too hot to hold within a minute. Now:

- **Screen stays awake** while SiteScan is open (Settings › Power and heat › Keep screen awake: while open, during scans only, or follow iPhone Auto-Lock).
- **Camera and LiDAR stop** as soon as the scan or AR marking screen closes. Before, a finished floor's AR session (with LiDAR meshing) kept running behind every other screen. AR marking resumes the same session, so the world frame is kept.
- **Live effects follow the phone's heat** (`Core/PowerPolicy.swift`, `App/PowerMonitor.swift`). Automatic runs full effects while cool, reduces them when warm, and switches the mesh glow to Camera only when hot, with a note in the scan HUD. Low Power Mode always reduces. Battery saver keeps them low; Full effects only steps down when hot.
- **Less work per frame**: the coverage mesh is read and binned on a background queue with fewer samples; photo JPEGs are encoded off the main thread; RoomPlan's live updates are coalesced (4 a second at most); checklists, outline and open ends are rebuilt only when walls change, not on every redraw; the timer redraws the HUD once a second; the glow is skipped while the camera is the small corner window; the pulsing gap markers stop when warm.
- **Scan accuracy is unchanged**: RoomPlan, ARKit tracking, scene reconstruction and everything computed when a floor is saved (mesh sampling, thickness, ceilings, object outlines) run exactly as before on every tier.

### Look and feel (0.18)

- **Palette and type** (0.18.2, from deepu.live): near-black ink (#0C0F14) with neon lime (#DCFA5A; olive #4D6A00 in light mode on cream #F2F0EA), orange (#EF8F58) for attention, sky blue, pink and violet as secondary colours; Syne Bold headings and Space Mono numbers (bundled in `SiteScan/Resources/Fonts`, SIL OFL, listed under `UIAppFonts` in `SiteScan-Info.plist`).
- **Settings** (`UI/Settings/SettingsComponents.swift`): sections → pages → sub-sections, rows with a title, one-line description and a value pill / toggle / stepper.
- **Liquid gradient background**: a small Metal shader (`UI/Glass/SiteScanShaders.metal`, `sitescanAurora`) draws a slow flow of lime glow, orange haze and violet-blue depth over ink (cream in light mode) behind every screen. It is drawn once and held still everywhere except Home, About, What's new and the welcome screens.
- **Liquid Glass controls** (`UI/Glass/Glass.swift`): on iOS 26, `.glassEffect` for primary and secondary buttons, the Home search bar, floating plan and 3D controls and the brand plate; earlier iOS gets a frosted material with a lit rim. Cards are translucent with a lit rim but no live blur, so lists scroll as cheaply as before. Built with Xcode 26 for real Liquid Glass; Xcode 16 still builds (the `#if compiler(>=6.2)` guard picks the fallback).
- **Liquid-metal mark** (`sitescanLiquidMetal` layer shader): the SiteScan mark flows like chrome. The app icon was re-rendered to match.
- **Studio 3D** (`UI/Views3D/Studio3D.swift`): sky backdrop used as image-based lighting, a sun with soft shadows on an invisible floor, ambient occlusion, a short fly-in, and 3D / Top / Front camera glides.
- **Heat and battery**: motion runs at up to 30 fps, only while the phone is Cool, live effects are Full, Low Power Mode and Reduce Motion are off, the app is active, the screen is visible and no scan or AR screen is open (`AmbientMotion.allowed`). By default it eases to a stop after 15 s (Settings › Power and heat › Background motion). During a scan the gradient is replaced by a plain fill, so no shader runs behind the camera, and the HUD pills use a solid `Theme.hud` fill instead of a live material blur. 3D shadows and ambient occlusion are only drawn when the tier is Full, and SceneKit still renders only while the model moves (60 / 30 / 20 fps by tier).

### IT and IoT devices, what a scan keeps, 2D and 3D

**Device detection** (`Core/Devices.swift`, `Scanning/DeviceDetector.swift`). The scan finds IT and IoT equipment and puts each device on the plan with a height, a category, a confidence and what found it. 31 types in 7 families: network (APs, switches, routers, firewalls, racks, patch panels, jacks, bridges), security (cameras, readers, intercoms, alarm panels, motion sensors), building and IoT (smoke detectors, thermostats, environment sensors, smart locks, gateways), displays and AV, endpoints (printers, computers, VoIP phones, kiosks) and power (UPS, PDU). Sources, all on the phone:

| Source | When | Finds | How reliable |
|---|---|---|---|
| RoomPlan objects | after the scan | TVs; storage boxes of rack size become possible racks | TVs high, racks good |
| LiDAR mesh | after the scan | small things 2.5 to 30 cm below the ceiling; 15 to 35 cm ones are suggested as APs | fair: finds that something is there, can't name it |
| Label text (Vision, fast mode) | during the scan, 1 to 2 m away | vendor and model words (Aruba, Meraki MR, Catalyst, FortiGate, Axis, HID, LaserJet, Smart-UPS, ...), plus MAC and serial | good when legible |
| QR codes and barcodes | during the scan | the same, from the payload | good |
| Your own Core ML model | during the scan, if imported | anything it was trained on (cameras, detectors, jacks, ...) | as good as the model |

Honest limits: without a trained model, cameras, smoke detectors, sensors and network jacks are mostly found only as "ceiling device (not identified)" or not at all; jacks are too small for LiDAR. Settings › Device detection › What can be detected lists every type with how it is found. Sightings of the same thing are merged (`DeviceFusion`); one detector seeing something many times can't reach high confidence on its own, and the shape alone tops out at 55%.

**Review after a scan.** When a floor is saved, a review opens (Settings can turn it off): confirm, change the type of, or reject each device, in bulk or one by one. Confirmed APs become APs on the plan (placement "auto_detected", with vendor, model, MAC, serial and photo) or are matched to an AP already within 1.2 m. A rack can become an IDF/MDF closet. Rejected spots are remembered, so the next scan of the floor doesn't suggest them again; confirmed devices carry over to the next scan. The floor page lists devices and can add them by hand. Devices export in `sitemodel.json` (`floors[].devices`) and `schedules/devices.csv` with typical PoE draw.

**What a scan keeps** (`Core/ScanRetention.swift`). The same review chooses what stays: raw RoomPlan files, the LiDAR mesh, wall and object photos, device photos, measurement records, the coverage map, object groups (furniture, storage, ...) and device families, with sizes shown. Only files this scan wrote can be removed by the review. Settings › Scan data and views holds the defaults (used when the review is skipped). The floor page's *Scan data to keep* trims a floor later.

**Views** (`Core/ViewPrefs.swift`, `UI/Views3D/Model3DView.swift`). The full-screen plan switches between the 2D plan, a 3D model built from the plan (walls in material colours, doors, windows, objects, APs and devices; tap to open; layers; this floor or all floors stacked; cut walls at 1.2 m) and the raw LiDAR mesh. The floor card has a 3D button. Settings sets which view opens and the default layers for 2D and 3D; each viewer can save its layers as the new default.

**Heat and battery.** Live detection runs on one camera frame every 1 s while cool and every 2.5 s when warm (`PowerBudget.detectionS`), and stops when hot or in Battery saver while warm. Each pass is a low-priority background job (fast text mode, the model on the Neural Engine every other pass), skipped while the last one is still running and when tracking is poor; only the pixel buffer is held, never the ARFrame. After-the-scan detection runs once on the mesh samples the scan already reads. The 3D view draws only when it changes; the mesh file loads only when its view is opened. Setting detection to *After the scan* adds no camera work at all.

### Pause a scan, materials scanned, devices on the blueprint

- **Pause and continue later.** During a scan, "Finish this room and pause" (or "Pause and continue later" after a room) saves the rooms, ARKit's map of the space (ARWorldMap), the LiDAR mesh points and the photos so far in `<site>/inprogress/<floorId>/`, then stops the camera and LiDAR. The floor page and Home ("Scans to continue") offer "Continue scan" any day after. Continuing first lines the new AR session up with the saved map (point the camera at walls you already scanned), so new rooms join the saved ones in the same coordinates and StructureBuilder merges them. If the place changed or it takes too long, "Start without lining up" goes on in new coordinates, as an interrupted scan always did. "Finish with N" finishes from the saved rooms and mesh without scanning more. A scan can be paused any number of times; each part's mesh is kept as evidence.
- **Materials scanned.** Each site (Model & export › Materials scanned) and each building has a list of only the materials found there: walls, length, area, thickness range, doors, windows and objects per material, how many walls are confirmed, and the floors they're on. Filter to confirmed only; share as CSV. The full library is still under Material library.
- **Devices on the blueprint.** Each detected device has a pin: kept on the blueprint or left off. Kept devices are drawn on the 2D plan, the 3D model and the PNG, SVG, DXF (layers DEVICE and DEVICE_LABEL) and PDF exports. Left-off devices stay in the device list, the devices schedule (`on_plan` column) and the JSON (`on_plan`). In bulk: the "Blueprint" menu in the device review keeps or leaves off what the list shows, all confirmed, or one type. Settings › IT and IoT device detection › On the blueprint when confirmed picks which types go on automatically when you confirm them (all by default).
- **Heat and battery.** Pausing stops the camera and LiDAR at once. Saving the map, mesh and photos runs once, off the main thread (a few MB to a few tens of MB). Lining up checks tracking twice a second and nothing else runs until it's done. The materials list is one pass over the walls when the screen opens. Device markings are a few shapes per device. None of these add work while scanning.

### Scanning and editing

1. **Create a site** (client, address and surveyor go in *Site details*), then add floors (level number and elevation).
2. **New scan.** Pick how to scan:
   - **From scratch:** no drawing; LiDAR builds the plan.
   - **Over a blueprint:** import the floor's drawing (PDF page, image or photo), optionally set its scale (tap two ends of a known length and type the distance) and trace the building outline. At the start of the scan, tap *Align blueprint*, pick a spot on the drawing, aim the crosshair at the same spot in the room and tap *Mark*; do it twice, far apart. The drawing then sits under the live map with you on it, and coverage is measured against its outline. The prompts focus on what the drawing lacks: wall materials (a photo per wall), thickness (look through door frames) and objects (walk around them).
   - Pick the focus (walls and rooms, materials, thickness, objects, photo evidence).
   - **While scanning (split screen):** the top half is the camera, with every surface the LiDAR has meshed glowing as a violet / blue wireframe with a 20 cm grid; anything not yet scanned stays plain camera. A menu switches to coverage dots (red seen once, amber fair, green good) or camera only. The bottom half sketches the floor plan live as RoomPlan finds walls (drawn in with a pen tip), over the aligned blueprint if there is one, with coverage, objects and your position. Either half can go full screen; the other shrinks to a corner window that goes back to the split view when tapped. The top bar shows coverage %, and a shutter takes extra photos. Chips hide or show object types (furniture, storage, appliances, partitions, fixtures, IT and racks, other) on the plan and in the camera mesh. The simulated scan shows the same split screen with a rendered stand-in room.
   - **Evidence:** a photo is taken automatically the first time each wall or object is squarely in view, and saved with the floor with where the camera stood. At *Finish floor* the app also saves the whole LiDAR mesh (OBJ), traces every object's real outline and height from the mesh (an L-shaped desk stays L-shaped, not a box), measures thickness at door frames and ceiling heights, and records each as a measurement. See it all under *Scan evidence* on the floor.
3. **Scan this floor.** Walk room by room with Apple's RoomPlan scanner. Press *Done with this room*, walk through the door to the next room, then press *Scan next room*. All rooms of a floor share one AR session, so they line up. Press *Finish floor* to merge them.
   - **Guidance while scanning:** a live map shows the room being scanned coloured by RoomPlan's confidence (green good, amber fair, red rescan), the rooms already finished in grey with the stitched outline, red pulsing dots at open wall ends (gaps), and where you're standing. RoomPlan's coaching (move closer, slow down, too dark…) appears as a banner. Checklists for the room (walls, closed perimeter, floor, doors and windows, scan quality) and the floor (rooms joined up, outline closed, walls measured from both sides) tell you when you're done.
   - **Wall thickness:** where you scan the rooms on both sides of a wall in one session, the app pairs the two faces and measures the thickness.
4. **Mark in AR.** This opens straight after the scan, on the same AR session.
   - **Place AP:** tap the access point. LiDAR gives its 3D position and mount height. Add a name, then type or scan the MAC or serial from the label (barcode or text). That ID is how an NMS matches the AP to its live device.
   - **Material:** tap a wall. The camera and the wall's thickness suggest a material, and you confirm it or pick another.
   - **Thickness:** at a door or window, tap one face of the wall at the frame edge, then the opposite face straight across.
   - **Measure:** tap two points. The 3D distance is saved on the floor and appears on the plan, in the report and in the DXF.
   - **LiDAR auto-measure:** reads the LiDAR scene mesh and measures wall thickness at every door and window frame (the jambs span the wall's depth) and the ceiling height of every room (mesh faces ARKit classifies as ceiling).
5. **Blueprint:** pinch to zoom around your fingers, drag to pan, and double-tap to zoom in. The buttons are fit, zoom and a layers menu (walls, doors and windows, APs, rooms, objects, dimensions, labels, grid, AP range rings, legend). Expand it to full screen for a minimap and a floor switcher. Tap any wall to set its material or thickness by hand. Turn on *Place APs by tapping the plan* to add APs without AR (less precise).
6. **Material library:** 281 materials in 14 categories (including thickness variants, industrial and warehouse, healthcare, lifts and shafts), with search and filters. Add custom materials, and export or import libraries as JSON or CSV. Each shows dB per band (2.4, 5 and 6 GHz), its sources, the ITU-R P.2040 physics reference and any published measurement. Every value can be edited per project. See [docs/materials.md](docs/materials.md).
7. **AP distances:** see every AP pair with plan and 3D distance, the walls crossed, wall loss and estimated path loss.
8. **Inventory and analysis** (on each floor): *Measurements* (gross and net area, footprint, perimeter, ceiling, volume, wall length interior/exterior, glazing ratio, wall area by material, area per AP, each with confidence and source), *Scan quality* (completeness score, gaps, unconfirmed or unmeasured walls, APs without MAC, rooms without a measured ceiling, each linking to the object), and lists of walls, rooms, doors and windows, APs and objects. The wall list has search, filters (unconfirmed, not measured, exterior, interior, low confidence, with notes, by material), sorting and multi-select bulk edit (set material, confirm, set thickness, tag). Every wall, room, opening and AP has a detail screen with all its measurements, relations, notes, photos and change history.
9. **Audit log:** every change is recorded with who and when (the surveyor name from *Site details*), per object and for the whole site.
10. **Export:** pick a preset or formats and build one zip (see [docs/sitemodel-0.1.md](docs/sitemodel-0.1.md), [docs/sitemodel-0.2.md](docs/sitemodel-0.2.md) and [docs/sitemodel-0.3.md](docs/sitemodel-0.3.md)) that you can share by AirDrop, Files, mail and so on; each file can also be shared on its own. Projects are also visible in the Files app under *On My iPhone › SiteScan*.

| Format | Contents | Opens in |
|---|---|---|
| PDF report | Cover, data quality, per-floor vector plan, key measurements with confidence, room / wall / door-and-window / AP schedules, AP pairs, materials, method, recent audit | Any PDF viewer |
| JSON (`sitemodel.json`) | Full model with per-band loss and AP pairs | Your NMS integration, scripts |
| PNG / SVG | Plan at a known px per metre, with outline, room areas and AR dimensions | OpManager, SolarWinds, Zabbix maps; browsers, Visio, Illustrator |
| DXF (R12, metres) | Walls per material layer, wall faces, doors with swings, windows, rooms with areas, outline, AR dimensions, APs | AutoCAD, BricsCAD, LibreCAD, Ekahau, Omada |
| CSV / XLSX | Schedules: floors, walls, doors and windows, rooms, APs, AP pairs, objects, dimensions, materials, audit log | Excel, Numbers, Google Sheets |
| OBJ + MTL | 3D walls with door and window holes, slabs, objects, APs | Blender, SketchUp, MeshLab |
| USDZ | Same 3D model | Quick Look, AR Quick Look, Reality Composer |
| IFC4 | Storeys, walls with openings, doors, windows, spaces, slab, objects, APs; materials, Pset_WallCommon, base quantities, Pset_SiteScan (thickness source, confidence, per-band loss) | Revit, ArchiCAD, BIMcollab Zoom, Solibri, BlenderBIM |

Not included: **DWG** is a closed format with no free writer; open the DXF in AutoCAD (or the free ODA File Converter) and save as DWG. **Ekahau `.esx`** is an unpublished project format; import the DXF or PNG into Ekahau as the floor plan and map the `WALL_*` layers to wall types.

## 4. Importing into an NMS

| Target | How |
|---|---|
| **OpManager** (and any tool that takes only a background image) | Use the *ManageEngine OpManager* export preset. Upload the floor PNG as the map, then place each AP at its pixel position from `opmanager/ap_positions.csv` (or match APs to live devices by MAC). OpManager has no public Wi-Fi floor or heatmap import, so a proper integration means a plugin or companion that reads `sitemodel.json` plus OpManager's live AP data. That's the next roadmap step. |
| **SolarWinds, Zabbix** | Same as above: PNG plus scale, and APs at x/y. Zabbix can be scripted through its API. |
| **CAD-based planners (e.g. TP-Link Omada)** | Import the DXF in **metres**. Map each `WALL_<MATERIAL>` layer to a wall type. |
| **Your own tools / heatmap engine** | Read `sitemodel.json` directly. It has walls with per-band loss, openings, APs, and precomputed AP pairs. |

## 5. Project layout

```
SiteScan.xcodeproj        Xcode 16 project (folder-synced: new files in SiteScan/ are picked up automatically)
project.yml               XcodeGen fallback
Package.swift             Swift package for the Core folder + unit tests
SiteScan/
  App/                    App entry point
  Core/                   Foundation-only logic, shared with the Swift package
    Geometry.swift          Vec2/Vec3, segments, plan frame
    SiteModel.swift         Floor, Wall, Opening, Obstacle, Room, AccessPoint, SiteProject
    Materials.swift         Material library, per-band dB, thickness scaling
    WallThickness.swift     Two-face pairing, reveal measurement
    MaterialSuggester.swift Camera labels + thickness -> ranked material guesses
    APAnalysis.swift        AP pairs, walls crossed, free-space + wall loss
    FloorOutline.swift      Rooms + walls stitched into a floor outline; scan gaps; exterior walls
    Measurements.swift      Per wall/opening/room/AP/floor measurements, each with confidence and source
    MeshAnalysis.swift      Wall thickness at door/window frames and room ceilings from the LiDAR mesh
    ScanCompleteness.swift  Room and floor checklists for guided scanning
    AuditLog.swift          Change tracking (diff of each save)
    Export/                 PlanDrawing (shared renderer input), SVG, DXF, sitemodel JSON, schedules (CSV),
                            XLSX, ZIP writer, 3D mesh + OBJ, IFC4, format checks
  Scanning/               RoomPlan capture on a shared ARSession, multi-room merge, RoomPlan -> model
  Annotate/               AR view (ARKit + SceneKit), AP / material / thickness taps, Vision classifier
  UI/                     SwiftUI screens (projects, floors, plan canvas, inspectors, materials, export, live scan map)
    Enterprise/             Inventory lists, detail screens, measurements, scan quality, audit log
  Store/                  JSON persistence in the app's Documents folder
  Export/                 PNG renderer, PDF report, USDZ (SceneKit), export bundle + in-app validator
Tests/SiteScanCoreTests/  Unit tests for Core
docs/sitemodel-0.1.md     Export format
docs/sitemodel-0.2.md     What 0.2 adds (RF, AP models, closets, cables)
docs/sitemodel-0.3.md     What 0.3 adds (buildings, floor alignment, slabs, zones)
tools/validate_exports.py Opens every exported file with independent readers
```

## 6. Limitations, guesses and things to verify

Labels: **[Limit]** a known limitation, **[Guess]** a value or behaviour chosen by reasoning (not measured or verified), **[Verify]** an API detail I couldn't compile-check.

**Accuracy and scanning**
- **[Limit]** RoomPlan is tuned for homes (roughly up to 186 m² per scan, per Apple). Large offices need several rooms per floor, and drift grows on long corridors. Check one tape-measured line per floor.
- **[Limit]** Each floor is a separate scan with its own origin. Floor elevations are typed in, and floors aren't aligned to each other horizontally.
- **[Limit]** AR marking needs the floor's scan session from the *current app run*. After the app restarts, use plan taps or re-scan. (Saving an ARWorldMap to resume later is a roadmap item.)
- **[Limit]** Glass partitions may be missed as walls entirely, because LiDAR sees through glass. Test this early.
- **[Limit]** APs above a false ceiling can't be seen. Tap where they are and correct the height.

**New scan flows**
- **[Guess]** Coverage: the LiDAR mesh is re-read about once a second and counted per 25 cm cell; under 4 samples is red, under 14 amber, more is green (weighted by the sampling stride). The scan's progress meter blends coverage with the room checklist (70/30 over a blueprint, 50/50 from scratch).
- **[Guess]** Object outlines: mesh points inside each RoomPlan box (grown 8 cm, excluding wall, floor and ceiling faces) are rasterised at 4 cm, closed, traced and simplified. The traced shape is kept only if its area is 8% to 160% of the box. Height is the 97th percentile of those points.
- **[Limit]** Blueprint alignment is a two-point similarity (scale, rotation, offset). A drawing that isn't to scale, or is skewed by a photo taken at an angle, won't line up everywhere; import the PDF where you can.
- **[Limit]** Automatic photos are half-resolution camera frames taken only while tracking is normal, at most 150 per floor, and kept in memory until *Finish floor*.
- **[Verify]** `ARCamera.projectPoint(_:orientation:viewportSize:)` and `viewMatrix(for: .portrait)` for the coloured mesh dots over RoomCaptureView. If the dots drift from the surfaces, the viewport crop differs from ARSCNView's.
- **[Verify]** Whether RoomPlan's ARSession exposes `ARMeshAnchor`s while capturing. If it doesn't, coverage falls back to where the camera has been plus RoomPlan's walls by confidence, the camera dots stay empty, and object outlines, mesh thickness and ceilings are taken later by *LiDAR auto-measure* in *Mark in AR* (which runs the mesh).
- **[Verify]** `ARFrame.raycastQuery(from:allowing:alignment:)` with the image centre (0.5, 0.5) for the alignment crosshair.
- **[Verify]** `CIContext.jpegRepresentation` with `.oriented(.right)` for upright portrait photos.
- **[Verify]** Device detection maps Vision boxes (image passed with orientation `.right`) back to sensor coordinates with `VisionGeometry.sensorPoint` and raycasts from the camera through them. If devices land beside where they are, check that mapping on a device with a QR code at a known spot.
- **[Guess]** Ceiling-device sizes (15 to 35 cm suggested as an AP) and the confidence caps per source in `DeviceFusion.cap`. Tune with real scans.

**Thickness**
- **[Limit]** RoomPlan reports zero-thickness walls. Thickness is measured by face pairing (both rooms scanned in one session), by AR reveal taps, or by LiDAR auto-measure at door and window frames. Otherwise it's the material's typical value, marked `material_default` with low confidence.
- **[Guess]** Mesh thickness uses the 2nd to 98th percentile of mesh points along each frame edge (5 cm strip). ARKit smooths sharp corners, so it can read slightly short. Both edges agreeing within 3 cm gives 0.85 confidence, one edge 0.6.

**Outline, measurements and confidence**
- **[Guess]** The outline is stitched on a raster: rooms and walls are painted, gaps up to about 0.35 m are closed, holes are filled (so courtyards count as inside), and the boundary is traced and simplified. Exterior walls are those lying on that outline.
- **[Guess]** Confidence values are hand-set rules: RoomPlan high/medium/low maps to 0.9/0.7/0.45; derived values take the lowest confidence of their inputs; values from defaults get 0.4 or less. Mesh ceilings get 0.85 when the ceiling points agree within 8 cm.
- **[Limit]** Ceiling heights without a mesh measurement are the median height of the room's walls, which RoomPlan reports up to the ceiling it saw.
- **[Guess]** Pairing thresholds: within 4° parallel, 4 to 60 cm apart, at least 30 cm overlap. Confidence values (0.8, 0.6, 0.85 and so on) are hand-picked.

**Materials and attenuation**
- **[Verify]** The glowing mesh is drawn by a transparent SceneKit view over RoomPlan's camera view, posed from the shared ARSession each frame (`UI/Scan/MeshGlow.swift`). It assumes RoomCaptureView shows the camera aspect-filled and centred, so the mesh lines up with the picture. Check on a device that the wireframe sits on the walls in both the split and full-screen layouts.
- **[Guess]** The material catalog ([docs/materials.md](docs/materials.md), [extended](docs/materials-extended.md)) has 281 materials. Its 5 GHz values follow published planning-tool defaults (Hamina, Ekahau) and 3GPP TR 38.901 where those exist. Elsewhere it uses industry-typical values, marked `IND`. 2.4 and 6 GHz are scaled with ITU-R P.2040 curves. They're planning numbers, not measurements of your building. Calibrate on site.
- **[Guess]** Linear scaling of loss with thickness (capped at 0.5× to 2×) is a planning simplification.
- **[Limit]** The default camera hint uses Apple's general image classifier, not a material model, so expect weak suggestions. Thickness is the main tie-breaker (painted concrete and painted drywall look the same). For a better hint, add a Core ML model named `MaterialClassifier` (e.g. trained on the MINC materials dataset) to the app, and it's used automatically.
- **[Guess]** "Low LiDAR confidence means glass" is a heuristic.

**AP analysis**
- **[Limit]** Walls crossed are found in 2D. Height is ignored, so a line over a low window sill still counts as crossing the wall. Cross-floor pairs count slabs only.
- **[Limit]** Estimated path loss = free-space loss + wall loss. It has no antenna pattern, transmit power or multipath. It's a planning estimate for the NMS to refine.

**Export**
- **[Limit]** DXF is R12 ASCII with no units header, so tell the importer "metres".
- **[Verify]** Export zipping uses `NSFileCoordinator`'s `.forUploading` option, the standard iOS trick for zipping without a library.

**APIs to check on first build** (most likely compile or runtime issues)
- **[Verify]** `captureView.captureSession.delegate = self` alongside `RoomCaptureViewDelegate`, for live coverage (`didUpdate`) and coaching (`didProvide instruction`). Apple's sample does this; if the live map stays empty, this is why.
- **[Verify]** Reading `ARMeshAnchor` geometry buffers (vertices, faces, classification) in `MeshSampler`.
- **[Verify]** `SCNScene.write(to:)` choosing the USDZ writer from the `.usdz` extension. If it fails, the export writes `3d/USDZ_FAILED.txt` and the OBJ and IFC models still work.
- **[Verify]** `RoomCaptureView(frame:arSession:)` and `captureSession.stop(pauseARSession: false)` (iOS 17 multi-room APIs).
- **[Verify]** `StructureBuilder(options: [.beautifyObjects]).capturedStructure(from:)` and the `CapturedStructure` properties (`walls`, `doors`, `windows`, `openings`, `floors`, `objects`, `rooms`). There's a fallback if merging fails at runtime.
- **[Verify]** `CapturedRoom.Section.Label` cases used for room names.
- **[Verify]** Continuing a paused scan: running the shared ARSession with `ARWorldTrackingConfiguration.initialWorldMap`, waiting for `.normal` tracking, then starting `RoomCaptureSession` on that ARSession keeps the relocalised coordinates (WWDC23 "Explore enhancements to RoomPlan" describes this). If the new rooms land offset from the saved ones, this is where to look.
- **[Guess]** An ARWorldMap of a large floor can be 10 to 50 MB. It is deleted when the floor scan finishes or is discarded.
- **[Verify]** Re-running the shared ARSession with an `ARWorldTrackingConfiguration` (mesh + depth) *without* reset options keeps the scan's world origin. If AP spheres don't sit where you tapped relative to the wall overlay, this is the place to look.

## 7. Roadmap

1. Field test on one real office floor against a tape measure or an existing CAD plan.
2. Save and restore ARWorldMap, so AR marking can resume after an app restart.
3. Field-check LiDAR auto-measure (mesh thickness and ceilings) against a tape measure and tune its thresholds.
4. A trained material model (Core ML).
5. NMS adapters: an OpManager companion (floor map + heatmap layer joined by AP MAC), the Zabbix API, and an Ekahau `.esx` writer.
6. An Android signal-walk app to calibrate wall losses from measurements.
