import Foundation

/// What changed in each app version, newest first. Shown in Settings › About › What's new and
/// once after an update. Add an entry (and bump MARKETING_VERSION) with every update; the build
/// number is set automatically from the git commit count.
struct ReleaseNote: Identifiable, Hashable {
    var version: String
    var date: String
    var items: [String]
    var id: String { version }
}

enum ReleaseNotes {
    static let all: [ReleaseNote] = [
        ReleaseNote(version: "0.18.4", date: "3 Dec 2026", items: [
            "Re-scanning a floor that already has a plan no longer walks you through the new-scan setup. Re-scan offers just three choices: Add rooms, Patch a room, or Start from scratch, all using the floor's own space type.",
            "The floor's space type (Office, Warehouse, Hospital and so on) is now in Floor settings, so you change it there instead of during a scan.",
        ]),
        ReleaseNote(version: "0.18.3", date: "3 Dec 2026", items: [
            "Sites: New site is a lime button beside the title, and Restore a backup (and archived sites) are in the ⋯ menu next to it. The two mismatched buttons that floated over the list are gone.",
            "Scan: Continue is now one card with the floor's plan, its site and a resume button.",
            "Home: two tiles (New site and Scan) in one row, Sites in one card like the other lists, and the bottom of the page clears the tab bar.",
            "The demo site moved to Settings › App › Demo site, where you can open it, reset it to the original sample, or remove it.",
        ]),
        ReleaseNote(version: "0.18.2", date: "3 Dec 2026", items: [
            "New colours from deepu.live: near-black ink with neon lime as the accent, orange for attention, and sky blue, pink and violet for secondary marks. Light mode is cream with an olive-lime accent so text stays readable.",
            "Primary buttons are glossy lime with a darker lip at the bottom, and the liquid-metal SiteScan mark, the app icon, the background gradient and the 3D studio sky all match the new palette.",
        ]),
        ReleaseNote(version: "0.18.1", date: "3 Dec 2026", items: [
            "Settings: rows no longer squeeze their titles (\"Storage and backup\" was one letter per line, and one Survey row lost its title). Titles always come first; long values move onto the page instead of a pill.",
            "Settings search sits in the page and scrolls with it, instead of floating over the profile card and section names.",
            "Sites: New site and Restore are the same height, side by side.",
            "Scan tab and New scan: much less text. Only the scan mode you pick explains itself.",
            "More motion: cards rise in as a screen opens, primary buttons get a glossy sweep, numbers roll when they change, and the liquid background moves on every tab for about 20 seconds when you open it. All of it stops during scans, in Low Power Mode, when the phone is warm, with Reduce Motion, or with Background motion off.",
        ]),
        ReleaseNote(version: "0.18.0", date: "3 Dec 2026", items: [
            "A new look: deep teal with amber for attention, Syne headings and Space Mono numbers. A slow liquid gradient sits behind every screen (teal and a warm haze; pale mint-grey in light mode). Buttons, the search bar and the floating controls on plans are Liquid Glass on iOS 26, and frosted glass on earlier iOS. Cards are see-through glass with a lit edge.",
            "Settings is organised into sections (Survey, Planning, Data, App), each page into sub-sections. Every row has a one-line description and its value in a pill, a switch or a stepper on the right. Your profile card is at the top and Reset settings at the bottom; search finds any setting and shows where it lives.",
            "Scan screen: the pills and panels over the camera are solid instead of a live blur, which redrew with every camera frame. Same look, less heat.",
            "AP pairs is now AP-to-AP paths: the selected pair drawn as a ray over the floor plan, with an amber dot on each wall it crosses, its loss, the AP height and the walls in between; every pair below as a card with what it crosses and its distance; and Verify & export at the bottom.",
            "Confirm materials is laid out as a material review: walls, openings and unknown counts at the top, each wall group with its loss and confidence and a Confirm button for the suggested material, and a derived geometry card (perimeter, floor area, wall length, glazing, clear ceiling).",
            "The SiteScan mark is now liquid metal: it flows like poured chrome on Home, the welcome screens, About and What's new. The app icon matches.",
            "3D view: a studio look with a soft sky backdrop that also lights the model, sun shadows, shading where walls meet the floor, and a short glide in when it opens. New 3D, Top and Front buttons glide the camera to that view; tap again to re-centre.",
            "Settings › Power and heat › Background motion: Off, Briefly when a screen opens (default) or While the phone is cool. Motion never runs during a scan or AR screen, in Low Power Mode, once the phone is warm, or with Reduce Motion. Only Home, About and the welcome screens ever move, at up to 30 frames a second; everywhere else the gradient is drawn once and holds still.",
        ]),
        ReleaseNote(version: "0.17.0", date: "3 Dec 2026", items: [
            "Add rooms: scan a big floor over several sessions. Scan a few rooms, finish, and come back later (an hour or days) to add more. The new rooms are added to the plan; rooms already there are never replaced. A wall seen from both sessions is kept once, with its material and thickness.",
            "The floor page shows the doorways that lead to unscanned space. Pick one to start from. While you scan, the earlier rooms show faintly on the live plan once the app has lined up.",
            "Lining up tries, in order: the saved map of the area you start in (each session saves its own), doorframe QR labels seen in an earlier session, and the walls and door around the doorway you came through. If none of these is sure, you drag and turn the new rooms into place, with Snap to walls for the last few centimetres.",
            "Doorframe labels: print a sheet of QR labels from Add rooms and stick them where sessions meet. A label seen in two sessions lines them up exactly.",
            "Each session is a new version of the floor (\"Session 2: +5 rooms\"), and the Scan sessions card lists them, coloured on the plan, with how each was lined up. You can remove one session's rooms without touching the others.",
        ]),
        ReleaseNote(version: "0.16.0", date: "3 Dec 2026", items: [
            "Objects in 3D look like what they are, not boxes. Office chairs have a five-star base, seat, backrest and armrests and face their desk; desks are a top on legs (bench desks with a centre screen); sofas have cushions, back and arms; beds a headboard, pillows and duvet; round tables a pedestal; shelving open shelves; plus fridges, cookers, TVs, toilets, sinks, baths, stairs and fireplaces. Each model is stretched to the scanned size and turned the way the object faces.",
            "The mesh view is now called Real scan and is shaded properly, so the actual LiDAR shape of every chair, desk and pipe is easy to read.",
        ]),
        ReleaseNote(version: "0.15.1", date: "3 Dec 2026", items: [
            "Open offices are no longer called Dining. RoomPlan only knows home rooms, so outside Home mode rooms are named from the scanning mode and what is in them: Open office, Meeting room, Office, Parking.",
            "Desks and chairs RoomPlan missed are added from the LiDAR mesh, which marks table and seat surfaces. Long bench desks show up as long desks, each at its measured height.",
            "Office chairs face their desk, drawn as a round seat with the backrest away from the desk.",
            "APs under cable trays, on beams or on drop rods in rooms with an exposed slab are now found from the mesh as well (as suggestions to confirm).",
            "Outside the US and Canada, offices start from brick outer walls and block inner walls instead of concrete and drywall.",
            "New scanning mode: Parking lot. It asks you to pass close to each column, tilt up to the slab in each bay and scan along open sides, and starts walls as concrete, with columns and core walls as reinforced concrete.",
        ]),
        ReleaseNote(version: "0.15.0", date: "3 Dec 2026", items: [
            "Walls no longer come out of a scan as Unknown. Each wall gets a likely material straight away: the building's usual construction for outer and inner walls (from the scanning mode), adjusted by its measured thickness, windows covering it, bathrooms and kitchens, and the camera's read of the wall's own scan photo. These are suggestions until you confirm them.",
            "Confirm materials: a new screen on the floor page groups the walls (for example \"14 inner walls · Drywall\") so you confirm a whole group in one tap, or switch it to another likely material. Open a group to see each wall with its photo. The main outer and inner materials you confirm are saved for the site, so the next scan starts from them. Floors scanned earlier can fill in their unknown walls from the same screen.",
            "Sofas, beds, tables and chairs look like furniture: sofas show their back, arms and cushions (L-shaped sofas as an L), beds their headboard and pillows, round tables are round. In 3D they're built as seat, back and arms; mattress and headboard; top and legs. The back of a sofa and the head of a bed go against the nearest wall.",
            "Object outlines traced from the LiDAR mesh no longer pick up the wall behind a sofa or bed, which made them lumpy.",
        ]),
        ReleaseNote(version: "0.14.1", date: "3 Dec 2026", items: [
            "Deleting a site no longer asks you to type its name. The confirmation sheet still lists what will be removed.",
        ]),
        ReleaseNote(version: "0.14.0", date: "2 Dec 2026", items: [
            "Patch a room: re-scan one room after a change and only that room is replaced: its walls, doors, windows, objects and devices. The rest of the floor, the APs and the room's name and use stay. The scan lines up with the floor's saved map, or with the walls around the room; if it can't, nothing changes.",
            "Changed since last survey: the floor page shows what was added, removed, moved or changed between the latest survey and the one before, with a link to compare them on the plan. The export carries the same list.",
            "Ceiling construction per room (suspended tile, plasterboard, exposed slab, metal panel and more) with its loss, and the plenum depth above it.",
            "Measured slab thickness per floor. Signal through the slab uses it, and Floor settings shows the space between floors when the heights are known.",
        ]),
        ReleaseNote(version: "0.13.1", date: "2 Dec 2026", items: [
            "Fixed: a scan could stop with \"World tracking failure\" and a black camera, mostly on a re-scan that went on without lining up with the earlier scan. Tracking now starts afresh in that case, lining up gives up by itself after 30 seconds, and if tracking is still lost the room restarts once on its own.",
            "New scanning mode: Home, for houses and apartments.",
            "Deletes and resets now ask in a themed sheet that lists what will be removed.",
        ]),
        ReleaseNote(version: "0.13.0", date: "2 Dec 2026", items: [
            "AP detection evidence: an AP found in a scan keeps a close-up of the device, every sighting with how far away it was, how tightly the sightings agree (the AP is within so many centimetres), and whether it looks ceiling, wall or desk mounted and which way it faces.",
            "Printed marker labels: every AP can have a stable ID like AP-7K3M-Q9TD with a QR code. Print a sheet of labels for a floor from the AP list. A scan that reads a label matches that AP wherever it is, and the ID goes to OpManager.",
            "Composite walls: pick how a wall is built (insulated metal-stud partition, brick cavity, lead-lined, low-E glazing and more) or make your own from layers. The wall inspector draws the cross-section with each layer's loss, and the wall's loss comes from its layers.",
            "Export carries the construction layers, marker IDs, detection evidence and position uncertainty. The OpManager CSV gains Marker ID, Position within and Photo columns.",
        ]),
        ReleaseNote(version: "0.12.0", date: "2 Dec 2026", items: [
            "RF readiness for each floor: a map with every room marked ready, needs verification or incomplete, and the required actions, each opening the wall, room or AP to fix. Scan completeness and RF readiness are scored separately.",
            "Every wall thickness, material, ceiling and AP height now shows where it came from (measured, entered, confirmed, estimated or assumed) and how far off it may be. The wall inspector shows the predicted loss per band with its range.",
            "Export checks readiness first. Below 70% it warns and still lets you export; the file marks every assumed value.",
            "Scanning modes: Office, Warehouse, Data center, Hospital and Campus. Each changes what the scan asks for and what the floor needs to be RF ready.",
            "sitemodel 0.3 adds uncertainty ranges, readiness, the scanning mode and a place for RF measurements imported from other tools.",
        ]),
        ReleaseNote(version: "0.11.0", date: "2 Dec 2026", items: [
            "Re-scans keep the floor's coordinates. Each floor saves ARKit's map of the space when a scan finishes, and a re-scan lines up with it first. If it can't, the new walls are matched onto the old plan when the scan finishes. Materials, measured thickness and device decisions carry over only when the two scans line up, and the scan summary says which happened.",
            "AR marking works after the app restarts: it lines up with the floor's saved map instead of needing a fresh scan.",
            "Finishing a scan no longer freezes the screen on large floors: the plan is built in the background with a progress line, the LiDAR mesh is written to disk in pieces, and the floor is saved once.",
            "If a scan file can't be saved (a full phone, say), the scan summary says what was lost.",
            "sitemodel 0.3 export: buildings, how each floor sits in its building, the slab under each floor, and planning zones.",
        ]),
        ReleaseNote(version: "0.10.0", date: "2 Dec 2026", items: [
            "Library › Material library is now the app's own library: always there, even with no sites. Add your own materials there; new sites start with a copy, and new materials are added to existing sites too.",
            "New device and appliance catalogue in Library: about 40 common network, security, IoT, AV and power models, plus microwaves, fridges, vending machines and DECT phones, with size, mounting, PoE and what each does to Wi-Fi. Add your own, import and export.",
            "A detected device can be linked to a catalogue model from its page; the model fills in vendor, model and type.",
            "New device types: microwave oven, refrigerator and DECT / cordless phone, under Appliances.",
        ]),
        ReleaseNote(version: "0.9.0", date: "2 Dec 2026", items: [
            "New look: neutral greys with one blue accent, in light and dark, following the iPhone's appearance. New app icon.",
            "Scanning no longer freezes after a few minutes: the floor outline is built in the background, camera frames are released at once, and older scan sessions are freed.",
            "Settings is grouped into pages with search.",
            "Every finished scan saves a version straight away; the review after the scan updates it.",
            "The app version, build number and commit are shown in Settings › About, and the build number changes with every update.",
            "Network device icons on plans; materials listed per site, building and floor; swipe actions on site and floor cards.",
        ]),
        ReleaseNote(version: "0.8.0", date: "2 Dec 2026", items: [
            "IT and IoT device detection, post-scan review, 2D, 3D and mesh views, pause a scan and continue later.",
            "Heat and battery: live effects scale with the phone's temperature; the screen stays awake during scans.",
        ]),
        ReleaseNote(version: "0.7.0", date: "1 Dec 2026", items: [
            "Planning: auto-planner, channel and power plan, multi-floor stacking, high ceilings and racking.",
            "AP catalogue, RF settings, version compare, cabling and export presets.",
            "Tabs, Home, buildings, versions, settings and backup.",
        ]),
    ]

    static func note(for version: String) -> ReleaseNote? { all.first { $0.version == version } }
}
