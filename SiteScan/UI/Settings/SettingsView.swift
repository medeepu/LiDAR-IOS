import SwiftUI
import UniformTypeIdentifiers

/// Settings tab: app-wide defaults in sections (Survey, Planning, Data, App), each opening its
/// pages, and each page split into sub-sections of described rows (0.18, after Deepu's mockup).
/// A search finds any setting by name. Each site keeps its own RF settings, profiles and area
/// types (Site › RF settings); the values here are what new sites start with.
struct SettingsView: View {
    @ObservedObject private var app = AppSettingsStore.shared
    @State private var query = ""
    @State private var confirmReset = false

    var body: some View {
        Group {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                SettingsHeader(title: "Settings", subtitle: subtitle)
                SettingsSearchField(text: $query)
                NavigationLink { SettingsPageView(page: .profile) } label: { profileCard }
                    .buttonStyle(TactileStyle(scale: 0.99))
                ForEach(Array(SettingsGroup.allCases.enumerated()), id: \.element) { gi, group in
                    SettingsSection(group.title, index: gi + 1) {
                        ForEach(group.pages) { page in
                            NavigationLink { SettingsPageView(page: page) } label: { SettingsRow(page: page, value: summary(page)) }
                                .buttonStyle(TactileStyle(scale: 0.99))
                        }
                    }
                }
                DestructiveOutlineButton(title: "Reset settings to defaults", symbol: "arrow.counterclockwise") { confirmReset = true }
            } else {
                SettingsHeader(title: "Settings", subtitle: subtitle)
                SettingsSearchField(text: $query)
                let hits = SettingsSearch.matches(query)
                if hits.isEmpty {
                    Text("No setting matches “\(query)”.").font(Theme.body).foregroundStyle(Theme.textDim)
                        .frame(maxWidth: .infinity, alignment: .leading).softSurface()
                } else {
                    SettingsSection("\(hits.count) result\(hits.count == 1 ? "" : "s")") {
                        ForEach(hits) { hit in
                            NavigationLink { SettingsPageView(page: hit.page) } label: {
                                HStack(spacing: 12) {
                                    SettingsIcon(page: hit.page)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(hit.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                                        Text("\(hit.page.group.title) › \(hit.page.title)").font(Theme.caption).foregroundStyle(Theme.textDim)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textFaint)
                                }
                                .padding(.horizontal, 16).padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TactileStyle(scale: 0.99))
                        }
                    }
                }
            }
        }
        .settingsPage(animated: true)
        .navigationTitle("Settings")
        // The page draws its own title and search, so the empty bar is hidden (it used to leave a
        // blank strip at the top with the search drawer floating over the content).
        .toolbar(.hidden, for: .navigationBar)
        .confirmSheet(isPresented: $confirmReset) {
            ConfirmSpec(title: "Reset all settings?", message: "Every setting goes back to its default, except your name and company. Sites are not changed.",
                        confirmLabel: "Reset settings", symbol: "arrow.counterclockwise", tone: .caution) {
                app.resetToDefaults()
            }
        }
    }

    private var subtitle: String {
        let c = app.settings.company.trimmingCharacters(in: .whitespaces)
        return c.isEmpty ? "App-wide defaults · new sites start from these" : "\(c) · app-wide defaults"
    }

    private var profileCard: some View {
        let name = app.settings.surveyorName.trimmingCharacters(in: .whitespaces)
        let initials = name.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined().uppercased()
        return HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.pill)
                if initials.isEmpty {
                    Image(systemName: "person.fill").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.onPill)
                } else {
                    Text(initials).font(Theme.title(19)).foregroundStyle(Theme.onPill)
                }
            }
            .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(name.isEmpty ? "Add your name" : name).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                Text("\(UIDevice.current.model) · \(ScanSupport.isSupported ? "LiDAR ready" : (ScanSupport.isSimulator ? "Demo mode" : "No LiDAR"))")
                    .font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
            }
            Spacer(minLength: 8)
            ValuePill(text: "v\(AppInfo.version)")
        }
        .padding(16)
        .softSurface(padding: 0)
    }

    /// The current value shown on a page's row, where one value says enough.
    private func summary(_ page: SettingsPage) -> String? {
        // Only short values go in the pill; long ones ("After each saved version") are on the page.
        guard let v = fullSummary(page), v.count <= 14 else { return nil }
        return v
    }

    private func fullSummary(_ page: SettingsPage) -> String? {
        let s = app.settings
        switch page {
        case .general: return s.units.label
        case .scanning: return s.defaultScanMode.title
        case .power: return s.powerMode.label
        case .detection: return s.detectionMode.label
        case .rf: return s.defaultCountry
        case .storage: return s.autoBackup.label
        case .about: return AppInfo.version
        default: return nil
        }
    }
}

/// Groups on the Settings root page.
enum SettingsGroup: String, CaseIterable, Identifiable {
    case survey, planning, data, app
    var id: String { rawValue }
    var title: String {
        switch self {
        case .survey: return "Survey"
        case .planning: return "Planning"
        case .data: return "Data"
        case .app: return "App"
        }
    }
    var pages: [SettingsPage] {
        switch self {
        case .survey: return [.scanning, .power, .detection]
        case .planning: return [.accessPoints, .rf, .cabling]
        case .data: return [.scanData, .export, .storage]
        case .app: return [.general, .demo, .about]
        }
    }
}

/// One page of Settings.
enum SettingsPage: String, CaseIterable, Identifiable {
    case profile, general, scanning, power, detection, scanData, accessPoints, export, storage, rf, cabling, demo, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .profile: return "Profile"
        case .general: return "General"
        case .scanning: return "Scanning"
        case .power: return "Power and heat"
        case .detection: return "Device detection"
        case .scanData: return "Scan data and views"
        case .accessPoints: return "Access point defaults"
        case .export: return "Export"
        case .storage: return "Storage and backup"
        case .rf: return "RF planning"
        case .cabling: return "Cabling"
        case .demo: return "Demo site"
        case .about: return "About"
        }
    }

    /// The section the page sits in.
    var group: SettingsGroup {
        SettingsGroup.allCases.first { $0.pages.contains(self) } ?? .app
    }

    /// One line under the page's name.
    var blurb: String {
        switch self {
        case .profile: return "Your name and company"
        case .general: return "Units, dates and appearance"
        case .scanning: return "Default scan, focus and versions"
        case .power: return "Live effects, screen and motion"
        case .detection: return "Devices found while scanning"
        case .scanData: return "What scans keep, plan views"
        case .accessPoints: return "Hardware, naming and checks"
        case .export: return "Formats, contents and presets"
        case .storage: return "Backups, photos and space"
        case .rf: return "Country, catalogue and targets"
        case .cabling: return "Cable, loops and length limits"
        case .demo: return "Sample two-floor office"
        case .about: return "Version, build and formats"
        }
    }

    var symbol: String {
        switch self {
        case .profile: return "person.crop.circle"
        case .general: return "gearshape"
        case .scanning: return "viewfinder"
        case .power: return "thermometer.medium"
        case .detection: return "dot.viewfinder"
        case .scanData: return "square.3.layers.3d"
        case .accessPoints: return "wifi.router"
        case .export: return "square.and.arrow.up"
        case .storage: return "externaldrive"
        case .rf: return "antenna.radiowaves.left.and.right"
        case .cabling: return "cable.connector"
        case .demo: return "building.2"
        case .about: return "info.circle"
        }
    }

    /// The settings on the page, by the names shown there (for search).
    var items: [String] {
        switch self {
        case .profile: return ["Your name", "Company", "Surveyor"]
        case .general: return ["Units", "Metres", "Feet", "Date format", "Appearance", "Dark mode", "Light mode", "Language"]
        case .scanning: return ["Default scan", "Default focus", "Save a version when a scan finishes", "Haptics", "Vibration"]
        case .power: return ["Live effects", "Battery saver", "Keep screen awake", "Auto-Lock", "Heat", "Thermal", "Battery",
                                "Background motion", "Animation", "Liquid glass", "Gradient", "Look"]
        case .detection: return ["Detect devices", "Confidence", "Photo of each new device", "Review devices and data after each scan",
                                 "On the blueprint when confirmed", "Detection model", "Core ML", "What can be detected", "IoT", "Cameras"]
        case .scanData: return ["What a scan keeps", "Retention", "Open plans in", "2D layers", "3D layers", "Layers"]
        case .accessPoints: return ["Preferred vendor", "Preferred model", "Mounting", "Mount height", "Name pattern", "AP naming",
                                    "Ask for a mount photo"]
        case .export: return ["Default formats", "Plan images", "Pixels per metre", "Include photos", "Include raw RoomPlan files",
                              "Default preset", "Export presets", "OpManager"]
        case .storage: return ["Automatic backup", "Backups per site", "Photo size", "Photo quality", "Photos and meshes per version",
                               "Backups", "Storage", "Free space"]
        case .rf: return ["Country for new sites", "Regulatory domain", "AP catalogue", "Favourites", "Requirement profiles",
                          "Area types", "Channels", "EIRP"]
        case .cabling: return ["Cable type", "Service loop", "Patch cords", "Tray height", "Warn from", "Permanent link limit",
                               "Channel limit", "90 m", "100 m"]
        case .demo: return ["Demo site", "Sample office", "Sample data", "Open demo site", "Reset demo site", "Remove demo site", "Training"]
        case .about: return ["Version", "Build number", "Commit", "What's new", "Changelog", "Release notes", "Site model format", "Backup format", "Reset settings to defaults"]
        }
    }
}

/// Settings search: page titles and the setting names on each page.
enum SettingsSearch {
    struct Hit: Identifiable {
        var page: SettingsPage
        var title: String
        var id: String { page.rawValue + "|" + title }
    }

    static func matches(_ query: String) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        var out: [Hit] = []
        for page in SettingsPage.allCases {
            if page.title.localizedCaseInsensitiveContains(q) { out.append(Hit(page: page, title: page.title)) }
            for item in page.items where item.localizedCaseInsensitiveContains(q) { out.append(Hit(page: page, title: item)) }
        }
        return out
    }
}

/// Small rounded icon used on the Settings rows.
struct SettingsIcon: View {
    let page: SettingsPage
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Image(systemName: page.symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: 30, height: 30)
            .background(shape.fill(LinearGradient(colors: [tint.opacity(0.78), tint], startPoint: .top, endPoint: .bottom)))
            .glassRim(shape)
    }

    /// A small family of tints from the brand palette, so the list is easy to scan by colour.
    private var tint: Color {
        switch page {
        case .profile, .scanning, .rf, .about: return Theme.accent
        case .power: return Theme.warn
        case .detection, .cabling: return Theme.sea
        case .scanData, .export, .demo: return Theme.clay
        case .accessPoints: return Theme.violet
        case .general, .storage: return Color(hex: "#64748B")
        }
    }
}

private struct SettingsRow: View {
    let page: SettingsPage
    var value: String?
    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(page: page)
            VStack(alignment: .leading, spacing: 2) {
                Text(page.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(page.blurb).font(.system(size: 13)).foregroundStyle(Theme.textDim).lineLimit(2)
            }
            .frame(minWidth: 130, alignment: .leading)
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let value { ValuePill(text: value, maxWidth: 120) }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// What the Demo site page is asking to confirm.
enum DemoAction: String, Identifiable {
    case reset, remove
    var id: String { rawValue }
}

/// One Settings page: a header with where it sits, then sub-sections of described rows.
struct SettingsPageView: View {
    let page: SettingsPage
    @EnvironmentObject private var store: ProjectStore
    @EnvironmentObject private var router: AppRouter
    @State private var confirmDemo: DemoAction?
    @ObservedObject private var app = AppSettingsStore.shared
    @ObservedObject private var power = PowerMonitor.shared
    @State private var confirmReset = false
    @State private var heightText = ""

    var body: some View {
        Group {
            SettingsHeader(title: page.title, subtitle: page == .profile ? "Settings › Profile" : "Settings › \(page.group.title) · \(page.blurb)")
            content
        }
        .settingsPage()
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { Text("") } }
        .onAppear { heightText = String(format: "%.2f", DisplayUnits.fromMetres(app.settings.apMountHeightM)) }
        .confirmSheet(item: $confirmDemo) { action in
            switch action {
            case .reset:
                return ConfirmSpec(title: "Reset the demo site?", message: "Your changes to the sample office are lost and it goes back to the original. Other sites are not changed.",
                            confirmLabel: "Reset demo site", symbol: "arrow.counterclockwise", tone: .caution) {
                    store.resetDemoSite()
                    Haptics.success()
                }
            case .remove:
                return ConfirmSpec(title: "Remove the demo site?", message: "The sample office is deleted from this phone. You can add it again here at any time.",
                            confirmLabel: "Remove demo site") {
                    if let d = store.demoSite { store.delete(d.id) }
                }
            }
        }
        .confirmSheet(isPresented: $confirmReset) {
            ConfirmSpec(title: "Reset all settings?", message: "Every setting goes back to its default, except your name and company. Sites are not changed.",
                        confirmLabel: "Reset settings", symbol: "arrow.counterclockwise", tone: .caution) {
                app.resetToDefaults()
                heightText = String(format: "%.2f", DisplayUnits.fromMetres(app.settings.apMountHeightM))
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .profile:
            SettingsSection("You", note: "Your name goes into every change in the audit log and every saved version, and on PDF reports with the company.") {
                TextFieldRow(title: "Name", detail: "Shown on versions and the audit log", placeholder: "Your name", text: app.binding(\.surveyorName))
                    .textContentType(.name)
                TextFieldRow(title: "Company", detail: "Shown on PDF reports", placeholder: "Company", text: app.binding(\.company))
                    .textContentType(.organizationName)
            }

        case .general:
            SettingsSection("Units and dates", note: "Screens and PDF reports use these; exported data files always use metres and ISO dates, as NMS and CAD tools expect.") {
                PickerRow(title: "Measurement units", detail: "Lengths, areas and heights on screen",
                          selection: app.binding(\.units), options: UnitSystem.allCases) { $0.label }
                PickerRow(title: "Date format", detail: "Example: \(DisplayDates.dateTime(Date()))",
                          selection: app.binding(\.dateFormat), options: DateFormatChoice.allCases) { $0.label }
            }
            SettingsSection("Display", note: "SiteScan is in English only for now; once it's translated, the language follows your iPhone's settings.") {
                PickerRow(title: "Appearance", detail: "Light, dark or match the iPhone",
                          selection: app.binding(\.appearance), options: AppearanceMode.allCases) { $0.label }
                SettingRow("Language", detail: "Follows the iPhone once translated") { ValueText(text: "English", tint: Theme.textDim) }
            }

        case .scanning:
            SettingsSection("New scans") {
                PickerRow(title: "Default scan", detail: "What the New Scan sheet starts with",
                          selection: app.binding(\.defaultScanMode), options: ScanMode.allCases) { $0.title }
                LinkRow(title: "Default focus", detail: "What the scan coach asks you to capture",
                        value: app.settings.defaultFocus.isEmpty ? "Mode default" : "\(app.settings.defaultFocus.count) of \(ScanFocus.allCases.count)") {
                    FocusPicker(focus: app.binding(\.defaultFocus))
                }
            }
            SettingsSection("When a scan finishes") {
                ToggleRow(title: "Save a version", detail: "Keeps a numbered version of the floor", isOn: app.binding(\.autoVersionOnScan))
                ToggleRow(title: "Haptics", detail: "Taps and ticks while scanning and editing", isOn: app.binding(\.haptics))
            }

        case .power:
            SettingsSection("Live effects", note: "Automatic shows the full mesh glow while the phone is cool, then lowers frame rates as it warms, and switches the glow off when it's hot. None of this changes what a scan measures.") {
                PickerRow(title: "Live effects", detail: "Mesh glow, coverage and plan sketch",
                          selection: app.binding(\.powerMode), options: PowerMode.allCases) { $0.label }
                SettingRow("Phone now", detail: power.lowPowerMode ? "Low Power Mode is on" : "Heat and effects tier") {
                    ValueText(text: "\(power.thermal.label) · \(power.tier.label)", tint: power.thermal == .nominal ? Theme.accent : Theme.warn)
                }
            }
            SettingsSection("Screen", note: "A screen kept awake uses some battery; the camera and LiDAR only run while a scan or AR screen is open.") {
                PickerRow(title: "Keep screen awake", detail: "Stops Auto-Lock while you survey",
                          selection: app.binding(\.keepAwake), options: KeepAwake.allCases) { $0.label }
            }
            SettingsSection("Look", note: "The flowing background and the liquid-metal logo on Home and About, at up to 30 frames a second. Only while the phone is Cool, effects are full, Low Power Mode and Reduce Motion are off and no scan is open; otherwise it is drawn once and holds still.") {
                PickerRow(title: "Background motion", detail: "Moving gradient and logo",
                          selection: app.binding(\.ambientMotion), options: AmbientMotion.allCases) { $0.label }
                SettingRow("Moving now", detail: "Checked against heat and power") { ValueText(text: ambientNow, tint: Theme.textDim) }
            }

        case .detection:
            SettingsSection("While scanning", note: detectionFooter) {
                PickerRow(title: "Detect devices", detail: "APs, cameras, racks and IoT",
                          selection: app.binding(\.detectionMode), options: DetectionMode.allCases) { $0.label }
                StepperRow(title: "Confidence threshold", detail: "Hide detections below this",
                           value: "\(Int((app.settings.detectionMinConfidence * 100).rounded()))%",
                           number: app.binding(\.detectionMinConfidence), range: 0.2...0.9, step: 0.05)
                ToggleRow(title: "Photo of each new device", detail: "At most 40 per scan (live detection only)", isOn: app.binding(\.detectionPhotos))
                    .disabled(app.settings.detectionMode != .live)
            }
            SettingsSection("After a scan") {
                ToggleRow(title: "Review devices and data", detail: "Opens the review when a scan finishes", isOn: app.binding(\.reviewAfterScan))
                LinkRow(title: "On the blueprint when confirmed", detail: "Device types drawn on plans and exports",
                        value: app.settings.devicePlanFamilies.count == DeviceFamily.allCases.count ? "All types"
                            : "\(app.settings.devicePlanFamilies.count) of \(DeviceFamily.allCases.count)") { DevicePlanFamiliesView() }
            }
            SettingsSection("Model") {
                LinkRow(title: "Detection model", detail: "Your team's own Core ML model", value: DeviceModelStore.installedName ?? "None") { DetectionModelView() }
                LinkRow(title: "What can be detected", detail: "Types and how each is found") { DetectionInfoView() }
            }

        case .scanData:
            SettingsSection("What a scan keeps", note: "The review after a scan starts with these choices, and they apply when the review is skipped.") {
                LinkRow(title: "Retention", detail: "Photos, meshes and raw RoomPlan files",
                        value: app.settings.retention.keepsEverything ? "Everything" : "Your choice") { RetentionDefaultsView() }
            }
            SettingsSection("Views", note: "Each plan can switch between 2D, 3D and the LiDAR mesh and change its layers; these are what it opens with.") {
                PickerRow(title: "Open plans in", detail: "2D plan, 3D model or real scan",
                          selection: app.binding(\.views.defaultMode), options: PlanViewMode.allCases) { $0.title }
                LinkRow(title: "2D layers", detail: "What the plan shows",
                        value: "\(app.settings.views.plan.count) of \(ViewLayer.layers2D.count)") { ViewLayersSettingsView(is3D: false) }
                LinkRow(title: "3D layers", detail: "What the 3D model shows",
                        value: "\(app.settings.views.model.count) of \(ViewLayer.layers3D.count)") { ViewLayersSettingsView(is3D: true) }
            }

        case .accessPoints:
            SettingsSection("Hardware", note: "New APs start with these.") {
                TextFieldRow(title: "Preferred vendor", detail: "First in the catalogue picker", placeholder: "Any", text: app.binding(\.apVendor))
                TextFieldRow(title: "Preferred model", detail: "Used for new APs", placeholder: "Any", text: app.binding(\.apModel))
                PickerRow(title: "Mounting", detail: "Ceiling, wall or desk",
                          selection: app.binding(\.apMounting), options: Mounting.allCases) { $0.label }
                SettingRow("Mount height", detail: "For APs placed by tapping the plan") {
                    HStack(spacing: 4) {
                        TextField(DisplayUnits.lengthUnit, text: $heightText)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 64)
                            .font(.custom("SpaceMono-Bold", size: 14, relativeTo: .body)).foregroundStyle(Theme.accent)
                            .onSubmit(saveHeight)
                            .onChange(of: heightText) { _, _ in saveHeight() }
                        Text(DisplayUnits.lengthUnit).font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                }
            }
            SettingsSection("Naming", note: "Tokens: {site} {building} {floor} {level} {n} {nn} {nnn}.") {
                TextFieldRow(title: "Name pattern", detail: "How new APs are named", text: app.binding(\.apNamePattern))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SettingRow("Example", detail: "Level 2, seventh AP") {
                    ValuePill(text: APNaming.name(pattern: app.settings.apNamePattern, site: "HQ", building: "Block B",
                                                  floor: "Level 2", level: 2, index: 7))
                }
            }
            SettingsSection("Checks", note: "An AP without a mount photo shows under Needs attention when the photo is asked for.") {
                ToggleRow(title: "Ask for a mount photo", detail: "Before an AP counts as complete", isOn: app.binding(\.requireMountPhoto))
            }

        case .export:
            SettingsSection("Formats and contents", note: "The Export screen starts with the default preset, or with these choices when there is none.") {
                LinkRow(title: "Default formats", detail: "sitemodel, DXF, IFC, PDF, CSV and more",
                        value: app.settings.exportFormats.isEmpty ? "All" : "\(app.settings.exportFormats.count) of \(ExportFormat.allCases.count)") {
                    ExportFormatPicker(formats: app.binding(\.exportFormats))
                }
                StepperRow(title: "Plan image detail", detail: "Pixels per metre in PNG and PDF plans",
                           value: "\(Int(app.settings.exportPxPerM)) px/m", number: app.binding(\.exportPxPerM), range: 10...200, step: 10)
                ToggleRow(title: "Include photos", detail: "Wall, AP and device photos", isOn: app.binding(\.exportIncludePhotos))
                ToggleRow(title: "Include raw RoomPlan files", detail: "For re-processing later", isOn: app.binding(\.exportIncludeRawScans))
            }
            SettingsSection("Presets", note: "Save your own presets from the Export screen.") {
                PickerRow(title: "Default preset", detail: "What Export opens with",
                          selection: app.binding(\.defaultExportPresetId), options: [String?.none] + app.settings.exportPresets.map { Optional($0.id) }) { id in
                    id.flatMap { i in app.settings.exportPresets.first { $0.id == i }?.name } ?? "None"
                }
                ForEach(app.settings.customExportPresets) { p in
                    SettingRow(p.name, detail: "\(p.formats.count) formats") {
                        Button(role: .destructive) { deletePreset(p.id) } label: {
                            Image(systemName: "trash").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.bad)
                        }
                        .buttonStyle(TactileStyle(scale: 0.9))
                        .accessibilityLabel("Delete \(p.name)")
                    }
                }
            }

        case .storage:
            SettingsSection("Backups", note: "Backups go to On My iPhone › SiteScan › Backups in the Files app.") {
                PickerRow(title: "Automatic backup", detail: "When a site is backed up",
                          selection: app.binding(\.autoBackup), options: AutoBackup.allCases) { $0.label }
                IntStepperRow(title: "Backups per site", detail: "Older ones are removed", value: "\(app.settings.keepBackupsPerSite)",
                              number: app.binding(\.keepBackupsPerSite), range: 1...50)
                RouteRow(title: "Backups", detail: "Make, share or restore", route: AppRoute.backups)
            }
            SettingsSection("Photos", note: "Medium is sharp enough for labels and serials at about a quarter of the full size.") {
                PickerRow(title: "Photo size", detail: "Longest edge of new photos",
                          selection: app.binding(\.photoSize), options: PhotoSize.allCases) { $0.label }
                StepperRow(title: "Photo quality", detail: "JPEG quality of new photos",
                           value: "\(Int((app.settings.photoQuality * 100).rounded()))%", number: app.binding(\.photoQuality), range: 0.5...1, step: 0.05)
            }
            SettingsSection("Space", note: "Older versions always keep their plan; when a limit is set, Storage can free the photos and meshes only they use.") {
                IntStepperRow(title: "Photos and meshes per version", detail: app.settings.keepMediaVersions == 0 ? "Kept for every version" : "Kept for the newest versions",
                              value: app.settings.keepMediaVersions == 0 ? "All" : "\(app.settings.keepMediaVersions)",
                              number: app.binding(\.keepMediaVersions), range: 0...50)
                RouteRow(title: "Storage", detail: "What SiteScan uses, and free space", route: AppRoute.storage)
            }

        case .rf:
            SettingsSection("Regulatory", note: "A new site takes this country's channels, widths and power limits. \(Regulatory.caveat)") {
                PickerRow(title: "Country for new sites", detail: "Channels, DFS and EIRP limits",
                          selection: app.binding(\.defaultCountry), options: Regulatory.domains.map(\.code)) { code in
                    Regulatory.domains.first { $0.code == code }?.name ?? code
                }
            }
            SettingsSection("Catalogue and targets", note: "Change bands, channels, DFS and targets per site under the site's RF settings.") {
                RouteRow(title: "AP catalogue", detail: "Models, antennas and favourites",
                         value: "\(APCatalogStore.shared.models.count) models", route: LibraryRoute.catalog)
                RouteRow(title: "Requirement profiles", detail: "Signal, SNR and capacity targets", route: LibraryRoute.profiles)
                RouteRow(title: "Area types", detail: "Office, warehouse, outdoor and more", route: LibraryRoute.areaTypes)
            }

        case .cabling:
            SettingsSection("Cable", note: "New cable runs start with these. Tray height is used when a floor has no ceiling height.") {
                TextFieldRow(title: "Cable type", detail: "Shown on the cable schedule", text: app.binding(\.cableType))
                StepperRow(title: "Service loop", detail: "Slack left at each end", value: "\(Int(app.settings.cableSlackM)) m",
                           number: app.binding(\.cableSlackM), range: 0...20, step: 1)
                StepperRow(title: "Patch cords", detail: "Allowance at both ends", value: "\(Int(app.settings.cablePatchAllowanceM)) m",
                           number: app.binding(\.cablePatchAllowanceM), range: 0...10, step: 1)
                StepperRow(title: "Tray height", detail: "When the ceiling is unknown", value: String(format: "%.1f m", app.settings.cableTrayHeightM),
                           number: app.binding(\.cableTrayHeightM), range: 2...12, step: 0.5)
            }
            SettingsSection("Length limits", note: "The standard (TIA-568, ISO 11801) is 90 m permanent link and 100 m channel; change them only for house rules or a different medium.") {
                StepperRow(title: "Warn from", detail: "Runs this long are flagged", value: "\(Int(app.settings.cableWarnM)) m",
                           number: app.binding(\.cableWarnM), range: 10...max(10, app.settings.cableLinkLimitM), step: 5)
                StepperRow(title: "Permanent link limit", detail: "Route plus service loop", value: "\(Int(app.settings.cableLinkLimitM)) m",
                           number: app.binding(\.cableLinkLimitM),
                           range: min(max(10, app.settings.cableWarnM), max(10, app.settings.cableChannelLimitM))...max(10, app.settings.cableChannelLimitM), step: 5)
                StepperRow(title: "Channel limit", detail: "Whole channel with patch cords", value: "\(Int(app.settings.cableChannelLimitM)) m",
                           number: app.binding(\.cableChannelLimitM), range: min(max(10, app.settings.cableLinkLimitM), 150)...150, step: 5)
                if app.settings.cableLinkLimitM != 90 || app.settings.cableChannelLimitM != 100 || app.settings.cableWarnM != 80 {
                    Button {
                        app.settings.cableWarnM = 80; app.settings.cableLinkLimitM = 90; app.settings.cableChannelLimitM = 100
                    } label: {
                        SettingRow("Use the standard limits", detail: "80, 90 and 100 m") {
                            Image(systemName: "arrow.uturn.backward").foregroundStyle(Theme.accent)
                        }
                    }
                    .buttonStyle(TactileStyle(scale: 0.99))
                }
            }

        case .demo:
            let demo = store.demoSite
            SettingsSection("Sample office", note: "A two-floor office with walls, materials, access points and devices, for training and for trying features without scanning. It is an ordinary site: changes stay until you reset it.") {
                SettingRow("Demo site", detail: demo.map { "\(FloorVersioning.plural($0.floors.count, "floor")) · updated \($0.updatedAt.formatted(.relative(presentation: .named)))" } ?? "Not on this phone") {
                    ValuePill(text: demo == nil ? "Not added" : "Added")
                }
                Button {
                    Haptics.tap()
                    router.openSite(store.openDemoSite())
                } label: {
                    SettingRow(demo == nil ? "Add and open" : "Open demo site", detail: "Shows it on the Sites tab") {
                        Image(systemName: "arrow.up.forward").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                    }
                }
                .buttonStyle(TactileStyle(scale: 0.99))
                if demo != nil {
                    Button { confirmDemo = .reset } label: {
                        SettingRow("Reset demo site", detail: "Back to the original sample") {
                            Image(systemName: "arrow.counterclockwise").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.warn)
                        }
                    }
                    .buttonStyle(TactileStyle(scale: 0.99))
                    Button { confirmDemo = .remove } label: {
                        SettingRow("Remove demo site", detail: "Deletes it from this phone") {
                            Image(systemName: "trash").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.bad)
                        }
                    }
                    .buttonStyle(TactileStyle(scale: 0.99))
                }
            }

        case .about:
            LiquidBrandHeader(subtitle: "Version \(AppInfo.version) · build \(AppInfo.build)")
                .softSurface(padding: 0)
            SettingsSection("This build") {
                SettingRow("Version", detail: "App version") { ValuePill(text: AppInfo.version) }
                SettingRow("Build", detail: "Counts every commit") { ValueText(text: AppInfo.build) }
                if let c = AppInfo.commit { SettingRow("Commit", detail: "Source it was built from") { ValueText(text: c, tint: Theme.textDim) } }
                if let d = AppInfo.builtAt { SettingRow("Built", detail: "Build time (UTC)") { ValueText(text: d, tint: Theme.textDim) } }
                LinkRow(title: "What's new", detail: "Changes in each version") { WhatsNewView() }
            }
            SettingsSection("Formats") {
                SettingRow("Site model format", detail: "What OpManager imports") { ValueText(text: SiteModelExporter.schema) }
                SettingRow("Backup format", detail: ".sitescan files") { ValueText(text: "\(BackupManifest.formatName) v\(BackupManifest.currentVersion)", tint: Theme.textDim) }
            }
            DestructiveOutlineButton(title: "Reset settings to defaults", symbol: "arrow.counterclockwise") { confirmReset = true }
        }
    }

    private func deletePreset(_ id: String) {
        app.settings.customExportPresets.removeAll { $0.id == id }
        if app.settings.defaultExportPresetId == id { app.settings.defaultExportPresetId = nil }
    }

    private func saveHeight() {
        if let v = Double(heightText.replacingOccurrences(of: ",", with: ".")), v > 0, v < 60 {
            app.settings.apMountHeightM = DisplayUnits.toMetres(v)
        }
    }
}

extension SettingsPageView {
    /// Whether the ambient look may move right now, and if not, why.
    fileprivate var ambientNow: String {
        if app.settings.ambientMotion == .off { return "Off" }
        if UIAccessibility.isReduceMotionEnabled { return "No · Reduce Motion" }
        if power.lowPowerMode { return "No · Low Power Mode" }
        if power.thermal != .nominal { return "No · phone is \(power.thermal.label.lowercased())" }
        if power.tier != .full { return "No · \(power.tier.label.lowercased())" }
        return "Yes"
    }

    fileprivate var detectionFooter: String {
        switch app.settings.detectionMode {
        case .off:
            return "Nothing is detected. Devices can still be added by hand on each floor."
        case .afterScan:
            return "Racks, TVs and small devices under the ceiling are found once, from RoomPlan and the LiDAR mesh, when the scan finishes. No extra camera work, so no extra heat."
        case .live:
            return "Also reads labels, QR codes and barcodes (and runs the detection model, if one is added) on one camera frame every 1 s while the phone is cool and every 2.5 s when warm, on a low-priority background queue. It pauses when the phone is hot or in Battery saver, and the scan itself is never slowed. Typical extra load is a few percent of the processor."
        }
    }
}

/// Settings › 2D or 3D layers.
private struct ViewLayersSettingsView: View {
    @ObservedObject private var app = AppSettingsStore.shared
    let is3D: Bool

    var body: some View {
        Form {
            Section {
                ForEach(is3D ? ViewLayer.layers3D : ViewLayer.layers2D) { l in
                    Toggle(l.title, isOn: Binding(get: { (is3D ? app.settings.views.model : app.settings.views.plan).contains(l) },
                                                  set: { on in
                                                      if is3D { if on { app.settings.views.model.insert(l) } else { app.settings.views.model.remove(l) } }
                                                      else { if on { app.settings.views.plan.insert(l) } else { app.settings.views.plan.remove(l) } }
                                                  }))
                }
            } footer: {
                Text(is3D ? "The 3D model is built from the plan: walls in their material colours, doors, windows, objects, APs and devices. Cut walls at 1.2 m shows it like a dollhouse."
                          : "Plans open with these layers. Each plan's layer button can change them for the moment, or save them as the new default.")
            }
            .listRowBackground(Theme.glassFill)
            Section {
                ForEach(ObjectGroup.allCases) { g in
                    Toggle(g.title, isOn: Binding(get: { !app.settings.views.hiddenGroups.contains(g) },
                                                  set: { on in if on { app.settings.views.hiddenGroups.remove(g) } else { app.settings.views.hiddenGroups.insert(g) } }))
                }
            } header: { Text("Object types") }
            .listRowBackground(Theme.glassFill)
            Section {
                ForEach(DeviceFamily.allCases) { f in
                    Toggle(f.title, isOn: Binding(get: { !app.settings.views.hiddenDeviceFamilies.contains(f) },
                                                  set: { on in if on { app.settings.views.hiddenDeviceFamilies.remove(f) } else { app.settings.views.hiddenDeviceFamilies.insert(f) } }))
                }
            } header: { Text("Device types") }
            .listRowBackground(Theme.glassFill)
            Section {
                Button("Reset to the standard layers") {
                    if is3D { app.settings.views.model = ViewPrefs.defaultModel } else { app.settings.views.plan = ViewPrefs.defaultPlan }
                }
            }
            .listRowBackground(Theme.glassFill)
        }
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle(is3D ? "3D layers" : "2D layers")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings › Device detection › On the blueprint: which device types are drawn on the plan and
/// in plan exports when confirmed. Each device can still be kept or left off on its own.
struct DevicePlanFamiliesView: View {
    @ObservedObject private var app = AppSettingsStore.shared

    var body: some View {
        Form {
            Section {
                ForEach(DeviceFamily.allCases) { f in
                    Toggle(isOn: Binding(get: { app.settings.devicePlanFamilies.contains(f) },
                                         set: { on in if on { app.settings.devicePlanFamilies.insert(f) } else { app.settings.devicePlanFamilies.remove(f) } })) {
                        Label(f.title, systemImage: f.symbol)
                    }
                }
            } footer: {
                Text("When you confirm a device of a type that is on here, it is kept as a marking on the 2D plan, the 3D model and the PNG, SVG, DXF and PDF exports. Types that are off stay in the device list and the device schedule but aren't drawn. You can change any single device in the review or on the device's page.")
            }
            .listRowBackground(Theme.glassFill)
        }
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle("On the blueprint")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings › Detection model: import a team-trained Core ML model.
private struct DetectionModelView: View {
    @State private var importing = false
    @State private var status: String?
    @State private var busy = false
    @State private var name = DeviceModelStore.installedName

    var body: some View {
        Form {
            Section {
                LabeledContent("Installed", value: name ?? "None")
                Button(name == nil ? "Import a model…" : "Replace the model…") { importing = true }
                    .disabled(busy)
                if name != nil {
                    Button("Remove the model", role: .destructive) {
                        DeviceModelStore.remove()
                        name = nil
                        status = "Removed. Detection uses labels, codes, RoomPlan and LiDAR."
                    }
                }
                if busy { ProgressView("Compiling the model…") }
                if let status { Text(status).font(Theme.caption).foregroundStyle(Theme.textDim) }
            } footer: {
                Text("A Core ML object-detection model (.mlmodel or .mlpackage) from Create ML, trained on photos of your own devices. Labels are matched by name: access_point, camera, smoke_detector, switch, rack, network_jack, access_reader, thermostat, printer, display, tv and the other device types. It runs on the Neural Engine every other detection pass, so it adds little heat. It stays on this phone.")
            }
            .listRowBackground(Theme.glassFill)
        }
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle("Detection model")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            busy = true
            Task {
                do {
                    let labels = try await DeviceModelStore.install(from: url)
                    let known = labels.filter { DeviceCategory.fromModelLabel($0) != nil }
                    status = labels.isEmpty ? "Installed." : "Installed. \(known.count) of \(labels.count) labels match device types"
                        + (known.count < labels.count ? "; the others are ignored." : ".")
                    name = DeviceModelStore.installedName
                } catch {
                    status = "Couldn't use that file: \(error.localizedDescription)"
                }
                busy = false
            }
        }
    }
}

private struct FocusPicker: View {
    @Binding var focus: Set<ScanFocus>
    var body: some View {
        Form {
            Section {
                ForEach(ScanFocus.allCases) { f in
                    Toggle(isOn: Binding(get: { focus.contains(f) },
                                         set: { on in if on { focus.insert(f) } else { focus.remove(f) } })) {
                        Label(f.title, systemImage: f.symbol)
                    }
                }
            } footer: {
                Text("What the scan coach asks for by default. Turn everything off to use each mode's own default.")
            }
            .listRowBackground(Theme.glassFill)
        }
        .themedForm()
        .navigationTitle("Default focus")
    }
}

private struct ExportFormatPicker: View {
    @Binding var formats: [String]
    var body: some View {
        Form {
            Section {
                ForEach(ExportFormat.allCases) { f in
                    Toggle(isOn: Binding(get: { formats.isEmpty || formats.contains(f.rawValue) },
                                         set: { on in
                                             var set = Set(formats.isEmpty ? ExportFormat.allCases.map { $0.rawValue } : formats)
                                             if on { set.insert(f.rawValue) } else { set.remove(f.rawValue) }
                                             formats = set.count == ExportFormat.allCases.count ? [] : ExportFormat.allCases.map { $0.rawValue }.filter { set.contains($0) }
                                         })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.title)
                            Text(f.detail).font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                    }
                }
            }
            .listRowBackground(Theme.glassFill)
        }
        .themedForm()
        .navigationTitle("Default formats")
    }
}

/// Settings › About › What's new: the changes in each app version, newest first.
struct WhatsNewView: View {
    var onlyLatest = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                LiquidBrandHeader(subtitle: onlyLatest ? "What's new in \(AppInfo.version)" : "Release notes", markSize: 56)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            ForEach(onlyLatest ? Array(ReleaseNotes.all.prefix(1)) : ReleaseNotes.all) { note in
                Section {
                    ForEach(note.items, id: \.self) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Circle().fill(Theme.accent).frame(width: 6, height: 6).padding(.top, 7)
                            Text(item).font(Theme.body).foregroundStyle(Theme.text)
                        }
                    }
                } header: {
                    Text("Version \(note.version) · \(note.date)")
                }
                .listRowBackground(Theme.glassFill)
            }
            Section {
                LabeledContent("Installed", value: AppInfo.full)
            }
            .listRowBackground(Theme.glassFill)
        }
        .themedForm()
        .navigationTitle("What's new")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onlyLatest {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
