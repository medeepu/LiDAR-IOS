import SwiftUI
import UIKit

// IT and IoT devices: the post-scan review (devices and what to keep), the floor's device list,
// one device's details, the retention editor, and the "what can be detected" page.

// MARK: Post-scan review

/// Shown when a scan finishes: confirm, reclassify or reject what was found, and choose what the
/// scan keeps. Device decisions are saved as they are made; "Save scan" applies what to keep.
struct ScanReviewView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    /// Files this scan wrote; only these can be removed.
    let deletable: Set<String>
    var onDone: (ScanRetention) -> Void

    enum Tab: String, CaseIterable, Identifiable { case devices = "Devices", keep = "Keep"; var id: String { rawValue } }
    @State private var tab: Tab = .devices
    @State private var retention = AppSettingsStore.shared.settings.retention
    @State private var saveAsDefault = false
    @State private var sizes: [RetentionItem: Int] = [:]

    private var floor: Floor? { store.project(projectId)?.floors.first { $0.id == floorId } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { t in Text(t.rawValue).tag(t) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Theme.gutter).padding(.vertical, 10)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        switch tab {
                        case .devices:
                            DeviceReviewList(projectId: projectId, floorId: floorId, showsBulk: true)
                        case .keep:
                            RetentionEditor(retention: $retention, sizes: sizes, floor: floor)
                            Toggle("Use these choices for every scan", isOn: $saveAsDefault)
                                .font(Theme.bodyBold).tint(Theme.accent)
                                .softSurface()
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 100)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    if saveAsDefault { AppSettingsStore.shared.settings.retention = retention }
                    Haptics.success()
                    onDone(retention)
                    dismiss()
                } label: {
                    Text(retention.keepsEverything ? "Save scan" : "Save scan with my choices")
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, Theme.gutter).padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
            .themedBackground()
            .navigationTitle("Review scan")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let floor { sizes = ScanReview.sizes(store: store, projectId: projectId, floor: floor, files: deletable) }
            }
        }
        .appColorScheme()
        .interactiveDismissDisabled()
    }
}

// MARK: Device list with review actions

struct DeviceReviewList: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String
    let floorId: String
    var showsBulk = false

    @State private var family: DeviceFamily?
    @State private var status: DeviceStatus? = nil
    @State private var open: IdentifiedString?

    private var floor: Floor? { store.project(projectId)?.floors.first { $0.id == floorId } }
    private var all: [DetectedDevice] { floor?.devices ?? [] }
    private var shown: [DetectedDevice] {
        all.filter { (family == nil || $0.family == family) && (status == nil ? $0.status != .rejected : $0.status == status) }
            .sorted { a, b in
                if a.status != b.status { return a.status == .suggested }
                return a.confidence > b.confidence
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            summary
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    FilterChip(text: "All", selected: family == nil) { family = nil }
                    ForEach(DeviceFamily.allCases.filter { f in all.contains { $0.family == f } }) { f in
                        FilterChip(text: f.title, symbol: f.symbol, selected: family == f) { family = f }
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    FilterChip(text: "Active", selected: status == nil) { status = nil }
                    ForEach(DeviceStatus.allCases, id: \.self) { s in
                        FilterChip(text: "\(s.label) \(all.filter { $0.status == s }.count)", selected: status == s) { status = s }
                    }
                }
            }
            if showsBulk && all.contains(where: { $0.status == .suggested }) { bulk }
            if all.contains(where: { $0.status != .rejected && $0.linkedAPId == nil }) { planBulk }
            if shown.isEmpty {
                Text(all.isEmpty ? "No IT or IoT devices found. Racks, TVs and ceiling-mounted devices are found from the LiDAR scan; labels and QR codes are read when the camera is close. You can add devices by hand from the floor page."
                                 : "Nothing here with these filters.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                    .softSurface()
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, d in
                        if i > 0 { Divider().overlay(Theme.hairline) }
                        DeviceRow(device: d, photo: photo(d),
                                  onConfirm: { set(d.id) { DevicePlanMarking.confirm(&$0, planFamilies: planFamilies) } },
                                  onReject: { set(d.id) { $0.status = .rejected } },
                                  onChange: { c in set(d.id) { $0.category = c; DevicePlanMarking.confirm(&$0, planFamilies: planFamilies) } },
                                  onTogglePlan: { set(d.id) { $0.onPlan = !$0.isOnPlan } },
                                  onOpen: { open = IdentifiedString(id: d.id) })
                    }
                }
                .softSurface(padding: 6)
            }
        }
        .sheet(item: $open) { d in DeviceDetailView(projectId: projectId, floorId: floorId, deviceId: d.id) }
    }

    private var summary: some View {
        let active = all.filter { $0.status != .rejected }
        let toReview = all.filter { $0.status == .suggested }.count
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(active.count) device(s), \(toReview) to review")
                .font(Theme.title(17)).foregroundStyle(Theme.text)
            Text("Confirm what is right, change the type where the guess is wrong, reject what isn't a device. Confirmed access points become APs on the plan. Rejected spots aren't suggested again on the next scan.")
                .font(Theme.caption).foregroundStyle(Theme.textDim)
        }
    }

    private var bulk: some View {
        HStack(spacing: 10) {
            Button {
                bulkSet(to: .confirmed) { $0.status == .suggested && $0.confidence >= 0.7 && $0.category != .ceilingDevice }
            } label: {
                Label("Confirm all 70%+", systemImage: "checkmark.circle").font(.system(size: 13, weight: .bold))
            }
            .buttonStyle(GhostButtonStyle())
            Button {
                bulkSet(to: .rejected) { $0.status == .suggested && $0.confidence < 0.4 }
            } label: {
                Label("Reject under 40%", systemImage: "xmark.circle").font(.system(size: 13, weight: .bold))
            }
            .buttonStyle(GhostButtonStyle())
        }
    }

    private var planFamilies: Set<DeviceFamily> { AppSettingsStore.shared.settings.devicePlanFamilies }

    /// Keep devices on the blueprint (and the plan exports) or leave them off, in bulk.
    private var planBulk: some View {
        let candidates = all.filter { $0.status != .rejected && $0.linkedAPId == nil }
        let onCount = candidates.filter { $0.isOnPlan }.count
        let families = DeviceFamily.allCases.filter { f in candidates.contains { $0.family == f } }
        return HStack(spacing: 10) {
            Label("\(onCount) of \(candidates.count) on the blueprint", systemImage: "mappin.and.ellipse")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textDim)
            Spacer(minLength: 0)
            Menu {
                Section("Shown in this list") {
                    Button { planSet(true) { d in shown.contains { $0.id == d.id } } } label: { Label("Keep on the blueprint", systemImage: "mappin") }
                    Button { planSet(false) { d in shown.contains { $0.id == d.id } } } label: { Label("Leave off the blueprint", systemImage: "mappin.slash") }
                }
                Section("Confirmed") {
                    Button("Keep all confirmed") { planSet(true) { $0.status == .confirmed } }
                    Button("Leave all confirmed off") { planSet(false) { $0.status == .confirmed } }
                }
                Section("By type") {
                    ForEach(families) { fam in
                        Menu {
                            Button { planSet(true) { $0.family == fam } } label: { Label("Keep on the blueprint", systemImage: "mappin") }
                            Button { planSet(false) { $0.family == fam } } label: { Label("Leave off", systemImage: "mappin.slash") }
                        } label: { Label(fam.title, systemImage: fam.symbol) }
                    }
                }
            } label: {
                Label("Blueprint", systemImage: "square.and.pencil").font(.system(size: 13, weight: .bold))
            }
            .buttonStyle(GhostButtonStyle())
        }
    }

    private func planSet(_ on: Bool, _ match: (DetectedDevice) -> Bool) {
        Haptics.select()
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            guard var list = f.devices else { return }
            DevicePlanMarking.set(on, in: &list, where: match)
            f.devices = list
        }
    }

    private func bulkSet(to s: DeviceStatus, _ match: (DetectedDevice) -> Bool) {
        Haptics.select()
        let fams = planFamilies
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            for i in f.devices?.indices ?? (0..<0) where match(f.devices![i]) {
                if s == .confirmed { DevicePlanMarking.confirm(&f.devices![i], planFamilies: fams) } else { f.devices![i].status = s }
            }
        }
    }

    private func set(_ id: String, _ change: (inout DetectedDevice) -> Void) {
        Haptics.select()
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            guard let i = f.devices?.firstIndex(where: { $0.id == id }) else { return }
            change(&f.devices![i])
        }
    }

    private func photo(_ d: DetectedDevice) -> UIImage? {
        guard let file = d.photoFile else { return nil }
        return DeviceThumbs.image(store.assetURL(projectId: projectId, file: file))
    }
}

/// Small cache of device photo thumbnails, so scrolling the list doesn't decode JPEGs again.
@MainActor
enum DeviceThumbs {
    private static var cache: [URL: UIImage] = [:]
    static func image(_ url: URL) -> UIImage? {
        if let c = cache[url] { return c }
        guard let img = UIImage(contentsOfFile: url.path) else { return nil }
        let thumb = img.preparingThumbnail(of: CGSize(width: 120, height: 120)) ?? img
        if cache.count > 80 { cache.removeAll() }
        cache[url] = thumb
        return thumb
    }
}

struct DeviceRow: View {
    let device: DetectedDevice
    var photo: UIImage?
    var onConfirm: () -> Void
    var onReject: () -> Void
    var onChange: (DeviceCategory) -> Void
    var onTogglePlan: () -> Void = {}
    var onOpen: () -> Void

    var body: some View {
        let d = device
        let color = Color(hex: d.family.colorHex)
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: 10).fill(color.opacity(0.16))
                        if let photo {
                            Image(uiImage: photo).resizable().scaledToFill()
                                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10))
                            // The type's network icon on the photo's corner.
                            DeviceIconView(category: d.category, size: 20).offset(x: 5, y: 5)
                        } else {
                            DeviceIconView(category: d.category, size: 36).frame(width: 44, height: 44)
                        }
                    }
                    .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(d.displayName).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                        Text(d.category.title + " · " + DisplayUnits.length(d.heightM, digits: 1) + " high")
                            .font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
                        HStack(spacing: 6) {
                            Chip(text: "\(Int((d.confidence * 100).rounded()))%",
                                 color: d.confidence >= 0.7 ? Theme.good : (d.confidence >= 0.45 ? Theme.warn : Theme.textDim))
                            Text(d.sources.map { $0.label }.joined(separator: " + "))
                                .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textFaint).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
            }
            .buttonStyle(TactileStyle(scale: 0.98))
            if d.status != .rejected && d.linkedAPId == nil {
                // On the blueprint or not: one tap.
                Button(action: onTogglePlan) {
                    Image(systemName: d.isOnPlan ? "mappin.circle.fill" : "mappin.slash")
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(d.isOnPlan ? Theme.accent : Theme.textFaint)
                        .frame(width: 34, height: 34).background(Circle().fill(Theme.surfaceHigh))
                }
                .accessibilityLabel(d.isOnPlan ? "On the blueprint. Tap to leave it off" : "Not on the blueprint. Tap to keep it")
            }
            if d.status == .suggested {
                Menu {
                    Section("Change type") {
                        ForEach(typeChoices) { c in
                            Button { onChange(c) } label: { Label(c.title, systemImage: c.symbol) }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textDim)
                        .frame(width: 34, height: 34).background(Circle().fill(Theme.surfaceHigh))
                }
                .accessibilityLabel("Change type")
                Button(action: onReject) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.bad)
                        .frame(width: 34, height: 34).background(Circle().fill(Theme.bad.opacity(0.14)))
                }
                .accessibilityLabel("Reject")
                Button(action: onConfirm) {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.good)
                        .frame(width: 34, height: 34).background(Circle().fill(Theme.good.opacity(0.14)))
                }
                .accessibilityLabel("Confirm")
            } else {
                Chip(text: d.linkedAPId != nil ? "AP" : d.status.label, color: d.status == .confirmed ? Theme.good : Theme.textFaint)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
    }

    /// The likely alternatives first, then everything else.
    private var typeChoices: [DeviceCategory] {
        let first = device.alternatives ?? []
        return first + DeviceCategory.allCases.filter { !first.contains($0) && $0 != device.category && $0 != .ceilingDevice }
    }
}

// MARK: One device

struct DeviceDetailView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    let deviceId: String

    @State private var d: DetectedDevice?
    @State private var heightText = ""
    @State private var message: String?

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        NavigationStack {
            Form {
                if let d = Binding($d) {
                    if let file = d.wrappedValue.photoFile, let img = UIImage(contentsOfFile: store.assetURL(projectId: projectId, file: file).path) {
                        Section {
                            Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 260)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .listRowBackground(Theme.glassFill)
                    }
                    Section {
                        Picker("Type", selection: d.category) {
                            ForEach(DeviceCategory.allCases) { c in Label(c.title, systemImage: c.symbol).tag(c) }
                        }
                        Picker("Status", selection: d.status) {
                            ForEach(DeviceStatus.allCases, id: \.self) { s in Text(s.label).tag(s) }
                        }
                        TextField("Name", text: optional(d.name))
                        NavigationLink {
                            DeviceModelPicker(category: d.wrappedValue.category, selectedId: d.catalogModelId) { m in
                                guard let m else { return }
                                // The catalogue model fills in vendor, model and type.
                                d.wrappedValue.vendor = m.vendor.isEmpty ? d.wrappedValue.vendor : m.vendor
                                d.wrappedValue.model = m.model.isEmpty ? d.wrappedValue.model : m.model
                                d.wrappedValue.category = m.category
                            }
                        } label: {
                            LabeledContent("Catalogue model",
                                           value: DeviceCatalogStore.shared.model(d.wrappedValue.catalogModelId)?.title ?? "None")
                        }
                        TextField("Vendor", text: optional(d.vendor))
                        TextField("Model", text: optional(d.model))
                        TextField("MAC", text: optional(d.mac)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Serial", text: optional(d.serial)).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        HStack {
                            Text("Height above floor")
                            Spacer()
                            TextField(DisplayUnits.lengthUnit, text: $heightText)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                            Text(DisplayUnits.lengthUnit).foregroundStyle(Theme.textDim)
                        }
                        TextField("Notes", text: optional(d.notes), axis: .vertical)
                    } header: {
                        Text("Device")
                    }
                    .listRowBackground(Theme.glassFill)

                    Section {
                        LabeledContent("Confidence", value: "\(Int((d.wrappedValue.confidence * 100).rounded()))%")
                        LabeledContent("Found by", value: d.wrappedValue.sources.map { $0.label }.joined(separator: ", "))
                        LabeledContent("Seen in", value: "\(d.wrappedValue.observations ?? 1) frame(s)")
                        LabeledContent("Position", value: DisplayUnits.point(d.wrappedValue.position.x, d.wrappedValue.position.y))
                        if let t = d.wrappedValue.labelText { LabeledContent("Label text", value: t) }
                        if let m = DeviceCatalogStore.shared.model(d.wrappedValue.catalogModelId), let rf = m.rfNote {
                            LabeledContent("Wi-Fi", value: rf)
                        }
                        if d.wrappedValue.category.typicalPoEW > 0 {
                            LabeledContent("Typical PoE", value: "\(Int(d.wrappedValue.category.typicalPoEW)) W")
                        }
                        LabeledContent("Detection of this type", value: d.wrappedValue.category.reliability.label)
                    } header: {
                        Text("How it was found")
                    } footer: {
                        Text(d.wrappedValue.category.howDetected)
                    }
                    .listRowBackground(Theme.glassFill)

                    Section {
                        if d.wrappedValue.linkedAPId != nil {
                            Text("Drawn on the blueprint as its AP.").foregroundStyle(Theme.textDim)
                        } else {
                            Toggle("Keep on the blueprint", isOn: Binding(get: { d.wrappedValue.isOnPlan },
                                                                          set: { d.wrappedValue.onPlan = $0 }))
                                .disabled(d.wrappedValue.status == .rejected)
                        }
                    } header: {
                        Text("Blueprint")
                    } footer: {
                        Text("Kept devices are drawn as a marking on the 2D plan and 3D model, and in the PNG, SVG, DXF and PDF exports. Devices left off stay in this list, the device schedule and the JSON, marked as not on the plan.")
                    }
                    .listRowBackground(Theme.glassFill)

                    Section {
                        if d.wrappedValue.category == .accessPoint {
                            if let ap = d.wrappedValue.linkedAPId {
                                LabeledContent("On the plan as", value: floor?.accessPoints.first { $0.id == ap }?.name ?? ap)
                            } else {
                                Button("Confirm and add as an AP") {
                                    DevicePlanMarking.confirm(&d.wrappedValue, planFamilies: AppSettingsStore.shared.settings.devicePlanFamilies)
                                    save()
                                    promote()
                                }
                            }
                        }
                        if d.wrappedValue.category == .rack {
                            if let c = d.wrappedValue.linkedClosetId {
                                LabeledContent("Closet", value: floor?.closets?.first { $0.id == c }?.name ?? c)
                            } else {
                                Button("Make this an IDF/MDF closet") { makeCloset() }
                            }
                        }
                        Button("Reject", role: .destructive) {
                            d.wrappedValue.status = .rejected
                            save(); dismiss()
                        }
                        Button("Delete", role: .destructive) {
                            store.updateFloor(projectId: projectId, floorId: floorId) { f in f.devices?.removeAll { $0.id == deviceId } }
                            dismiss()
                        }
                    } footer: {
                        if let message { Text(message) }
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
            .scrollContentBackground(.hidden)
            .themedBackground()
            .navigationTitle(d?.displayName ?? "Device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); dismiss() } }
            }
            .onAppear {
                d = floor?.devices?.first { $0.id == deviceId }
                if let d { heightText = String(format: "%.2f", DisplayUnits.fromMetres(d.heightM)) }
            }
        }
        .appColorScheme()
    }

    private func optional(_ b: Binding<String?>) -> Binding<String> {
        Binding(get: { b.wrappedValue ?? "" }, set: { b.wrappedValue = $0.isEmpty ? nil : $0 })
    }

    private func save() {
        guard var dev = d else { return }
        if let v = Double(heightText.replacingOccurrences(of: ",", with: ".")) { dev.heightM = DisplayUnits.toMetres(v) }
        if dev.status != .suggested && !dev.sources.contains(.manual) && dev.confidence < 1 {
            // A surveyor's decision is certain.
            dev.confidence = dev.status == .confirmed ? 1 : dev.confidence
        }
        d = dev
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            if let i = f.devices?.firstIndex(where: { $0.id == dev.id }) { f.devices![i] = dev }
        }
    }

    private func promote() {
        guard let project = store.project(projectId) else { return }
        let settings = AppSettingsStore.shared.settings.effective(for: project)
        var r = DevicePromotion.Result()
        store.updateFloor(projectId: projectId, floorId: floorId) { f in r = DevicePromotion.apply(to: &f, project: project, settings: settings) }
        d = floor?.devices?.first { $0.id == deviceId }
        message = r.addedAPs > 0 ? "Added to the plan as an AP." : (r.linkedAPs > 0 ? "Matched to the AP already placed here." : nil)
        Haptics.success()
    }

    private func makeCloset() {
        guard let project, let floor, var dev = d else { return }
        let c = DevicePromotion.closet(for: dev, floor: floor, project: project)
        dev.linkedClosetId = c.id
        DevicePlanMarking.confirm(&dev, planFamilies: AppSettingsStore.shared.settings.devicePlanFamilies)
        d = dev
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            f.closets = (f.closets ?? []) + [c]
            if let i = f.devices?.firstIndex(where: { $0.id == dev.id }) { f.devices![i] = dev }
        }
        message = "\(c.name) added. Cable runs to APs on this floor can now start there."
        Haptics.success()
    }
}

// MARK: Floor list

/// All devices on a floor, with review actions and "add by hand".
struct DevicesScreen: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    @State private var adding = false

    var body: some View {
        NavigationStack {
            ScrollView {
                DeviceReviewList(projectId: projectId, floorId: floorId, showsBulk: true)
                    .padding(.horizontal, Theme.gutter).padding(.bottom, 30)
            }
            .themedBackground()
            .navigationTitle("IT & IoT devices")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(DeviceFamily.allCases.filter { $0 != .other }) { fam in
                            Section(fam.title) {
                                ForEach(DeviceCategory.allCases.filter { $0.family == fam }) { c in
                                    Button { add(c) } label: { Label(c.title, systemImage: c.symbol) }
                                }
                            }
                        }
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add a device")
                }
            }
        }
        .appColorScheme()
    }

    /// A device added by hand starts at the middle of the floor; drag isn't supported yet, so the
    /// detail screen is where its height and notes go. Plan position: tap it on the plan later.
    private func add(_ c: DeviceCategory) {
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            let centre = Bounds2D(points: f.allPoints).map { Vec2(($0.min.x + $0.max.x) / 2, ($0.min.y + $0.max.y) / 2) } ?? Vec2(0, 0)
            let id = IDMaker.next(prefix: "dev", existing: (f.devices ?? []).map { $0.id })
            var d = DetectedDevice(id: id, category: c, confidence: 1, sources: [.manual], status: .confirmed, position: centre,
                                   heightM: c.isCeilingMounted ? (f.ceilingHeightM ?? 2.7) : 1.2)
            d.detectedAt = Date()
            f.devices = (f.devices ?? []) + [d]
        }
        Haptics.success()
    }
}

// MARK: What to keep

struct RetentionEditor: View {
    @Binding var retention: ScanRetention
    var sizes: [RetentionItem: Int] = [:]
    var floor: Floor?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("What this scan keeps").font(Theme.title(17)).foregroundStyle(Theme.text)
                Text("Walls, doors, windows, rooms and APs always stay: they are the plan. Everything below is optional. Dropping files frees space on the phone and makes backups and exports smaller.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                HStack(spacing: 8) {
                    Button("Keep everything") { retention = ScanRetention() }.buttonStyle(GhostButtonStyle())
                    Button("Lean") { retention = .lean }.buttonStyle(GhostButtonStyle())
                }
                .font(.system(size: 13, weight: .bold))
            }

            SectionTitle(title: "Files and records")
            VStack(spacing: 0) {
                ForEach(Array(RetentionItem.allCases.enumerated()), id: \.element) { i, item in
                    if i > 0 { Divider().overlay(Theme.hairline) }
                    Toggle(isOn: Binding(get: { retention.keep.contains(item) },
                                         set: { on in if on { retention.keep.insert(item) } else { retention.keep.remove(item) } })) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Label(item.title, systemImage: item.symbol).font(Theme.bodyBold).foregroundStyle(Theme.text)
                                if let b = sizes[item], b > 0 {
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file))
                                        .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textFaint)
                                }
                            }
                            Text(item.detail).font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                    }
                    .tint(Theme.accent)
                    .padding(.vertical, 10).padding(.horizontal, 12)
                }
            }
            .softSurface(padding: 4)

            SectionTitle(title: "Objects on the plan")
            VStack(spacing: 0) {
                ForEach(Array(ObjectGroup.allCases.enumerated()), id: \.element) { i, g in
                    if i > 0 { Divider().overlay(Theme.hairline) }
                    Toggle(isOn: Binding(get: { retention.keepObjectGroups.contains(g) },
                                         set: { on in if on { retention.keepObjectGroups.insert(g) } else { retention.keepObjectGroups.remove(g) } })) {
                        HStack {
                            Label(g.title, systemImage: g.symbol).font(Theme.bodyBold).foregroundStyle(Theme.text)
                            if let n = floor?.obstacles.filter({ $0.group == g }).count, n > 0 {
                                Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textFaint)
                            }
                        }
                    }
                    .tint(Theme.accent)
                    .padding(.vertical, 8).padding(.horizontal, 12)
                }
            }
            .softSurface(padding: 4)
            Text("Dropped objects also stop counting as signal obstacles in planning. Furniture rarely matters for Wi-Fi; shelving, racks and appliances do.")
                .font(Theme.caption).foregroundStyle(Theme.textDim)

            SectionTitle(title: "IT & IoT devices")
            VStack(spacing: 0) {
                ForEach(Array(DeviceFamily.allCases.enumerated()), id: \.element) { i, fam in
                    if i > 0 { Divider().overlay(Theme.hairline) }
                    Toggle(isOn: Binding(get: { retention.keepDeviceFamilies.contains(fam) },
                                         set: { on in if on { retention.keepDeviceFamilies.insert(fam) } else { retention.keepDeviceFamilies.remove(fam) } })) {
                        HStack {
                            Label(fam.title, systemImage: fam.symbol).font(Theme.bodyBold).foregroundStyle(Theme.text)
                            if let n = floor?.activeDevices.filter({ $0.family == fam }).count, n > 0 {
                                Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textFaint)
                            }
                        }
                    }
                    .tint(Theme.accent)
                    .padding(.vertical, 8).padding(.horizontal, 12)
                }
                Divider().overlay(Theme.hairline)
                Toggle("Keep devices not yet reviewed", isOn: $retention.keepUnconfirmedDevices)
                    .font(Theme.bodyBold).tint(Theme.accent).padding(.vertical, 8).padding(.horizontal, 12)
                Divider().overlay(Theme.hairline)
                Toggle("Remember rejected spots", isOn: $retention.keepRejectedDevices)
                    .font(Theme.bodyBold).tint(Theme.accent).padding(.vertical, 8).padding(.horizontal, 12)
            }
            .softSurface(padding: 4)
            Text("Devices that became APs or closets always stay. Remembered rejections stop the next scan of this floor from suggesting the same spot again.")
                .font(Theme.caption).foregroundStyle(Theme.textDim)
        }
    }
}

/// Settings › What a scan keeps.
struct RetentionDefaultsView: View {
    @ObservedObject private var app = AppSettingsStore.shared
    var body: some View {
        ScrollView {
            RetentionEditor(retention: app.binding(\.retention))
                .padding(.horizontal, Theme.gutter).padding(.bottom, 30)
        }
        .themedBackground()
        .navigationTitle("What a scan keeps")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Floor page › Scan data: trims a floor that was already saved (older scans included).
struct FloorRetentionView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    @State private var retention = ScanRetention()
    @State private var sizes: [RetentionItem: Int] = [:]
    @State private var confirm = false
    @State private var done: String?

    private var floor: Floor? { store.project(projectId)?.floors.first { $0.id == floorId } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let done {
                        Label(done, systemImage: "checkmark.circle.fill").font(Theme.caption).foregroundStyle(Theme.good).softSurface()
                    }
                    RetentionEditor(retention: $retention, sizes: sizes, floor: floor)
                    Text("Saved versions of this floor that use removed photos or meshes will show them as missing; their plans are kept.")
                        .font(Theme.caption).foregroundStyle(Theme.warn)
                }
                .padding(.horizontal, Theme.gutter).padding(.bottom, 100)
            }
            .safeAreaInset(edge: .bottom) {
                Button("Apply to this floor") { confirm = true }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(retention.keepsEverything)
                    .padding(.horizontal, Theme.gutter).padding(.vertical, 10)
                    .background(.ultraThinMaterial)
            }
            .themedBackground()
            .navigationTitle("Scan data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmSheet(isPresented: $confirm) {
                ConfirmSpec(title: "Remove what isn't kept?",
                            message: "Detections and files you didn't keep are removed from this floor. They can't be brought back, except from a backup.",
                            confirmLabel: "Remove") {
                    guard let floor else { return }
                    let files = RetentionPlanner.files(of: floor)
                    done = ScanReview.apply(store: store, projectId: projectId, floorId: floorId, deletable: files, retention: retention)
                    if done?.isEmpty ?? true { done = "Done." }
                    refreshSizes()
                }
            }
            .onAppear(perform: refreshSizes)
        }
        .appColorScheme()
    }

    private func refreshSizes() {
        guard let floor else { return }
        sizes = ScanReview.sizes(store: store, projectId: projectId, floor: floor, files: RetentionPlanner.files(of: floor))
    }
}

// MARK: What can be detected

struct DetectionInfoView: View {
    var body: some View {
        List {
            Section {
                Text("Everything runs on the phone. RoomPlan and the LiDAR mesh find racks, TVs and small things under the ceiling once, after the scan. During the scan the camera reads labels, QR codes and barcodes when you are close (about 1 to 2 m), and a team-trained model, if you add one, recognises devices by sight.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            .listRowBackground(Theme.glassFill)
            ForEach(DetectionReliability.allCases.reversed(), id: \.self) { r in
                let cats = DeviceCategory.allCases.filter { $0.reliability == r && $0 != .other }
                if !cats.isEmpty {
                    Section {
                        ForEach(cats) { c in
                            VStack(alignment: .leading, spacing: 4) {
                                Label { Text(c.title) } icon: { DeviceIconView(category: c, size: 24) }
                                    .font(Theme.bodyBold).foregroundStyle(Theme.text)
                                Text(c.howDetected).font(Theme.caption).foregroundStyle(Theme.textDim)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("\(r.label) without a trained model")
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
            Section {
                Text("To make cameras, detectors, sensors and jacks reliable: in Create ML on a Mac, train an Object Detection model on photos of your own devices (the device photos SiteScan takes are a good start), name the labels access_point, camera, smoke_detector, network_jack and so on, then import it in Settings › Device detection.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            } header: { Text("Making it better") }
            .listRowBackground(Theme.glassFill)
        }
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle("What can be detected")
        .navigationBarTitleDisplayMode(.inline)
    }
}
