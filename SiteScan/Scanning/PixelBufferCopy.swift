import CoreVideo
import Foundation

/// Copies a camera image out of ARKit's buffer pool, so ARKit can reuse its buffer at once.
enum PixelBufferCopy {
    /// A deep copy of `src` (every plane), or nil if memory for it could not be had.
    static func copy(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        let w = CVPixelBufferGetWidth(src), h = CVPixelBufferGetHeight(src)
        let format = CVPixelBufferGetPixelFormatType(src)
        var out: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, format, attrs, &out) == kCVReturnSuccess, let dst = out else { return nil }
        CVPixelBufferLockBaseAddress(src, .readOnly)
        CVPixelBufferLockBaseAddress(dst, [])
        defer {
            CVPixelBufferUnlockBaseAddress(dst, [])
            CVPixelBufferUnlockBaseAddress(src, .readOnly)
        }
        if CVPixelBufferIsPlanar(src) {
            for p in 0..<CVPixelBufferGetPlaneCount(src) {
                guard let s = CVPixelBufferGetBaseAddressOfPlane(src, p), let d = CVPixelBufferGetBaseAddressOfPlane(dst, p) else { return nil }
                copyRows(from: s, srcStride: CVPixelBufferGetBytesPerRowOfPlane(src, p),
                         to: d, dstStride: CVPixelBufferGetBytesPerRowOfPlane(dst, p),
                         rows: CVPixelBufferGetHeightOfPlane(src, p))
            }
        } else {
            guard let s = CVPixelBufferGetBaseAddress(src), let d = CVPixelBufferGetBaseAddress(dst) else { return nil }
            copyRows(from: s, srcStride: CVPixelBufferGetBytesPerRow(src), to: d, dstStride: CVPixelBufferGetBytesPerRow(dst), rows: h)
        }
        return dst
    }

    private static func copyRows(from s: UnsafeMutableRawPointer, srcStride: Int, to d: UnsafeMutableRawPointer, dstStride: Int, rows: Int) {
        if srcStride == dstStride {
            memcpy(d, s, srcStride * rows)
        } else {
            let n = min(srcStride, dstStride)
            for r in 0..<rows { memcpy(d + r * dstStride, s + r * srcStride, n) }
        }
    }
}
