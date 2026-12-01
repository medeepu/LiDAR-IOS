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
