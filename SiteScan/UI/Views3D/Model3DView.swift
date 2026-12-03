import SwiftUI
import UIKit
import SceneKit
import SceneKit.ModelIO
import ModelIO

// 3D views of a floor: the model built from the plan (walls with their materials, doors,
// windows, objects, APs and devices, with layers), and the raw LiDAR mesh from the last scan.
//
// Heat and battery: SceneKit draws only when the picture changes (rendersContinuously off, 30 fps
// cap while you move it). The model is rebuilt only when the plan or the layers change; the
// mesh file is read once, off the main thread, and only when the mesh view is opened.

/// What a tap in the 3D model hit.
enum Model3DPick: Equatable {
    case wall(String), ap(String), device(String), object(String)

    /// Node names are "L<level>_<kind>_<id>" (Mesh3D); ids may contain underscores.
    static func from(nodeName name: String) -> Model3DPick? {
        func id(after marker: String) -> String? { name.range(of: marker).map { String(name[$0.upperBound...]) } }
        if let i = id(after: "_device_") { return .device(i) }
        if let i = id(after: "_ap_") { return .ap(i) }
        if let i = id(after: "_wall_") { return .wall(i) }
        if let i = id(after: "_object_") { return .object(i) }
        return nil
    }
}

struct Model3DView: UIViewRepresentable {
    let project: SiteProject
    let floorId: String
    let prefs: ViewPrefs
    var onPick: (Model3DPick) -> Void = { _ in }

    final class Coordinator: NSObject {
        var key = ""
        var onPick: (Model3DPick) -> Void = { _ in }
        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = g.view as? SCNView else { return }
            let hits = v.hitTest(g.location(in: v), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            guard let name = hits.first?.node.name, let pick = Model3DPick.from(nodeName: name) else { return }
            Haptics.select()
            onPick(pick)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private var key: String {
        let layers = prefs.model.map { $0.rawValue }.sorted().joined(separator: ",")
        let groups = prefs.hiddenGroups.map { $0.rawValue }.sorted().joined(separator: ",")
        let fams = prefs.hiddenDeviceFamilies.map { $0.rawValue }.sorted().joined(separator: ",")
        return "\(floorId)|\(project.updatedAt.timeIntervalSince1970)|\(layers)|\(groups)|\(fams)"
    }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = UIColor(BlueprintRenderer.paper)
        v.allowsCameraControl = true
        v.autoenablesDefaultLighting = true
        v.antialiasingMode = .multisampling2X
        v.rendersContinuously = false
        v.preferredFramesPerSecond = 30
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.inertiaEnabled = true
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        v.addGestureRecognizer(tap)
        context.coordinator.onPick = onPick
        context.coordinator.key = key
        v.scene = Self.scene(project: project, floorId: floorId, prefs: prefs)
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        context.coordinator.onPick = onPick
        guard context.coordinator.key != key else { return }
        context.coordinator.key = key
        // Keep the user's viewpoint when only layers change.
        let pov = v.pointOfView?.transform
        v.scene = Self.scene(project: project, floorId: floorId, prefs: prefs)
        if let pov, let cam = v.scene?.rootNode.childNode(withName: "camera", recursively: false) {
            cam.transform = pov
            v.pointOfView = cam
        }
    }

    /// Frees the scene and its GPU buffers as soon as the 3D view closes, instead of waiting for
    /// the SCNView to be deallocated.
    static func dismantleUIView(_ v: SCNView, coordinator: Coordinator) {
        v.isPlaying = false
        v.gestureRecognizers?.forEach { v.removeGestureRecognizer($0) }
        v.pointOfView = nil
        v.scene?.rootNode.enumerateChildNodes { n, _ in n.geometry = nil }
        v.scene = nil
        coordinator.onPick = { _ in }
    }

    static func scene(project: SiteProject, floorId: String, prefs: ViewPrefs) -> SCNScene {
        let mesh = Mesh3D.build(project: project, options: prefs.meshOptions(floorId: floorId))
        let scene = USDZExporter.scene(for: mesh)
        addDeviceIcons(to: scene, project: project)
        let pts = mesh.groups.flatMap { $0.vertices }
        addCamera(to: scene, points: pts)
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 350
        scene.rootNode.addChildNode(ambient)
        return scene
    }

    /// Puts each device's network icon on a small plate above its marker, always facing the
    /// camera. Plates share one cached texture per type and are named like their marker, so a
    /// tap on the icon opens the device.
    static func addDeviceIcons(to scene: SCNScene, project: SiteProject) {
        var byId: [String: DeviceCategory] = [:]
        for f in project.floors { for d in f.devices ?? [] { byId[OBJExporter.safe(d.id)] = d.category } }
        guard !byId.isEmpty else { return }
        var materials: [DeviceCategory: SCNMaterial] = [:]
        for node in scene.rootNode.childNodes {
            guard let name = node.name, case .device(let id)? = Model3DPick.from(nodeName: name), let cat = byId[id] else { continue }
            let m: SCNMaterial
            if let cached = materials[cat] {
                m = cached
            } else {
                m = SCNMaterial()
                m.diffuse.contents = DeviceIconImages.image(cat, pt: 64)
                m.lightingModel = .constant
                m.isDoubleSided = true
                m.writesToDepthBuffer = false
                materials[cat] = m
            }
            let plane = SCNPlane(width: 0.32, height: 0.32)
            plane.materials = [m]
            let icon = SCNNode(geometry: plane)
            icon.name = name
            let (lo, hi) = node.boundingBox
            icon.position = SCNVector3((lo.x + hi.x) / 2, hi.y + 0.22, (lo.z + hi.z) / 2)
            icon.constraints = [SCNBillboardConstraint()]
            icon.renderingOrder = 10
            scene.rootNode.addChildNode(icon)
        }
    }

    /// A camera looking down at the model from the south-east at about 45°.
    static func addCamera(to scene: SCNScene, points: [Vec3]) {
        guard !points.isEmpty else { return }
        let xs = points.map { $0.x }, ys = points.map { $0.y }, zs = points.map { $0.z }
        let c = SCNVector3(Float((xs.min()! + xs.max()!) / 2), Float((ys.min()! + ys.max()!) / 2), Float((zs.min()! + zs.max()!) / 2))
        let span = Float(max(xs.max()! - xs.min()!, zs.max()! - zs.min()!, 4))
        let cam = SCNNode()
        cam.name = "camera"
        cam.camera = SCNCamera()
        cam.camera?.zNear = 0.05
        cam.camera?.zFar = Double(span * 10)
        cam.camera?.fieldOfView = 50
        cam.position = SCNVector3(c.x + span * 0.35, c.y + span * 0.75, c.z + span * 0.85)
        cam.look(at: c)
        scene.rootNode.addChildNode(cam)
    }
}

/// The raw LiDAR mesh of the floor's last scan (OBJ), when it was kept.
struct ScanMeshView: View {
    let url: URL?
    @State private var scene: SCNScene?
    @State private var failed = false

    var body: some View {
        ZStack {
            BlueprintRenderer.paper
            if let scene {
                SceneView(scene: scene, options: [.allowsCameraControl, .autoenablesDefaultLighting])
            } else if url == nil {
                message("No LiDAR mesh on this floor. It is saved by scans on a LiDAR iPhone, unless the review chose not to keep it.")
            } else if failed {
                message("The mesh file couldn't be read.")
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading the mesh…").font(Theme.caption).foregroundStyle(Theme.textDim)
                }
            }
        }
        .onDisappear { scene = nil }
        .task(id: url) {
            guard let url else { return }
            let loaded = await Task.detached(priority: .userInitiated) { () -> SCNScene? in
                let asset = MDLAsset(url: url)
                guard asset.count > 0 else { return nil }
                // The OBJ has no normals, so it rendered flat and the shapes of chairs and desks
                // were hard to read. Smooth normals (creased at sharp edges) shade every surface.
                // Done once here, off the main thread, when this view opens.
                for i in 0..<asset.count {
                    (asset.object(at: i) as? MDLMesh)?.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.5)
                }
                let s = SCNScene(mdlAsset: asset)
                let material = SCNMaterial()
                material.diffuse.contents = UIColor(red: 0.72, green: 0.74, blue: 0.8, alpha: 1)
                material.lightingModel = .physicallyBased
                material.roughness.contents = 0.8
                material.isDoubleSided = true
                s.rootNode.enumerateChildNodes { n, _ in n.geometry?.materials = [material] }
                return s
            }.value
            if let loaded {
                let pts = Self.bounds(loaded)
                Model3DView.addCamera(to: loaded, points: pts)
                scene = loaded
            } else {
                failed = true
            }
        }
    }

    private static func bounds(_ s: SCNScene) -> [Vec3] {
        let (lo, hi) = s.rootNode.boundingBox
        return [Vec3(Double(lo.x), Double(lo.y), Double(lo.z)), Vec3(Double(hi.x), Double(hi.y), Double(hi.z))]
    }

    private func message(_ t: String) -> some View {
        Text(t).font(Theme.caption).foregroundStyle(Theme.textDim).multilineTextAlignment(.center).padding(30)
    }
}

/// Layers for the 3D model, with "save as default".
struct Model3DLayersSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var prefs: ViewPrefs

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(ViewLayer.layers3D) { l in
                        Toggle(l.title, isOn: Binding(get: { prefs.model.contains(l) },
                                                      set: { on in if on { prefs.model.insert(l) } else { prefs.model.remove(l) } }))
                    }
                } header: { Text("Show in 3D") }
                .listRowBackground(Theme.surface)
                Section {
                    ForEach(ObjectGroup.allCases) { g in
                        Toggle(g.title, isOn: Binding(get: { !prefs.hiddenGroups.contains(g) },
                                                      set: { on in if on { prefs.hiddenGroups.remove(g) } else { prefs.hiddenGroups.insert(g) } }))
                    }
                } header: { Text("Object types") }
                .listRowBackground(Theme.surface)
                Section {
                    ForEach(DeviceFamily.allCases) { f in
                        Toggle(f.title, isOn: Binding(get: { !prefs.hiddenDeviceFamilies.contains(f) },
                                                      set: { on in if on { prefs.hiddenDeviceFamilies.remove(f) } else { prefs.hiddenDeviceFamilies.insert(f) } }))
                    }
                } header: { Text("Device types") }
                .listRowBackground(Theme.surface)
                Section {
                    Button("Save as the 3D default") {
                        var s = AppSettingsStore.shared.settings.views
                        s.model = prefs.model
                        s.hiddenGroups = prefs.hiddenGroups
                        s.hiddenDeviceFamilies = prefs.hiddenDeviceFamilies
                        AppSettingsStore.shared.settings.views = s
                        Haptics.success()
                        dismiss()
                    }
                } footer: {
                    Text("Object and device types are shared with the 2D plan's defaults.")
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .themedBackground()
            .navigationTitle("3D layers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .appColorScheme()
    }
}
