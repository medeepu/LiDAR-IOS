import SceneKit
import UIKit

// The "studio" look for the 3D views (0.18): a soft sky-to-floor backdrop that also lights the
// model (image-based lighting), one sun light with soft shadows that land on an invisible floor
// under the model, light ambient occlusion where walls meet the floor, and camera glides between
// viewpoints. Inspired by the look of modern WebGL product viewers; built with SceneKit only.
//
// Heat and battery: none of this runs unless the picture changes (SceneKit draws on demand).
// Shadows and ambient occlusion are added only when PowerPolicy's tier is Full (phone cool, no
// Low Power Mode); they cost GPU time on each frame while you move the model and are skipped
// when the phone is warm. Frame rate while moving: 60 / 30 / 20 by tier.

enum Studio3D {
    /// The model's centre, size and floor height, for the camera and the shadows.
    struct Frame {
        var center: SCNVector3
        var span: Float
        var minY: Float = 0

        init(center: SCNVector3, span: Float, minY: Float = 0) {
            self.center = center; self.span = span; self.minY = minY
        }

        init(points: [Vec3]) {
            guard !points.isEmpty else { self.init(center: SCNVector3Zero, span: 4); return }
            let xs = points.map { $0.x }, ys = points.map { $0.y }, zs = points.map { $0.z }
            let c = SCNVector3(Float((xs.min()! + xs.max()!) / 2), Float((ys.min()! + ys.max()!) / 2), Float((zs.min()! + zs.max()!) / 2))
            self.init(center: c, span: Float(max(xs.max()! - xs.min()!, zs.max()! - zs.min()!, 4)), minY: Float(ys.min()!))
        }
    }

    static func fps(_ tier: PowerTier) -> Int {
        switch tier {
        case .full: return 60
        case .reduced: return 30
        case .minimal: return 20
        }
    }

    /// The colour where the backdrop meets the floor (also the view's colour while loading).
    static func horizon(dark: Bool) -> UIColor {
        dark ? UIColor(hex: "#111A2E") : UIColor(hex: "#EEF2F8")
    }

    static func position(_ v: Model3DViewpoint, _ f: Frame) -> SCNVector3 {
        let c = f.center, s = f.span
        switch v {
        case .iso: return SCNVector3(c.x + s * 0.35, c.y + s * 0.75, c.z + s * 0.85)
        case .top: return SCNVector3(c.x, c.y + s * 1.35, c.z + s * 0.001)
        case .front: return SCNVector3(c.x, c.y + s * 0.22, c.z + s * 1.15)
        }
    }

    static func flyInStart(_ f: Frame) -> SCNVector3 {
        let c = f.center, s = f.span
        return SCNVector3(c.x + s * 0.95, c.y + s * 1.5, c.z + s * 1.6)
    }

    /// Satin walls and floors, clear glass.
    static func refineMaterials(_ scene: SCNScene) {
        scene.rootNode.enumerateChildNodes { n, _ in
            for m in n.geometry?.materials ?? [] where m.lightingModel == .physicallyBased {
                m.metalness.contents = 0.0
                if m.transparency < 1 {
                    m.roughness.contents = 0.12
                } else {
                    m.roughness.contents = 0.72
                }
            }
        }
    }

    /// Backdrop, lighting and (when cool) shadows and ambient occlusion.
    static func dress(_ scene: SCNScene, frame: Frame, dark: Bool, tier: PowerTier) {
        let env = environment(dark: dark)
        scene.background.contents = env
        scene.lightingEnvironment.contents = env
        scene.lightingEnvironment.intensity = dark ? 1.5 : 1.9

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = dark ? 140 : 220
        scene.rootNode.addChildNode(ambient)

        let shadows = tier == .full
        let sun = SCNNode()
        let light = SCNLight()
        light.type = .directional
        light.intensity = dark ? 750 : 950
        light.color = UIColor(hex: "#FFF6EA")
        if shadows {
            light.castsShadow = true
            light.shadowMode = .forward
            light.shadowSampleCount = 8
            light.shadowRadius = 5
            light.shadowMapSize = CGSize(width: 1536, height: 1536)
            light.shadowColor = UIColor.black.withAlphaComponent(dark ? 0.5 : 0.26)
            light.orthographicScale = CGFloat(frame.span * 0.8)
            light.automaticallyAdjustsShadowProjection = true
            light.maximumShadowDistance = CGFloat(frame.span * 4)
        }
        sun.light = light
        sun.eulerAngles = SCNVector3(-Float.pi * 0.36, Float.pi * 0.22, 0)
        sun.position = SCNVector3(frame.center.x, frame.center.y + frame.span, frame.center.z)
        scene.rootNode.addChildNode(sun)

        if shadows {
            // An invisible floor that only shows the shadows (objects outside the scanned slab
            // still sit on something).
            let floor = SCNFloor()
            floor.reflectivity = 0
            let m = SCNMaterial()
            m.lightingModel = .shadowOnly
            floor.materials = [m]
            let node = SCNNode(geometry: floor)
            node.position = SCNVector3(0, frame.minY - 0.005, 0)
            node.castsShadow = false
            scene.rootNode.addChildNode(node)
        }

        if let cam = scene.rootNode.childNode(withName: "camera", recursively: false)?.camera {
            if shadows {
                cam.screenSpaceAmbientOcclusionIntensity = 0.8
                cam.screenSpaceAmbientOcclusionRadius = 0.3
            }
            cam.wantsDepthOfField = false
        }
    }

    // MARK: Backdrop

    private static var cache: [Bool: UIImage] = [:]

    /// A small equirectangular sky: lighter above, the horizon colour at eye level, a darker
    /// floor below. Used as the backdrop and as the light the materials reflect.
    static func environment(dark: Bool) -> UIImage {
        if let img = cache[dark] { return img }
        let size = CGSize(width: 256, height: 128)
        let top = dark ? UIColor(hex: "#24376A") : UIColor(hex: "#CFDDF7")
        let mid = horizon(dark: dark)
        let bottom = dark ? UIColor(hex: "#05080F") : UIColor(hex: "#BCC6D4")
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [top.cgColor, mid.cgColor, mid.cgColor, bottom.cgColor] as CFArray
            let space = CGColorSpaceCreateDeviceRGB()
            if let g = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.47, 0.53, 1]) {
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
        cache[dark] = img
        return img
    }
}
