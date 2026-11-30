import Foundation

// ITU-R P.2040-3 (08/2023), "Effects of building materials and structures on radiowave
// propagation above about 100 MHz".
//  - Material properties: Table 3. Real relative permittivity eps' = a * f^b and
//    conductivity sigma = c * f^d (S/m), f in GHz.
//  - Complex permittivity: eps = eps' - j * sigma / (2 pi f eps0) = eps' - j * 17.98 * sigma / f_GHz.
//  - Loss through one homogeneous slab at normal incidence, including both interface
//    reflections and multiple internal reflections (the single-layer case of section 3).
// Used here to (1) scale a material's 5 GHz planning value to 2.4 and 6 GHz, the same idea
// Hamina documents ("a curve, depending on the selected material type, from an ITU paper"),
// and (2) show a physics reference value next to each planning value.

enum ITUMaterialClass: String, Codable, CaseIterable {
    case concrete, brick, plasterboard, wood, glass, ceilingBoard = "ceiling_board",
         chipboard, plywood, marble, floorboard, metal

    /// (a, b, c, d) from ITU-R P.2040-3 Table 3, plus the frequency range the fit was made over (GHz).
    var coefficients: (a: Double, b: Double, c: Double, d: Double, range: ClosedRange<Double>) {
        switch self {
        case .concrete:     return (5.24, 0, 0.0462, 0.7822, 1...100)
        case .brick:        return (3.91, 0, 0.0238, 0.16, 1...10)
        case .plasterboard: return (2.73, 0, 0.0085, 0.9395, 1...100)
        case .wood:         return (1.99, 0, 0.0047, 1.0718, 0.001...100)
        case .glass:        return (6.31, 0, 0.0036, 1.3394, 0.1...100)
        case .ceilingBoard: return (1.48, 0, 0.0011, 1.0750, 1...100)
        case .chipboard:    return (2.58, 0, 0.0217, 0.7800, 1...100)
        case .plywood:      return (2.71, 0, 0.33, 0, 1...40)
        case .marble:       return (7.074, 0, 0.0055, 0.9262, 1...60)
        case .floorboard:   return (3.66, 0, 0.0044, 1.3515, 50...100) // fit is above 50 GHz: extrapolated for Wi-Fi
        case .metal:        return (1, 0, 1e7, 0, 1...100)
        }
    }

    var label: String {
        switch self {
        case .concrete: return "Concrete"
        case .brick: return "Brick"
        case .plasterboard: return "Plasterboard"
        case .wood: return "Wood"
        case .glass: return "Glass"
        case .ceilingBoard: return "Ceiling board"
        case .chipboard: return "Chipboard"
        case .plywood: return "Plywood"
        case .marble: return "Marble"
        case .floorboard: return "Floorboard"
        case .metal: return "Metal"
        }
    }
}

struct Complex {
    var re: Double
    var im: Double
    init(_ re: Double, _ im: Double = 0) { self.re = re; self.im = im }

    static func + (a: Complex, b: Complex) -> Complex { Complex(a.re + b.re, a.im + b.im) }
    static func - (a: Complex, b: Complex) -> Complex { Complex(a.re - b.re, a.im - b.im) }
    static func * (a: Complex, b: Complex) -> Complex { Complex(a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re) }
    static func / (a: Complex, b: Complex) -> Complex {
        let d = b.re * b.re + b.im * b.im
        return Complex((a.re * b.re + a.im * b.im) / d, (a.im * b.re - a.re * b.im) / d)
    }
    var magnitude: Double { (re * re + im * im).squareRoot() }

    /// Principal square root.
    var squareRoot: Complex {
        let m = magnitude
        let r = ((m + re) / 2).squareRoot()
        let i = ((m - re) / 2).squareRoot()
        return Complex(r, im < 0 ? -i : i)
    }
}

enum ITUP2040 {
    /// Complex relative permittivity (eps' - j eps'') at frequency f (GHz).
    static func permittivity(_ m: ITUMaterialClass, ghz f: Double) -> Complex {
        let k = m.coefficients
        let epsReal = k.a * pow(f, k.b)
        let sigma = k.c * pow(f, k.d)
        let epsImag = 17.98 * sigma / f
        return Complex(epsReal, -epsImag)
    }

    /// Loss in dB for one pass through a slab of thickness d (m) at normal incidence.
    /// Uses the power (incoherent) sum of the multiple internal reflections, so thin slabs
    /// don't show the sharp interference ripples a coherent model gives; real walls are not
    /// uniform enough for those ripples to matter. Capped at 80 dB (metal is effectively opaque).
    static func slabLossDb(_ m: ITUMaterialClass, thicknessM d: Double, ghz f: Double) -> Double {
        guard d > 0 else { return 0 }
        if m == .metal { return 80 }
        let eps = permittivity(m, ghz: f)
        let n = eps.squareRoot                                   // complex refractive index n' - j n''
        let one = Complex(1)
        let gamma = (one - n) / (one + n)                        // air -> material reflection coefficient
        let r = gamma.magnitude * gamma.magnitude                // power reflectance
        let k0 = 2 * Double.pi * f / 0.299792458                 // free-space wavenumber, rad/m (f in GHz)
        let a = exp(-2 * k0 * abs(n.im) * d)          // one-way power transmission inside the slab
        let t = (1 - r) * (1 - r) * a / (1 - r * r * a * a)
        guard t > 0 else { return 80 }
        return min(80, -10 * log10(t))
    }

    static func slabLoss(_ m: ITUMaterialClass, thicknessM d: Double) -> BandValues {
        BandValues(slabLossDb(m, thicknessM: d, ghz: WiFiBand.ghz2_4.centreMHz / 1000),
                   slabLossDb(m, thicknessM: d, ghz: WiFiBand.ghz5.centreMHz / 1000),
                   slabLossDb(m, thicknessM: d, ghz: WiFiBand.ghz6.centreMHz / 1000))
    }

    /// Ratio of loss at each band to loss at 5 GHz for this material and thickness.
    /// Falls back to 1 when the slab is nearly transparent (reflection noise dominates).
    static func bandRatios(_ m: ITUMaterialClass, thicknessM d: Double) -> (b24: Double, b6: Double) {
        if m == .metal { return (1, 1) }
        let l = slabLoss(m, thicknessM: d)
        guard l.ghz5 > 0.5 else { return (1, 1) }
        return (l.ghz2_4 / l.ghz5, l.ghz6 / l.ghz5)
    }
}
