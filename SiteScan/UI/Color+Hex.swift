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
}

extension Double {
    var cm: String { "\(Int((self * 100).rounded())) cm" }
    var metres: String { String(format: "%.2f m", self) }
    var dB: String { String(format: "%.0f dB", self) }
}
