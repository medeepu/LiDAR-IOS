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
