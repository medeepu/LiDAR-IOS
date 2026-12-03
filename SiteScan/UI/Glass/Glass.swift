import SwiftUI

// Liquid glass for SiteScan's controls (0.18).
//
// On iOS 26 this is Apple's own Liquid Glass (.glassEffect): it bends and lights what is behind
// it and reacts to touch. Earlier iOS gets a frosted material with a lit rim instead. Glass is for
// the controls layer (buttons, chips, search, floating bars, the brand plate), as Apple advises;
// content cards use a translucent fill with the same lit rim and no live blur, which keeps long
// lists cheap to scroll.
//
// The `#if compiler(>=6.2)` guard lets the project still build with Xcode 16 (no iOS 26 SDK);
// then every device gets the fallback.

extension View {
    /// Liquid glass in `shape`. `tint` colours it (primary actions); `interactive` lets it react
    /// to touch on iOS 26.
    @ViewBuilder
    func liquidGlass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(GlassStyle.make(tint: tint, interactive: interactive), in: shape)
        } else {
            self.modifier(FrostedGlass(shape: shape, tint: tint))
        }
        #else
        self.modifier(FrostedGlass(shape: shape, tint: tint))
        #endif
    }

    /// The lit rim used on glass and glass-look cards: bright along the top-left edge, fading
    /// round to a faint line at the bottom-right.
    func glassRim<S: InsettableShape>(_ shape: S, width: CGFloat = 1) -> some View {
        overlay(shape.strokeBorder(LinearGradient(colors: [Theme.rimTop, Theme.rimBottom, Theme.rimTop.opacity(0.35)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: width)
            .allowsHitTesting(false))
    }

    /// A floating bar (bottom action bars, overlays on plans): glass on iOS 26, material before.
    func glassBar(radius: CGFloat = 18) -> some View {
        liquidGlass(in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
private enum GlassStyle {
    static func make(tint: Color?, interactive: Bool) -> Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint) }
        if interactive { g = g.interactive() }
        return g
    }
}
#endif

/// Before iOS 26: a frosted material, an optional tint wash and the lit rim.
private struct FrostedGlass<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?
    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint { shape.fill(tint.opacity(0.85)) }
                    shape.stroke(LinearGradient(colors: [Theme.rimTop, Theme.rimBottom, Theme.rimTop.opacity(0.35)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                }
                .shadow(color: Theme.glassShadow, radius: 8, x: 0, y: 3)
            }
    }
}

/// Spring press used by glass buttons: a small squash, like pressing into liquid.
struct LiquidPress: ViewModifier {
    let pressed: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed ? 0.965 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.62), value: pressed)
            .onChange(of: pressed) { _, p in if p { Haptics.press() } }
    }
}

// MARK: One-shot motion (0.18.1)
//
// Heat and battery: these run once when a view first appears (a spring of about half a second,
// or one sheen sweep), then nothing redraws. They are skipped with Reduce Motion, in Low Power
// Mode, during a scan and when the phone is warm (MotionGate.oneShotAllowed).

@MainActor
enum MotionGate {
    /// One-shot entrance and sheen animations: cheap, but still skipped when saving power.
    static var oneShotAllowed: Bool {
        let p = PowerMonitor.shared
        return !UIAccessibility.isReduceMotionEnabled && !p.lowPowerMode && p.activeScans == 0
            && p.thermal <= .fair && AppSettingsStore.shared.settings.ambientMotion != .off
    }
}

/// Cards rise and fade in once, staggered by `index`.
private struct Reveal: ViewModifier {
    let index: Int
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 16)
            .scaleEffect(shown ? 1 : 0.97, anchor: .top)
            .onAppear {
                guard !shown else { return }
                guard MotionGate.oneShotAllowed else { shown = true; return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.8).delay(Double(min(index, 10)) * 0.045)) { shown = true }
            }
    }
}

/// A glossy highlight that sweeps across once, like light running over wet glass.
struct GlossSheen: View {
    var delay: Double = 0.35
    @State private var x: CGFloat = -0.7
    var body: some View {
        GeometryReader { g in
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.38), .white.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: g.size.width * 0.4, height: g.size.height * 2.2)
                .rotationEffect(.degrees(18))
                .offset(x: x * g.size.width, y: -g.size.height * 0.6)
        }
        .allowsHitTesting(false)
        .blendMode(.plusLighter)
        .onAppear {
            guard MotionGate.oneShotAllowed else { x = 1.6; return }
            withAnimation(.easeInOut(duration: 1.15).delay(delay)) { x = 1.6 }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Rise-and-fade entrance, once (staggered by `index`).
    func reveal(_ index: Int = 0) -> some View { modifier(Reveal(index: index)) }

    /// A one-time glossy sweep clipped to `shape`.
    func glossSheen<S: Shape>(in shape: S, delay: Double = 0.35) -> some View {
        overlay(GlossSheen(delay: delay).clipShape(shape))
    }
}
