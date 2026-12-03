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
