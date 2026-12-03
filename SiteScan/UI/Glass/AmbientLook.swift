import SwiftUI
import UIKit

// The 0.18 look: a slow liquid gradient behind every screen and a liquid-metal SiteScan mark.
// Both are drawn by small Metal shaders (SiteScanShaders.metal).
//
// Heat and battery (see PowerPolicy › AmbientMotion):
// - Every screen draws the gradient once and holds it still. Only screens that ask for motion
//   (Home, About, What's new, onboarding) animate it, and the logo, at up to 30 fps.
// - Motion stops during any scan or AR screen, in Low Power Mode, once the phone is past Cool,
//   when live effects are reduced, with Reduce Motion, when the app is in the background, and
//   when the screen is off screen. By default it also eases to a stop after about 15 s.
// - During a scan the gradient is not drawn at all (a plain fill instead), so no shader ever
//   runs behind the camera.

/// Drives ambient animation time for its content, within PowerPolicy's limits. When motion is not
/// allowed the content gets a fixed time and the timeline is paused, so nothing redraws.
struct AmbientClock<Content: View>: View {
    /// False draws one still frame (most screens).
    var animated: Bool
    @ViewBuilder var content: (Double) -> Content

    init(animated: Bool, @ViewBuilder content: @escaping (Double) -> Content) {
        self.animated = animated
        self.content = content
    }

    @ObservedObject private var power = PowerMonitor.shared
    @ObservedObject private var app = AppSettingsStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    /// Animation time when the clock last stopped, and when the current run started.
    @State private var held: Double = 0
    @State private var runStart: Date?
    @State private var finished = false

    /// A pleasant still frame (the gradient's resting position).
    private static var restTime: Double { 42 }

    private var setting: AmbientMotion { app.settings.ambientMotion }

    private var running: Bool {
        animated && visible && !finished && scenePhase == .active
            && AmbientMotion.allowed(setting: setting, tier: power.tier, thermal: power.thermal,
                                     lowPowerMode: power.lowPowerMode, activeScans: power.activeScans,
                                     reduceMotion: reduceMotion)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / AmbientMotion.maxFPS, paused: !running)) { ctx in
            content(Self.restTime + time(at: ctx.date))
        }
        .onAppear { visible = true; finished = false }
        .onDisappear { visible = false }
        .onChange(of: running) { _, now in
            if now {
                runStart = Date()
            } else if let start = runStart {
                held = time(at: Date(), start: start)
                runStart = nil
            }
        }
        .task(id: running) {
            // Brief: stop the clock (and its redraws) once it has eased to a stop.
            guard running, setting == .brief else { return }
            try? await Task.sleep(nanoseconds: UInt64((AmbientMotion.briefRunS + AmbientMotion.briefEaseS + 0.1) * 1e9))
            if !Task.isCancelled { finished = true }
        }
    }

    private func time(at date: Date, start: Date? = nil) -> Double {
        guard let s = start ?? runStart else { return held }
        // Each run continues from where the last one held, so the picture never jumps.
        return (held + setting.animationTime(elapsed: date.timeIntervalSince(s))).truncatingRemainder(dividingBy: 3600)
    }
}

/// The colours of the gradient for light and dark appearance.
private struct AuroraPalette {
    var base: Color, c1: Color, c2: Color, c3: Color, grain: Float

    static func forScheme(_ scheme: ColorScheme) -> AuroraPalette {
        if scheme == .dark {
            // deepu.live ink with a lime glow, an orange haze and a violet-blue depth.
            return AuroraPalette(base: Color(hex: "#0C0F14"), c1: Color(hex: "#2E3A10"), c2: Color(hex: "#3D2416"),
                                 c3: Color(hex: "#1F2147"), grain: 0.035)
        }
        // Cream with a lime mist, a peach warmth and a sky-blue haze: quiet enough for text on top.
        return AuroraPalette(base: Color(hex: "#F2F0EA"), c1: Color(hex: "#E7F5B8"), c2: Color(hex: "#F8DCC8"),
                             c3: Color(hex: "#DCE8F7"), grain: 0.025)
    }
}

/// Full-screen liquid gradient. Still unless `animated`, and within PowerPolicy's limits.
struct AuroraBackground: View {
    var animated = false
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var power = PowerMonitor.shared

    var body: some View {
        if power.activeScans > 0 {
            // A scan or AR screen is open: no shader behind the camera.
            Theme.bg
        } else {
            let pal = AuroraPalette.forScheme(scheme)
            AmbientClock(animated: animated) { t in
                GeometryReader { g in
                    Rectangle()
                        .fill(pal.base)
                        .colorEffect(ShaderLibrary.sitescanAurora(
                            .float2(g.size), .float(Float(t)),
                            .color(pal.base), .color(pal.c1), .color(pal.c2), .color(pal.c3), .float(pal.grain)))
                        // Rendered into one cached layer: a still frame is not redrawn while
                        // content scrolls over it.
                        .drawingGroup()
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: The SiteScan mark

/// The SiteScan mark: viewfinder corners around a floor plan with an access point. Matches the
/// app icon; drawn from strokes in one layer so it is sharp at any size and the strokes merge.
struct SiteScanMark: View {
    var color: Color = .white

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height)
            let o = CGPoint(x: (size.width - s) / 2, y: (size.height - s) / 2)
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
            let w = s * 0.085
            let shading = GraphicsContext.Shading.color(color)
            // Viewfinder corners.
            var corners = Path()
            let a: CGFloat = 0.08, b: CGFloat = 0.92, l: CGFloat = 0.22
            for (cx, cy, dx, dy) in [(a, a, 1.0, 1.0), (b, a, -1.0, 1.0), (a, b, 1.0, -1.0), (b, b, -1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                corners.move(to: pt(cx, cy + dy * l))
                corners.addLine(to: pt(cx, cy))
                corners.addLine(to: pt(cx + dx * l, cy))
            }
            ctx.stroke(corners, with: shading, style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
            // Floor plan: an outline with two inner walls, as on the app icon.
            var plan = Path()
            plan.addRect(CGRect(origin: pt(0.30, 0.30), size: CGSize(width: 0.40 * s, height: 0.40 * s)))
            plan.move(to: pt(0.30, 0.53)); plan.addLine(to: pt(0.44, 0.53))
            plan.move(to: pt(0.54, 0.53)); plan.addLine(to: pt(0.54, 0.70))
            ctx.stroke(plan, with: shading, style: StrokeStyle(lineWidth: w * 0.62, lineCap: .round, lineJoin: .round))
            // The access point and one signal arc.
            let c = pt(0.585, 0.445), r = s * 0.05
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: shading)
            var arc = Path()
            arc.addArc(center: c, radius: s * 0.11, startAngle: .degrees(215), endAngle: .degrees(325), clockwise: false)
            ctx.stroke(arc, with: shading, style: StrokeStyle(lineWidth: w * 0.56, lineCap: .round))
        }
    }
}

/// The mark in flowing liquid chrome (Home, onboarding, About). Still unless `animated`.
struct LiquidMark: View {
    var size: CGFloat = 44
    var animated = true

    var body: some View {
        AmbientClock(animated: animated) { t in
            SiteScanMark()
                .frame(width: size, height: size)
                .layerEffect(ShaderLibrary.sitescanLiquidMetal(.float2(CGSize(width: size, height: size)), .float(Float(t)),
                                                               .color(Color(hex: "#9DBF1E"))),
                             maxSampleOffset: CGSize(width: 3, height: 3))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("SiteScan")
    }
}

/// Mark, wordmark and a line under it, on a glass plate (About, What's new).
struct LiquidBrandHeader: View {
    var subtitle: String
    var markSize: CGFloat = 64

    var body: some View {
        VStack(spacing: 10) {
            LiquidMark(size: markSize)
                .padding(14)
                .liquidGlass(in: RoundedRectangle(cornerRadius: markSize * 0.42, style: .continuous))
            Text("SiteScan").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text)
            Text(subtitle).font(Theme.caption).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
    }
}
