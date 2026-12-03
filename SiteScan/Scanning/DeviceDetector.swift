import Foundation
import ARKit
import Vision
import CoreML

/// Live device detection on camera frames during a scan: label text, QR codes and barcodes, and
/// (when the team has added one) a Core ML object-detection model.
///
/// Heat and battery: ScanCoach calls this at most once per `PowerBudget.detectionS` (1 s when
/// the phone is cool, 2.5 s when warm, never when hot or in Battery saver while warm). Each
/// pass handles one frame on a low-priority background queue, using Vision's fast text mode and
/// the Neural Engine for the model, and a pass is skipped while the last one is still running.
/// Only the pixel buffer is kept for the pass, never the ARFrame, so ARKit isn't stalled.
final class DeviceDetector {
    /// A detection in the image, before it is placed in the room.
    struct Hit {
        var category: DeviceCategory?
        var confidence: Double
        var source: DetectionSource
        /// Normalised sensor-image point (landscape, origin top-left).
        var point: (x: Double, y: Double)
        var text: String?
    }

    private let queue = DispatchQueue(label: "sitescan.devices", qos: .utility)
    /// Main thread only.
    private(set) var busy = false
    private var pass = 0
    /// Touched only on `queue`.
    private var model: VNCoreMLModel?
    private var modelLoaded = false
    /// Passes run, for the scan summary.
    private(set) var passes = 0

    init() {}

    /// Starts one pass on `frame`. `completion` runs on the main thread with the hits placed in
    /// the ARKit world (by raycasting from the camera through each hit).
    @MainActor
    func process(frame: ARFrame, session: ARSession, completion: @escaping ([DeviceObservation]) -> Void) {
        guard !busy else { return }
        // Vision can take a few hundred ms on a warm phone: work on our own copy of the image so
        // ARKit's camera buffer goes straight back to its pool (holding it stalls the camera).
        guard let buffer = PixelBufferCopy.copy(frame.capturedImage) else { return }
        busy = true
        pass += 1
        passes += 1
        let camera = frame.camera
        let transform = camera.transform
        let k = camera.intrinsics
        let res = camera.imageResolution
        let at = frame.timestamp
        let cameraWorld = Vec3(Double(transform.columns.3.x), Double(transform.columns.3.y), Double(transform.columns.3.z))
        // Alternate the work between passes: labels and codes on one, the model (if any) on the next.
        let runModel = pass % 2 == 0
        queue.async { [weak self] in
            guard let self else { return }
            if !self.modelLoaded { self.model = DeviceModelStore.loadModel(); self.modelLoaded = true }
            let hits = (runModel && self.model != nil) ? self.modelHits(buffer) : self.labelHits(buffer)
            DispatchQueue.main.async {
                self.busy = false
                guard !hits.isEmpty else { completion([]); return }
                let obs: [DeviceObservation] = hits.compactMap { h in
                    guard let world = Self.raycast(h.point, transform: transform, fx: Double(k[0][0]), fy: Double(k[1][1]),
                                                   cx: Double(k[2][0]), cy: Double(k[2][1]),
                                                   width: Double(res.width), height: Double(res.height), session: session) else { return nil }
                    return DeviceObservation(category: h.category, confidence: h.confidence, source: h.source, world: world, text: h.text, at: at,
                                             camera: cameraWorld)
                }
                completion(obs)
            }
        }
    }

    // MARK: Vision passes (background queue)

    /// Text lines and codes that name a device, or carry a MAC/serial to attach to one nearby.
    private func labelHits(_ buffer: CVPixelBuffer) -> [Hit] {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .fast
        text.usesLanguageCorrection = false
        // Small labels only count when the camera is close enough to read them.
        text.minimumTextHeight = 0.015
        let codes = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right, options: [:])
        do { try handler.perform([text, codes]) } catch { return [] }

        var hits: [Hit] = []
        for o in (text.results ?? []).prefix(24) {
            guard let c = o.topCandidates(1).first, c.confidence >= 0.4 else { continue }
            let s = c.string
            let m = DeviceKeywords.match(s)
            let parsed = APLabelParser.parse(s)
            guard m != nil || parsed.mac != nil || parsed.serial != nil || DeviceKeywords.modelNumber(in: s) != nil else { continue }
            let box = o.boundingBox
            hits.append(Hit(category: m?.category, confidence: (m?.confidence ?? 0.3) * Double(c.confidence), source: .labelText,
                            point: VisionGeometry.sensorPoint(fromPortraitVision: (Double(box.midX), Double(box.midY))), text: s))
            if hits.count >= 12 { break }
        }
        for o in (codes.results ?? []).prefix(6) {
            guard let payload = o.payloadStringValue, !payload.isEmpty else { continue }
            let m = DeviceKeywords.match(payload)
            let box = o.boundingBox
            hits.append(Hit(category: m?.category, confidence: m.map { min(0.95, $0.confidence + 0.1) } ?? 0.3, source: .barcode,
                            point: VisionGeometry.sensorPoint(fromPortraitVision: (Double(box.midX), Double(box.midY))), text: payload))
        }
        return hits
    }

    /// The team's object-detection model. A classifier (no boxes) counts only when it is sure,
    /// and is placed at the centre of the picture.
    private func modelHits(_ buffer: CVPixelBuffer) -> [Hit] {
        guard let model else { return [] }
        let req = VNCoreMLRequest(model: model)
        req.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right, options: [:])
        do { try handler.perform([req]) } catch { return [] }
        var hits: [Hit] = []
        for r in (req.results ?? []).prefix(20) {
            if let o = r as? VNRecognizedObjectObservation, let top = o.labels.first, top.confidence >= 0.35,
               let cat = DeviceCategory.fromModelLabel(top.identifier) {
                let b = o.boundingBox
                hits.append(Hit(category: cat, confidence: Double(top.confidence), source: .model,
                                point: VisionGeometry.sensorPoint(fromPortraitVision: (Double(b.midX), Double(b.midY))), text: nil))
            } else if let c = r as? VNClassificationObservation, c.confidence >= 0.7, let cat = DeviceCategory.fromModelLabel(c.identifier) {
                hits.append(Hit(category: cat, confidence: Double(c.confidence) * 0.6, source: .model, point: (0.5, 0.5), text: nil))
                break
            }
        }
        return hits
    }

    // MARK: Placing a hit in the room

    /// World point where the ray from the camera through the image point meets the scene.
    @MainActor
    static func raycast(_ p: (x: Double, y: Double), transform t: simd_float4x4, fx: Double, fy: Double, cx: Double, cy: Double,
                        width: Double, height: Double, session: ARSession) -> Vec3? {
        let d = VisionGeometry.cameraRay(sensorPoint: p, fx: fx, fy: fy, cx: cx, cy: cy, width: width, height: height)
        let dirWorld = t * SIMD4<Float>(Float(d.x), Float(d.y), Float(d.z), 0)
        let origin = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let query = ARRaycastQuery(origin: origin, direction: SIMD3<Float>(dirWorld.x, dirWorld.y, dirWorld.z),
                                   allowing: .estimatedPlane, alignment: .any)
        guard let hit = session.raycast(query).first else { return nil }
        let c = hit.worldTransform.columns.3
        // Labels further than 6 m away are misreads or a different room.
        let dist = simd_distance(SIMD3<Float>(c.x, c.y, c.z), origin)
        guard dist < 6 else { return nil }
        return Vec3(Double(c.x), Double(c.y), Double(c.z))
    }
}

/// The team's own detection model: a Core ML object detector (or image classifier) trained on
/// photos of their devices, imported in Settings › Device detection. Labels are matched to
/// categories by name ("access_point", "camera", "smoke_detector", ... see
/// DeviceCategory.fromModelLabel). Without one, detection uses labels, codes, RoomPlan and LiDAR.
enum DeviceModelStore {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("DetectionModel", isDirectory: true)
    }
    static var compiledURL: URL { folder.appendingPathComponent("DeviceModel.mlmodelc", isDirectory: true) }
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: compiledURL.path) }
    static var installedName: String? { UserDefaults.standard.string(forKey: "detectionModelName") }

    /// Loads the model for the Neural Engine (most efficient for repeated inference). Nil if none.
    static func loadModel() -> VNCoreMLModel? {
        guard isInstalled else { return nil }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .cpuAndNeuralEngine
        guard let m = try? MLModel(contentsOf: compiledURL, configuration: cfg) else { return nil }
        return try? VNCoreMLModel(for: m)
    }

    /// Compiles and installs a .mlmodel or .mlpackage picked in Files. Returns the class labels it knows.
    static func install(from url: URL) async throws -> [String] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let compiled: URL
        if url.pathExtension == "mlmodelc" {
            compiled = url
        } else {
            compiled = try await MLModel.compileModel(at: url)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: compiledURL)
        try FileManager.default.copyItem(at: compiled, to: compiledURL)
        let model = try MLModel(contentsOf: compiledURL)
        UserDefaults.standard.set(url.deletingPathExtension().lastPathComponent, forKey: "detectionModelName")
        let labels = (model.modelDescription.classLabels as? [String]) ?? []
        return labels
    }

    static func remove() {
        try? FileManager.default.removeItem(at: compiledURL)
        UserDefaults.standard.removeObject(forKey: "detectionModelName")
    }
}
