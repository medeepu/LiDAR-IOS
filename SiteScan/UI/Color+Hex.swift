import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: String, alpha: CGFloat = 1) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = Int(s, radix: 16) ?? 0x9E9E9E
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255,
                  alpha: alpha)
    }
}

extension Color {
    init(hex: String) { self.init(uiColor: UIColor(hex: hex)) }

    /// "#RRGGBB" (sRGB, alpha dropped).
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }
}

extension Double {
    /// Thickness-sized length: centimetres, or inches in imperial.
    var cm: String {
        DisplayUnits.system == .metric ? "\(Int((self * 100).rounded())) cm" : String(format: "%.1f in", self * DisplayUnits.feetPerMetre * 12)
    }
    var metres: String { DisplayUnits.length(self) }
    var dB: String { String(format: "%.0f dB", self) }
}

/// Saved photos follow Settings › Storage › Photo size and quality.
enum PhotoSizing {
    static func jpeg(_ image: UIImage) -> Data? {
        let s = AppSettingsStore.shared.settings
        let q = CGFloat(min(1, max(0.5, s.photoQuality)))
        let w = Double(image.size.width * image.scale), h = Double(image.size.height * image.scale)
        guard let fit = s.photoSize.fitted(width: w, height: h) else { return image.jpegData(compressionQuality: q) }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let size = CGSize(width: fit.0, height: fit.1)
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return resized.jpegData(compressionQuality: q)
    }
}
