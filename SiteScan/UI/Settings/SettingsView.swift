import SwiftUI

/// Settings tab. Phase 1 sections; RF, channels, power, requirement profiles and cabling
/// join in Phase 2 and are listed at the bottom so the team knows where they'll live.
struct SettingsView: View {
    @ObservedObject private var app = AppSettingsStore.shared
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
            } header: {
                Text("General")
            } footer: {
                Text("Your name goes into every change in the audit log and every saved version. Units change what screens show; exported files always use metres, as NMS and CAD tools expect.")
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
            } header: {
                Text("Export")
            } footer: {
                Text("The Export screen starts with these choices; you can still change them per export.")
            }
            .listRowBackground(Theme.surface)

            Section {
                Picker("Automatic backup", selection: app.binding(\.autoBackup)) {
                    ForEach(AutoBackup.allCases) { Text($0.label).tag($0) }
                }
                Stepper("Keep \(app.settings.keepBackupsPerSite) backups per site", value: app.binding(\.keepBackupsPerSite), in: 1...50)
                NavigationLink(value: AppRoute.backups) { Text("Backups") }
                NavigationLink(value: AppRoute.storage) { Text("Storage") }
            } header: {
                Text("Storage and backup")
            } footer: {
                Text("Backups go to On My iPhone › SiteScan › Backups in the Files app. From there you can copy them to iCloud Drive, a USB drive or another phone.")
            }
            .listRowBackground(Theme.surface)

            Section {
                upcoming("Country and regulatory domain")
                upcoming("Bands, channels and widths")
                upcoming("Transmit power")
                upcoming("Coverage and capacity requirements")
                upcoming("Cabling limits")
            } header: {
                Text("Coming in Phase 2")
            }
            .listRowBackground(Theme.surface)

            Section {
                LabeledContent("Version", value: app.appVersion)
                LabeledContent("Site model format", value: "sitemodel/0.1")
                LabeledContent("Backup format", value: "\(BackupManifest.formatName) v\(BackupManifest.currentVersion)")
                Button("Reset settings to defaults", role: .destructive) { confirmReset = true }
            } header: {
                Text("About")
            }
            .listRowBackground(Theme.surface)
        }
        .themedForm()
        .navigationTitle("Settings")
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

    private func upcoming(_ title: String) -> some View {
        Text(title).foregroundStyle(Theme.textFaint)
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
