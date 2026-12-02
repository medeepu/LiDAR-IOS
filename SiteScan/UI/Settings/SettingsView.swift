import SwiftUI

/// Settings tab: app-wide defaults. Each site keeps its own RF settings, profiles and area
/// types (Site › RF settings); the values here are what new sites start with.
struct SettingsView: View {
    @ObservedObject private var app = AppSettingsStore.shared
    @ObservedObject private var power = PowerMonitor.shared
    @State private var confirmReset = false
    @State private var heightText = ""

    var body: some View {
        Form {
            Section {
                TextField("Your name", text: app.binding(\.surveyorName))
                    .textContentType(.name)
                TextField("Company", text: app.binding(\.company))
                    .textContentType(.organizationName)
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
            } header: {
                Text("General")
            } footer: {
                Text("Your name goes into every change in the audit log and every saved version. Units and date format change what screens and PDF reports show; exported data files always use metres and ISO dates, as NMS and CAD tools expect. Plans stay dark in light mode, like a drawing, and so does the live scan. SiteScan is in English only for now; once it's translated, the language follows your iPhone's settings.")
            }
            .listRowBackground(Theme.surface)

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
            } header: {
                Text("Scanning")
            }
            .listRowBackground(Theme.surface)

            Section {
                Picker("Live effects", selection: app.binding(\.powerMode)) {
                    ForEach(PowerMode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Keep screen awake", selection: app.binding(\.keepAwake)) {
                    ForEach(KeepAwake.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Phone now", value: "\(power.thermal.label) · \(power.tier.label)\(power.lowPowerMode ? " · Low Power Mode" : "")")
            } header: {
                Text("Power and heat")
            } footer: {
                Text("Automatic shows the full mesh glow while the phone is cool, then lowers frame rates and refreshes as it warms, and switches the glow off when it's hot. Battery saver keeps effects low all the time. None of this changes what a scan measures: RoomPlan, the LiDAR mesh and saved results are the same on every setting. A screen kept awake uses some battery; the camera and LiDAR only run while a scan or AR screen is open.")
            }
            .listRowBackground(Theme.surface)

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
            } header: {
                Text("Access point defaults")
            } footer: {
                Text("New APs start with these. Name tokens: {site} {building} {floor} {level} {n} {nn} {nnn}. An AP without a mount photo shows under Needs attention when the photo is asked for.")
            }
            .listRowBackground(Theme.surface)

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
            } header: {
                Text("Export")
            } footer: {
                Text("The Export screen starts with the default preset, or with these choices when there is none. Save your own presets from the Export screen; swipe one here to delete it.")
            }
            .listRowBackground(Theme.surface)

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
            } header: {
                Text("Storage and backup")
            } footer: {
                Text("Backups go to On My iPhone › SiteScan › Backups in the Files app. From there you can copy them to iCloud Drive, a USB drive or another phone. Older versions always keep their plan; when a limit is set, Storage can free the photos and meshes only they use. Photo size and quality apply to new wall, AP and object photos; medium is sharp enough for labels and serials at about a quarter of the full size.")
            }
            .listRowBackground(Theme.surface)

            Section {
                Picker("Country for new sites", selection: app.binding(\.defaultCountry)) {
                    ForEach(Regulatory.domains) { d in Text(d.name).tag(d.code) }
                }
                NavigationLink(value: LibraryRoute.catalog) {
                    LabeledContent("AP catalogue", value: "\(APCatalogStore.shared.models.count) models · \(app.settings.favouriteModels.count) favourites")
                }
                NavigationLink(value: LibraryRoute.profiles) { Text("Requirement profiles") }
                NavigationLink(value: LibraryRoute.areaTypes) { Text("Area types") }
            } header: {
                Text("RF planning")
            } footer: {
                Text("A new site takes this country's channels, widths and power limits. Change bands, channels, DFS and targets per site under the site's RF settings. \(Regulatory.caveat)")
            }
            .listRowBackground(Theme.surface)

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
            } header: {
                Text("Cabling")
            } footer: {
                Text("New cable runs start with these. The permanent link (route plus service loop) must stay within \(Int(app.settings.cableLinkLimitM)) m and the whole channel, with patch cords, within \(Int(app.settings.cableChannelLimitM)) m; SiteScan warns from \(Int(app.settings.cableWarnM)) m. The standard (TIA-568, ISO 11801) is 90 and 100 m; change them only for your own house rules or a different medium. Tray height is used when a floor has no ceiling height.")
            }
            .listRowBackground(Theme.surface)

            Section {
                LabeledContent("Version", value: app.appVersion)
                LabeledContent("Site model format", value: SiteModelExporter.schema)
                LabeledContent("Backup format", value: "\(BackupManifest.formatName) v\(BackupManifest.currentVersion)")
                Button("Reset settings to defaults", role: .destructive) { confirmReset = true }
            } header: {
                Text("About")
            }
            .listRowBackground(Theme.surface)
        }
        .themedForm()
        .navigationTitle("Settings")
        // Inline, like the rest of the app: the iOS 26 large title over a transparent bar and a
        // hidden form background rendered almost invisible.
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { heightText = String(format: "%.2f", DisplayUnits.fromMetres(app.settings.apMountHeightM)) }
        .confirmationDialog("Reset every setting except your name and company?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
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
            .listRowBackground(Theme.surface)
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
            .listRowBackground(Theme.surface)
        }
        .themedForm()
        .navigationTitle("Default formats")
    }
}
