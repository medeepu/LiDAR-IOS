import SwiftUI

struct SiteDefaultsRoute: Hashable { var projectId: String }

/// What one site overrides of the app's Settings: units, AP defaults and cable type.
/// RF, profiles and area types are per site already (Site › RF settings).
struct SiteDefaultsView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var app = AppSettingsStore.shared
    let projectId: String
    @State private var heightText = ""

    private var d: SiteDefaults { store.project(projectId)?.siteDefaults ?? SiteDefaults() }

    private func set(_ change: @escaping (inout SiteDefaults) -> Void) {
        store.update(projectId) { p in
            var v = p.siteDefaults ?? SiteDefaults()
            change(&v)
            p.siteDefaults = v.isEmpty ? nil : v
        }
    }

    /// Lengths here use the site's own units, which this screen edits.
    private var imperial: Bool { (d.units ?? app.settings.units) == .imperial }
    private func shown(_ m: Double) -> Double { imperial ? m * DisplayUnits.feetPerMetre : m }
    private func metres(_ v: Double) -> Double { imperial ? v / DisplayUnits.feetPerMetre : v }
    private func formatted(_ m: Double) -> String { String(format: imperial ? "%.1f" : "%.2f", shown(m)) }

    private func text(_ key: WritableKeyPath<SiteDefaults, String?>) -> Binding<String> {
        Binding(get: { d[keyPath: key] ?? "" },
                set: { v in set { $0[keyPath: key] = v.trimmingCharacters(in: .whitespaces).isEmpty ? nil : v } })
    }

    var body: some View {
        let a = app.settings
        Form {
            Section {
                Picker("Units", selection: Binding(get: { d.units }, set: { v in
                    set { $0.units = v }
                    heightText = d.apMountHeightM.map(formatted) ?? ""
                    SiteUnits.apply(store.project(projectId))
                })) {
                    Text("App setting (\(a.units == .metric ? "metric" : "imperial"))").tag(UnitSystem?.none)
                    ForEach(UnitSystem.allCases) { Text($0.label).tag(Optional($0)) }
                }
            } header: { Text("Display") } footer: {
                Text("Screens for this site show lengths in these units. Exports always use metres.")
            }
            .listRowBackground(Theme.glassFill)

            Section {
                TextField("Vendor (app: \(a.apVendor.isEmpty ? "none" : a.apVendor))", text: text(\.apVendor))
                TextField("Model (app: \(a.apModel.isEmpty ? "none" : a.apModel))", text: text(\.apModel))
                Picker("Mounting", selection: Binding(get: { d.apMounting }, set: { v in set { $0.apMounting = v } })) {
                    Text("App setting (\(a.apMounting.label))").tag(Mounting?.none)
                    ForEach(Mounting.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }
                HStack {
                    Text("Mount height")
                    Spacer()
                    TextField(formatted(a.apMountHeightM), text: $heightText)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                        .onChange(of: heightText) { _, v in
                            let t = v.replacingOccurrences(of: ",", with: ".")
                            if t.isEmpty { set { $0.apMountHeightM = nil } }
                            else if let x = Double(t), x > 0, metres(x) < 60, d.apMountHeightM.map(formatted) != t {  // a reformatted value isn't a new entry
                                set { $0.apMountHeightM = metres(x) }
                            }
                        }
                    Text(imperial ? "ft" : "m").foregroundStyle(Theme.textDim)
                }
                TextField("Name pattern (app: \(a.apNamePattern))", text: text(\.apNamePattern))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text("New access points") } footer: {
                Text("APs added on this site start with these. Empty fields use the app's Settings.")
            }
            .listRowBackground(Theme.glassFill)

            Section {
                TextField("Cable type (app: \(a.cableType))", text: text(\.cableType))
            } header: { Text("Cabling") }
            .listRowBackground(Theme.glassFill)

            if !d.isEmpty {
                Section {
                    Button("Use the app settings for everything", role: .destructive) {
                        store.update(projectId) { $0.siteDefaults = nil }
                        heightText = ""
                        SiteUnits.apply(store.project(projectId))
                    }
                }
                .listRowBackground(Theme.glassFill)
            }
        }
        .themedForm()
        .navigationTitle("Site defaults")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { heightText = d.apMountHeightM.map(formatted) ?? "" }
    }
}
