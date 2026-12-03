import Foundation
import ARKit
import CoreImage
import CoreML
import Vision

/// Camera-based material hint for a tapped wall point.
///
/// Default: Apple's built-in Vision image classifier (VNClassifyImageRequest) on a crop
/// around the tapped point. It is a general scene classifier, not a material model, so its
/// labels are a weak hint. If you add a Core ML model named "MaterialClassifier" to the app
/// (for example one trained on the MINC materials dataset), it is used instead.
/// Either way the surveyor confirms the material.
final class MaterialClassifier {
    static let shared = MaterialClassifier()

    private let queue = DispatchQueue(label: "material-classifier", qos: .userInitiated)

    private lazy var customModel: VNCoreMLModel? = {
        guard let url = Bundle.main.url(forResource: "MaterialClassifier", withExtension: "mlmodelc"),
              let model = try? MLModel(contentsOf: url) else { return nil }
        return try? VNCoreMLModel(for: model)
    }()

    var usesCustomModel: Bool { customModel != nil }

    struct Result {
        var labels: [ClassifierLabel]
        var lowDepthConfidence: Bool
    }

    /// Classifies a square crop of the camera image around the projection of `worldPoint`.
    func classify(frame: ARFrame, worldPoint: simd_float3) async -> Result {
        let pixelBuffer = frame.capturedImage
        let imageSize = frame.camera.imageResolution
        // Captured images are in the sensor's native landscape-right orientation.
        let p = frame.camera.projectPoint(worldPoint, orientation: .landscapeRight, viewportSize: imageSize)
        let lowConfidence = Self.lowDepthConfidence(frame: frame, imagePoint: p, imageSize: imageSize)

        return await withCheckedContinuation { cont in
            queue.async {
                let side = min(imageSize.width, imageSize.height) * 0.4
                // Core Image's origin is bottom-left; ARKit's projected point is top-left.
                var rect = CGRect(x: p.x - side / 2, y: imageSize.height - p.y - side / 2, width: side, height: side)
                rect = rect.intersection(CGRect(origin: .zero, size: imageSize))
                guard !rect.isNull, rect.width > 32, rect.height > 32 else {
                    cont.resume(returning: Result(labels: [], lowDepthConfidence: lowConfidence))
                    return
                }
                let image = CIImage(cvPixelBuffer: pixelBuffer).cropped(to: rect)
                let handler = VNImageRequestHandler(ciImage: image, orientation: .right, options: [:])

                var labels: [ClassifierLabel] = []
                do {
                    if let model = self.customModel {
                        let req = VNCoreMLRequest(model: model)
                        req.imageCropAndScaleOption = .centerCrop
                        try handler.perform([req])
                        let obs = (req.results as? [VNClassificationObservation]) ?? []
                        labels = obs.prefix(10).map { ClassifierLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
                    } else {
                        let req = VNClassifyImageRequest()
                        try handler.perform([req])
                        let obs = req.results ?? []
                        labels = obs.prefix(25).map { ClassifierLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
                    }
                } catch {
                    labels = []
                }
                cont.resume(returning: Result(labels: labels, lowDepthConfidence: lowConfidence))
            }
        }
    }

    /// Camera labels for a saved scan photo (JPEG), for the after-scan material suggestions.
    /// Synchronous: call it on a background thread. Uses the custom model when there is one.
    /// Heat and battery: one Vision request on a ~1 MP image, a few milliseconds on the Neural Engine.
    func labels(jpeg: Data) -> [ClassifierLabel] {
        let handler = VNImageRequestHandler(data: jpeg, orientation: .up, options: [:])
        do {
            if let model = customModel {
                let req = VNCoreMLRequest(model: model)
                req.imageCropAndScaleOption = .centerCrop
                try handler.perform([req])
                return ((req.results as? [VNClassificationObservation]) ?? []).prefix(10)
                    .map { ClassifierLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
            }
            let req = VNClassifyImageRequest()
            try handler.perform([req])
            return (req.results ?? []).prefix(25).map { ClassifierLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
        } catch {
            return []
        }
    }

    /// True when most LiDAR depth samples around the point are low confidence, which often
    /// happens on glass and mirrors. GUESS: threshold picked by reasoning, untested.
    static func lowDepthConfidence(frame: ARFrame, imagePoint: CGPoint, imageSize: CGSize) -> Bool {
        guard let conf = frame.sceneDepth?.confidenceMap ?? frame.smoothedSceneDepth?.confidenceMap else { return false }
        CVPixelBufferLockBaseAddress(conf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(conf, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(conf) else { return false }
        let w = CVPixelBufferGetWidth(conf), h = CVPixelBufferGetHeight(conf)
        let rowBytes = CVPixelBufferGetBytesPerRow(conf)
        let cx = Int(imagePoint.x / imageSize.width * CGFloat(w))
        let cy = Int(imagePoint.y / imageSize.height * CGFloat(h))
        guard cx >= 0, cx < w, cy >= 0, cy < h else { return false }
        var low = 0, total = 0
        for y in max(0, cy - 6)...min(h - 1, cy + 6) {
            for x in max(0, cx - 6)...min(w - 1, cx + 6) {
                let v = base.load(fromByteOffset: y * rowBytes + x, as: UInt8.self)
                if v == UInt8(ARConfidenceLevel.low.rawValue) { low += 1 }
                total += 1
            }
        }
        return total > 0 && Double(low) / Double(total) > 0.6
    }
}
