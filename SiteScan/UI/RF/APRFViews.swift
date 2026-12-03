import SwiftUI

// The AP's catalogue model, facing and radios: form sections for the AP editor and a
// summary card for the AP detail screen.

/// Form sections for the AP editor. Place inside a Form.
struct APModelSections: View {
    @Binding var ap: AccessPoint
    let rf: RFSettings
    @ObservedObject private var catalog = APCatalogStore.shared
    @State private var picking = false

    private var model: APModelSpec? { catalog.model(ap.catalogId) }
    private var bands: [WiFiBand] { model?.bands ?? WiFiBand.allCases }

    var body: some View {
        Section {
            Button { picking = true } label: {
                HStack {
                    Text("Catalogue model").foregroundStyle(Theme.text)
                    Spacer()
                    Text(model?.displayName ?? "Choose…").foregroundStyle(model == nil ? Theme.accent : Theme.textDim)
                }
            }
            if let m = model {
                Text("\(m.generation.label) · \(m.environment.label) · \(m.antenna.label)" + (m.verified ? "" : " · typical values"))
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            Toggle("Facing set", isOn: Binding(get: { ap.azimuthDeg != nil }, set: { ap.azimuthDeg = $0 ? (ap.azimuthDeg ?? 0) : nil }))
            if let az = ap.azimuthDeg {
                HStack(spacing: 14) {
                    CompassDial(azimuthDeg: az)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(Int(az))° \(APOrientation.compass(az))").font(Theme.bodyBold)
                        Slider(value: Binding(get: { az }, set: { ap.azimuthDeg = APOrientation.normalized(($0 / 5).rounded() * 5) }), in: 0...355)
                            .tint(Theme.accent)
                    }
                }
                Text("0° points up the plan. For a directional antenna, the direction its beam points; for a ceiling AP, its front edge (LED side).")
                    .font(Theme.caption).foregroundStyle(Theme.textFaint)
            }
            if model?.isDirectional == true || ap.mounting == .wall {
                Stepper(value: Binding(get: { ap.tiltDeg ?? 0 }, set: { ap.tiltDeg = $0 == 0 ? nil : $0 }), in: 0...90, step: 5) {
                    ValueRow(label: "Downtilt", value: "\(Int(ap.tiltDeg ?? 0))°")
                }
            }
        } header: {
            Text("Model and facing")
        } footer: {
            Text("The model brings bands, power and antenna pattern from the catalogue. The planner and the export use them.")
        }
        .sheet(isPresented: $picking) {
            APModelPickerSheet(selectedId: ap.catalogId) { m in apply(m) }
        }

        Section {
            ForEach(bands) { b in radioRow(b) }
            ForEach(RFPlanning.radioWarnings(ap, rf: rf, model: model), id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill").font(Theme.caption).foregroundStyle(Theme.warn)
            }
        } header: {
            Text("Radios")
        } footer: {
            Text("Channels and power as configured on the controller, or left on Auto. Limits come from the site's RF settings (\(rf.domain.name)).")
        }
    }

    private func apply(_ m: APModelSpec?) {
        ap.catalogId = m?.id
        guard let m else { return }
        ap.vendor = m.vendor
        ap.model = m.model
        if ap.radios == nil || ap.radios?.isEmpty == true {
            ap.radios = m.bands.map { APRadio(band: $0, enabled: rf[$0].enabled) }
        } else {
            ap.radios = (ap.radios ?? []).filter { m.supports($0.band) }
        }
    }

    private func radio(_ b: WiFiBand) -> APRadio { ap.radios?.first { $0.band == b } ?? APRadio(band: b, enabled: false) }

    private func setRadio(_ r: APRadio) {
        var list = ap.radios ?? []
        if let i = list.firstIndex(where: { $0.band == r.band }) { list[i] = r } else { list.append(r) }
        list.sort { $0.band.centreMHz < $1.band.centreMHz }
        ap.radios = list
    }

    @ViewBuilder
    private func radioRow(_ b: WiFiBand) -> some View {
        let r = radio(b)
        Toggle(b.label, isOn: Binding(get: { r.enabled }, set: { var x = r; x.enabled = $0; setRadio(x) }))
        if r.enabled {
            Picker("Channel", selection: Binding(get: { r.channel ?? 0 }, set: { var x = r; x.channel = $0 == 0 ? nil : $0; setRadio(x) })) {
                Text("Auto").tag(0)
                ForEach(rf.domain.channels(b), id: \.self) { ch in
                    Text(Regulatory.isDFS(ch, band: b) ? "\(ch) (DFS)" : "\(ch)").tag(ch)
                }
            }
            Picker("Width", selection: Binding(get: { r.widthMHz ?? 0 }, set: { var x = r; x.widthMHz = $0 == 0 ? nil : $0; setRadio(x) })) {
                Text("Site default (\(rf[b].widthMHz) MHz)").tag(0)
                ForEach(ChannelPlan.widths(for: b), id: \.self) { Text("\($0) MHz").tag($0) }
            }
            Stepper(value: Binding(get: { r.txPowerDbm ?? 0 }, set: { var x = r; x.txPowerDbm = $0 <= 0 ? nil : $0; setRadio(x) }), in: 0...30) {
                ValueRow(label: "Power", value: r.txPowerDbm.map { "\(Int($0)) dBm" } ?? "Auto")
            }
        }
    }
}

/// A small compass showing which way the AP faces.
struct CompassDial: View {
    let azimuthDeg: Double
    var body: some View {
        ZStack {
            Circle().strokeBorder(Theme.hairline, lineWidth: 1.5).background(Circle().fill(Theme.surfaceHigh))
            Text("N").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.textFaint).offset(y: -19)
            Image(systemName: "location.north.fill").font(.system(size: 18)).foregroundStyle(Theme.ap)
                .rotationEffect(.degrees(azimuthDeg))
        }
        .frame(width: 54, height: 54)
    }
}

/// Model, facing, radios and cabling on the AP detail screen.
struct APRFCard: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var catalog = APCatalogStore.shared
    let project: SiteProject
    let floor: Floor
    let ap: AccessPoint

    var body: some View {
        let model = catalog.model(ap.catalogId)
        let rf = project.rfSettings
        DetailCard(title: "Model and radios") {
            if let m = model {
                NavigationLink(value: APModelRoute(id: m.id)) {
                    InventoryRow(symbol: "wifi.router", title: m.displayName, value: m.generation.label)
                }
                .buttonStyle(TactileStyle(scale: 0.98))
            } else {
                ValueRow(label: "Catalogue model", value: "Not set", valueColor: Theme.warn)
            }
            ValueRow(label: "Facing", value: ap.azimuthDeg.map { "\(Int($0))° \(APOrientation.compass($0))" } ?? "Not set")
            if let t = ap.tiltDeg { ValueRow(label: "Downtilt", value: "\(Int(t))°") }
            ForEach(ap.radios ?? []) { r in
                ValueRow(label: r.band.label, value: r.enabled
                         ? [r.channel.map { "ch \($0)" } ?? "auto channel", "\(r.widthMHz ?? rf[r.band].widthMHz) MHz",
                            r.txPowerDbm.map { "\(Int($0)) dBm" } ?? "auto power"].joined(separator: " · ")
                         : "Off")
            }
            ForEach(RFPlanning.radioWarnings(ap, rf: rf, model: model), id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill").font(Theme.caption).foregroundStyle(Theme.warn)
            }
        }
        if let run = (floor.cableRuns ?? []).first(where: { $0.apId == ap.id }) {
            let closet = CablePlanner.closet(for: run, floor: floor, in: project)
            let e = CablePlanner.estimate(run, floor: floor, in: project)
            DetailCard(title: "Cabling") {
                ValueRow(label: "Closet", value: closet.map { $0.0.name + ($0.1.id == floor.id ? "" : " (\($0.1.name))") } ?? "Missing")
                if let e {
                    ValueRow(label: "Cable", value: String(format: "%.0f m permanent link, %.0f m channel", e.permanentLinkM, e.channelM),
                             valueColor: e.status == .ok ? Theme.text : (e.status == .near ? Theme.warn : Theme.bad))
                    if let w = e.warning { Text(w).font(Theme.caption).foregroundStyle(e.status == .over ? Theme.bad : Theme.warn) }
                }
                NavigationLink(value: InfraRoute(projectId: project.id, floorId: floor.id)) {
                    InventoryRow(symbol: "cable.connector", title: "Closets and cables", value: "")
                }
                .buttonStyle(TactileStyle(scale: 0.98))
            }
        }
    }
}

enum APDefaults {
    /// Beamwidth per AP id for APs with a directional catalogue model, for the wedge on the plan.
    static func beamwidths(_ floor: Floor) -> [String: Double] {
        var beams: [String: Double] = [:]
        for a in floor.accessPoints {
            if let m = APCatalogStore.shared.model(a.catalogId), m.isDirectional { beams[a.id] = m.beamwidthH ?? 70 }
        }
        return beams
    }

    /// Links a new AP to the catalogue model matching the preferred vendor and model in Settings,
    /// with one radio per band the site uses.
    static func applyCatalogue(to ap: inout AccessPoint, rf: RFSettings?) {
        guard ap.catalogId == nil,
              let m = APCatalog.match(vendor: ap.vendor, model: ap.model, in: APCatalogStore.shared.models) else { return }
        ap.catalogId = m.id
        ap.vendor = m.vendor
        ap.model = m.model
        let settings = rf ?? RFSettings()
        ap.radios = m.bands.map { APRadio(band: $0, enabled: settings[$0].enabled) }
    }
}
