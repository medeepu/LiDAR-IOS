import SwiftUI
import UniformTypeIdentifiers

/// Settings tab: app-wide defaults, grouped into pages like the iPhone's own Settings, with a
/// search across every setting. Each site keeps its own RF settings, profiles and area types
/// (Site › RF settings); the values here are what new sites start with.
struct SettingsView: View {
    @ObservedObject private var app = AppSettingsStore.shared
    @State private var query = ""

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section {
                    NavigationLink { SettingsPageView(page: .profile) } label: { profileRow }
                }
                .listRowBackground(Theme.glassFill)
                ForEach(SettingsGroup.allCases) { group in
                    Section {
                        ForEach(group.pages) { page in
                            NavigationLink { SettingsPageView(page: page) } label: { SettingsRow(page: page, value: summary(page)) }
                        }
                    } header: {
                        Text(group.title)
                    }
                    .listRowBackground(Theme.glassFill)
                }
            } else {
                let hits = SettingsSearch.matches(query)
                if hits.isEmpty {
                    Text("No setting matches “\(query)”.").font(Theme.body).foregroundStyle(Theme.textDim)
                        .listRowBackground(Theme.glassFill)
                } else {
                    Section {
                        ForEach(hits) { hit in
                            NavigationLink { SettingsPageView(page: hit.page) } label: {
                                HStack(spacing: 12) {
                                    SettingsIcon(page: hit.page)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(hit.title).font(Theme.body).foregroundStyle(Theme.text)
                                        Text(hit.page.title).font(Theme.caption).foregroundStyle(Theme.textDim)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("\(hits.count) result\(hits.count == 1 ? "" : "s")")
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
        }
        .themedForm()
        .navigationTitle("Settings")
        // Inline, like the rest of the app: the iOS 26 large title over a transparent bar and a
        // hidden form background rendered almost invisible.
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search settings")
    }

    private var profileRow: some View {
        let name = app.settings.surveyorName.trimmingCharacters(in: .whitespaces)
        let initials = name.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined().uppercased()
        return HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.14))
                if initials.isEmpty {
                    Image(systemName: "person.fill").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.accent)
                } else {
                    Text(initials).font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.accent)
                }
            }
            .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(name.isEmpty ? "Add your name" : name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                Text(app.settings.company.isEmpty ? "Shown on versions, audit log and reports" : app.settings.company)
                    .font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }

    /// The current value shown on a page's row, where one value says enough.
    private func summary(_ page: SettingsPage) -> String? {
        let s = app.settings
        switch page {
        case .general: return s.units.label
        case .scanning: return s.defaultScanMode.title
        case .power: return s.powerMode.label
        case .detection: return s.detectionMode.label
        case .rf: return Regulatory.domains.first { $0.code == s.defaultCountry }?.name ?? s.defaultCountry
        case .storage: return s.autoBackup.label
        case .about: return app.appVersion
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
        case .app: return [.general, .about]
        }
    }
}

/// One page of Settings.
enum SettingsPage: String, CaseIterable, Identifiable {
    case profile, general, scanning, power, detection, scanData, accessPoints, export, storage, rf, cabling, about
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
        case .about: return "About"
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
        case .detection, .cabling: return Theme.ice
        case .scanData, .export: return Theme.violet
        case .accessPoints: return Theme.good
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
            Text(page.title).font(Theme.body).foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            if let value { Text(value).font(Theme.body).foregroundStyle(Theme.textDim).lineLimit(1) }
        }
    }
}

/// One Settings page.
struct SettingsPageView: View {
    let page: SettingsPage
    @ObservedObject private var app = AppSettingsStore.shared
    @ObservedObject private var power = PowerMonitor.shared
    @State private var confirmReset = false
    @State private var heightText = ""

    var body: some View {
        Form {
            switch page {
            case .profile:
            Section {
                TextField("Your name", text: app.binding(\.surveyorName))
                    .textContentType(.name)
                TextField("Company", text: app.binding(\.company))
                    .textContentType(.organizationName)
            } footer: {
                Text("Your name goes into every change in the audit log and every saved version, and on PDF reports with the company.")
            }
            .listRowBackground(Theme.glassFill)
            case .general:
            Section {
                Picker("Units", selection: app.binding(\.units)) {
                    ForEach(UnitSystem.allCases) { Text($0.label).tag($0) }
                }
                Picker("Date format", selection: app.binding(\.dateFormat)) {
                    ForEach(DateFormatChoice.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Example", value: DisplayDates.dateTime(Date()))
                Picker("Appearance", selection: app.binding(\.appearance)) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Language", value: "English")
            } footer: {
                Text("Units and date format change what screens and PDF reports show; exported data files always use metres and ISO dates, as NMS and CAD tools expect. SiteScan is in English only for now; once it's translated, the language follows your iPhone's settings.")
            }
            .listRowBackground(Theme.glassFill)
            case .scanning:
            Section {
                Picker("Default scan", selection: app.binding(\.defaultScanMode)) {
                    ForEach(ScanMode.allCases) { Text($0.title).tag($0) }
                }
                NavigationLink {
                    FocusPicker(focus: app.binding(\.defaultFocus))
                } label: {
                    LabeledContent("Default focus", value: app.settings.defaultFocus.isEmpty ? "Mode default" : "\(app.settings.defaultFocus.count) of \(ScanFocus.allCases.count)")
                }
                Toggle("Save a version when a scan finishes", isOn: app.binding(\.autoVersionOnScan))
                Toggle("Haptics", isOn: app.binding(\.haptics))
            }
            .listRowBackground(Theme.glassFill)
            case .power:
            Section {
                Picker("Live effects", selection: app.binding(\.powerMode)) {
                    ForEach(PowerMode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Keep screen awake", selection: app.binding(\.keepAwake)) {
                    ForEach(KeepAwake.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Phone now", value: "\(power.thermal.label) · \(power.tier.label)\(power.lowPowerMode ? " · Low Power Mode" : "")")
            } footer: {
                Text("Automatic shows the full mesh glow while the phone is cool, then lowers frame rates and refreshes as it warms, and switches the glow off when it's hot. Battery saver keeps effects low all the time. None of this changes what a scan measures: RoomPlan, the LiDAR mesh and saved results are the same on every setting. A screen kept awake uses some battery; the camera and LiDAR only run while a scan or AR screen is open.")
            }
            .listRowBackground(Theme.glassFill)
            Section {
                Picker("Background motion", selection: app.binding(\.ambientMotion)) {
                    ForEach(AmbientMotion.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Moving now", value: ambientNow)
            } header: {
                Text("Look")
            } footer: {
                Text("The flowing background and the liquid-metal logo on Home and About. It runs at up to 30 frames a second and only while the phone is Cool, live effects are full, Low Power Mode and Reduce Motion are off, and no scan or AR screen is open. Otherwise it is drawn once and holds still. Other screens never move.")
            }
            .listRowBackground(Theme.glassFill)
            case .detection:
            Section {
                Picker("Detect devices", selection: app.binding(\.detectionMode)) {
                    ForEach(DetectionMode.allCases) { Text($0.label).tag($0) }
                }
                Stepper("Show from \(Int((app.settings.detectionMinConfidence * 100).rounded()))% confidence",
                        value: app.binding(\.detectionMinConfidence), in: 0.2...0.9, step: 0.05)
                Toggle("Photo of each new device", isOn: app.binding(\.detectionPhotos))
                    .disabled(app.settings.detectionMode != .live)
                Toggle("Review devices and data after each scan", isOn: app.binding(\.reviewAfterScan))
                NavigationLink { DevicePlanFamiliesView() } label: {
                    LabeledContent("On the blueprint when confirmed",
                                   value: app.settings.devicePlanFamilies.count == DeviceFamily.allCases.count ? "All types"
                                       : "\(app.settings.devicePlanFamilies.count) of \(DeviceFamily.allCases.count) types")
                }
                NavigationLink { DetectionModelView() } label: {
                    LabeledContent("Detection model", value: DeviceModelStore.installedName ?? "None")
                }
                NavigationLink { DetectionInfoView() } label: { Text("What can be detected") }
            } footer: {
                Text(detectionFooter)
            }
            .listRowBackground(Theme.glassFill)
            case .scanData:
            Section {
                NavigationLink { RetentionDefaultsView() } label: {
                    LabeledContent("What a scan keeps", value: app.settings.retention.keepsEverything ? "Everything" : "Your choice")
                }
                Picker("Open plans in", selection: app.binding(\.views.defaultMode)) {
                    ForEach(PlanViewMode.allCases) { Text($0.title).tag($0) }
                }
                NavigationLink { ViewLayersSettingsView(is3D: false) } label: {
                    LabeledContent("2D layers", value: "\(app.settings.views.plan.count) of \(ViewLayer.layers2D.count)")
                }
                NavigationLink { ViewLayersSettingsView(is3D: true) } label: {
                    LabeledContent("3D layers", value: "\(app.settings.views.model.count) of \(ViewLayer.layers3D.count)")
                }
            } footer: {
                Text("The review after a scan starts with these choices, and they apply when the review is skipped. Each plan can switch between 2D, 3D and the LiDAR mesh, and change its layers; these are what it opens with.")
            }
            .listRowBackground(Theme.glassFill)
            case .accessPoints:
            Section {
                TextField("Preferred vendor", text: app.binding(\.apVendor))
                TextField("Preferred model", text: app.binding(\.apModel))
                Picker("Mounting", selection: app.binding(\.apMounting)) {
                    ForEach(Mounting.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                HStack {
                    Text("Mount height for plan taps")
                    Spacer()
                    TextField(DisplayUnits.lengthUnit, text: $heightText)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                        .onSubmit(saveHeight)
                        .onChange(of: heightText) { _, _ in saveHeight() }
                    Text(DisplayUnits.lengthUnit).foregroundStyle(Theme.textDim)
                }
                TextField("Name pattern", text: app.binding(\.apNamePattern))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                LabeledContent("Example", value: APNaming.name(pattern: app.settings.apNamePattern, site: "HQ", building: "Block B",
                                                               floor: "Level 2", level: 2, index: 7))
                Toggle("Ask for a mount photo", isOn: app.binding(\.requireMountPhoto))
            } footer: {
                Text("New APs start with these. Name tokens: {site} {building} {floor} {level} {n} {nn} {nnn}. An AP without a mount photo shows under Needs attention when the photo is asked for.")
            }
            .listRowBackground(Theme.glassFill)
            case .export:
            Section {
                NavigationLink {
                    ExportFormatPicker(formats: app.binding(\.exportFormats))
                } label: {
                    LabeledContent("Default formats", value: app.settings.exportFormats.isEmpty ? "All" : "\(app.settings.exportFormats.count) of \(ExportFormat.allCases.count)")
                }
                Stepper("Plan images \(Int(app.settings.exportPxPerM)) px per metre", value: app.binding(\.exportPxPerM), in: 10...200, step: 10)
                Toggle("Include photos", isOn: app.binding(\.exportIncludePhotos))
                Toggle("Include raw RoomPlan files", isOn: app.binding(\.exportIncludeRawScans))
                Picker("Default preset", selection: app.binding(\.defaultExportPresetId)) {
                    Text("None").tag(String?.none)
                    ForEach(app.settings.exportPresets) { p in Text(p.name).tag(Optional(p.id)) }
                }
                ForEach(app.settings.customExportPresets) { p in
                    LabeledContent(p.name, value: "\(p.formats.count) formats")
                }
                .onDelete { idx in
                    let removed = idx.map { app.settings.customExportPresets[$0].id }
                    app.settings.customExportPresets.remove(atOffsets: idx)
                    if let d = app.settings.defaultExportPresetId, removed.contains(d) { app.settings.defaultExportPresetId = nil }
                }
            } footer: {
                Text("The Export screen starts with the default preset, or with these choices when there is none. Save your own presets from the Export screen; swipe one here to delete it.")
            }
            .listRowBackground(Theme.glassFill)
            case .storage:
            Section {
                Picker("Automatic backup", selection: app.binding(\.autoBackup)) {
                    ForEach(AutoBackup.allCases) { Text($0.label).tag($0) }
                }
                Stepper("Keep \(app.settings.keepBackupsPerSite) backups per site", value: app.binding(\.keepBackupsPerSite), in: 1...50)
                Picker("Photo size", selection: app.binding(\.photoSize)) {
                    ForEach(PhotoSize.allCases) { Text($0.label).tag($0) }
                }
                Stepper("Photo quality \(Int((app.settings.photoQuality * 100).rounded()))%", value: app.binding(\.photoQuality), in: 0.5...1, step: 0.05)
                Stepper(app.settings.keepMediaVersions == 0 ? "Photos and meshes for every version" : "Photos and meshes for the last \(app.settings.keepMediaVersions) versions",
                        value: app.binding(\.keepMediaVersions), in: 0...50)
                NavigationLink(value: AppRoute.backups) { Text("Backups") }
                NavigationLink(value: AppRoute.storage) { Text("Storage") }
            } footer: {
                Text("Backups go to On My iPhone › SiteScan › Backups in the Files app. From there you can copy them to iCloud Drive, a USB drive or another phone. Older versions always keep their plan; when a limit is set, Storage can free the photos and meshes only they use. Photo size and quality apply to new wall, AP and object photos; medium is sharp enough for labels and serials at about a quarter of the full size.")
            }
            .listRowBackground(Theme.glassFill)
            case .rf:
            Section {
                Picker("Country for new sites", selection: app.binding(\.defaultCountry)) {
                    ForEach(Regulatory.domains) { d in Text(d.name).tag(d.code) }
                }
                NavigationLink(value: LibraryRoute.catalog) {
                    LabeledContent("AP catalogue", value: "\(APCatalogStore.shared.models.count) models · \(app.settings.favouriteModels.count) favourites")
                }
                NavigationLink(value: LibraryRoute.profiles) { Text("Requirement profiles") }
                NavigationLink(value: LibraryRoute.areaTypes) { Text("Area types") }
            } footer: {
                Text("A new site takes this country's channels, widths and power limits. Change bands, channels, DFS and targets per site under the site's RF settings. \(Regulatory.caveat)")
            }
            .listRowBackground(Theme.glassFill)
            case .cabling:
            Section {
                TextField("Cable type", text: app.binding(\.cableType))
                Stepper("Service loop \(Int(app.settings.cableSlackM)) m", value: app.binding(\.cableSlackM), in: 0...20)
                Stepper("Patch cords \(Int(app.settings.cablePatchAllowanceM)) m", value: app.binding(\.cablePatchAllowanceM), in: 0...10)
                Stepper(String(format: "Tray height %.1f m", app.settings.cableTrayHeightM), value: app.binding(\.cableTrayHeightM), in: 2...12, step: 0.5)
                Stepper("Warn from \(Int(app.settings.cableWarnM)) m", value: app.binding(\.cableWarnM), in: 10...max(10, app.settings.cableLinkLimitM), step: 5)
                Stepper("Permanent link limit \(Int(app.settings.cableLinkLimitM)) m", value: app.binding(\.cableLinkLimitM),
                        in: min(max(10, app.settings.cableWarnM), max(10, app.settings.cableChannelLimitM))...max(10, app.settings.cableChannelLimitM), step: 5)
                Stepper("Channel limit \(Int(app.settings.cableChannelLimitM)) m", value: app.binding(\.cableChannelLimitM),
                        in: min(max(10, app.settings.cableLinkLimitM), 150)...150, step: 5)
                if app.settings.cableLinkLimitM != 90 || app.settings.cableChannelLimitM != 100 || app.settings.cableWarnM != 80 {
                    Button("Use the standard 80, 90 and 100 m") {
                        app.settings.cableWarnM = 80; app.settings.cableLinkLimitM = 90; app.settings.cableChannelLimitM = 100
                    }
                }
            } footer: {
                Text("New cable runs start with these. The permanent link (route plus service loop) must stay within \(Int(app.settings.cableLinkLimitM)) m and the whole channel, with patch cords, within \(Int(app.settings.cableChannelLimitM)) m; SiteScan warns from \(Int(app.settings.cableWarnM)) m. The standard (TIA-568, ISO 11801) is 90 and 100 m; change them only for your own house rules or a different medium. Tray height is used when a floor has no ceiling height.")
            }
            .listRowBackground(Theme.glassFill)
            case .about:
            Section {
                LiquidBrandHeader(subtitle: "Version \(AppInfo.version) · build \(AppInfo.build)")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                LabeledContent("Version", value: AppInfo.version)
                LabeledContent("Build", value: AppInfo.build)
                if let c = AppInfo.commit { LabeledContent("Commit", value: c) }
                if let d = AppInfo.builtAt { LabeledContent("Built", value: d) }
                NavigationLink { WhatsNewView() } label: { Text("What's new") }
                LabeledContent("Site model format", value: SiteModelExporter.schema)
                LabeledContent("Backup format", value: "\(BackupManifest.formatName) v\(BackupManifest.currentVersion)")
                Button("Reset settings to defaults", role: .destructive) { confirmReset = true }
            }
            .listRowBackground(Theme.glassFill)
            }
        }
        .themedForm()
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { heightText = String(format: "%.2f", DisplayUnits.fromMetres(app.settings.apMountHeightM)) }
        .confirmSheet(isPresented: $confirmReset) {
            ConfirmSpec(title: "Reset all settings?", message: "Every setting goes back to its default, except your name and company. Sites are not changed.",
                        confirmLabel: "Reset settings", symbol: "arrow.counterclockwise", tone: .caution) {
                app.resetToDefaults()
                heightText = String(format: "%.2f", DisplayUnits.fromMetres(app.settings.apMountHeightM))
            }
        }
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
