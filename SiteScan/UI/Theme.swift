import SwiftUI
import UIKit

// SiteScan design system (0.18 "liquid" look). 0.18.2: the palette of deepu.live: near-black ink,
// neon lime for the one accent (olive in light mode so text stays readable), with orange, sky blue,
// pink and violet as secondary colours and cream for light mode. Over a
// slow liquid gradient (UI/Glass/AmbientLook.swift), with Liquid Glass controls (UI/Glass/Glass.swift)
// and glass-look cards: a translucent fill and a lit rim. The system typeface (SF Pro) in medium
// and semibold weights, and light and dark versions of every colour. Original styling; no
// third-party brand assets or code.
//
// Efficiency: cards have no live blur and no large shadows (one small shadow in light mode), so
// scrolling costs the same as before. Real glass (blur and refraction) is only on controls.

enum Theme {
    // Palette. Each token resolves against the view's colour scheme (Settings › General › Appearance).
    static func adaptive(dark: String, light: String) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: light) : UIColor(hex: dark) })
    }
    // 0.18.2 palette (deepu.live): ink and cream neutrals, lime accent, orange for attention.
    static let bg = adaptive(dark: "#0C0F14", light: "#F2F0EA")
    static let bgRaised = adaptive(dark: "#11151B", light: "#F7F6F1")
    static let surface = adaptive(dark: "#161A22", light: "#FFFFFF")
    static let surfaceHigh = adaptive(dark: "#222733", light: "#E7E4DA")
    static let hairline = Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: "#2A2E36", alpha: 0.14) : UIColor.white.withAlphaComponent(0.09) })
    static let text = adaptive(dark: "#F2F0EA", light: "#0C0F14")
    static let textDim = adaptive(dark: "#B9BDC7", light: "#3A3F49")
    static let textFaint = adaptive(dark: "#7F8594", light: "#6A6F7A")
    /// The one accent: links, selection, primary buttons (neon lime in dark mode, olive in light mode).
    static let accent = adaptive(dark: "#DCFA5A", light: "#4D6A00")
    static let accentDeep = adaptive(dark: "#AFCF2E", light: "#3A5000")
    /// Text and icons drawn on an accent fill.
    static let onAccent = adaptive(dark: "#0C0F14", light: "#FFFFFF")
    /// Soft lime pill behind values ("Metric", "v0.18") and its text.
    static let pill = adaptive(dark: "#2B3316", light: "#E4F2B4")
    static let onPill = adaptive(dark: "#E8FA9C", light: "#2C3A00")
    /// Amber: attention and gaps (the mockup's accent).
    static let amber = adaptive(dark: "#EF8F58", light: "#C2551C")
    static let good = adaptive(dark: "#6FDDA0", light: "#15803D")
    static let warn = adaptive(dark: "#EF8F58", light: "#B4470F")
    static let bad = adaptive(dark: "#FF8F8F", light: "#BA1A1A")
    static let ap = adaptive(dark: "#8EC3F7", light: "#1D5FA8")
    static let shadow = Color(uiColor: UIColor { UIColor(hex: "#0C0F14", alpha: $0.userInterfaceStyle == .light ? 0.07 : 0) })

    // Glass look (0.18).
    /// Card and list-row fill: the surface colour, partly see-through so the gradient glows through.
    static let glassFill = Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: "#FFFFFF", alpha: 0.78) : UIColor(hex: "#161A22", alpha: 0.76) })
    /// Recessed wells (inputs, readouts) on a glass card.
    static let well = Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: "#ECE9E0", alpha: 0.9) : UIColor(hex: "#07090D", alpha: 0.55) })
    /// The lit rim: bright top-left edge, faint bottom-right edge.
    static let rimTop = Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor.white.withAlphaComponent(0.95) : UIColor.white.withAlphaComponent(0.20) })
    static let rimBottom = Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: "#2A2E36", alpha: 0.14) : UIColor.white.withAlphaComponent(0.05) })
    static let glassShadow = Color(uiColor: UIColor { UIColor(hex: "#05070A", alpha: $0.userInterfaceStyle == .light ? 0.10 : 0.35) })
    /// A lighter tone for gradients on the accent (top of primary buttons, icon tiles).
    static let accentLight = adaptive(dark: "#EEFF9E", light: "#6B8E00")
    /// Pills and panels over the live camera: a solid, slightly see-through fill instead of a live
    /// blur. A material blur re-renders with every camera frame; this costs nothing extra.
    static let hud = Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: "#FFFFFF", alpha: 0.86) : UIColor(hex: "#161A22", alpha: 0.84) })
    /// Secondary tints (Settings icons, charts): clay and sea blue.
    static let clay = adaptive(dark: "#E86BC0", light: "#B0307F")
    static let sea = adaptive(dark: "#8EC3F7", light: "#1D5FA8")
    /// Violet, the fourth accent from deepu.live (charts, Settings icons).
    static let violet = adaptive(dark: "#9B7CF0", light: "#5B3FC4")
    /// The accent as a soft vertical gradient (primary buttons, highlighted tiles).
    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accentLight, accent, accentDeep], startPoint: .top, endPoint: .bottom)
    }

    // Type: SF Pro throughout, medium and semibold weights, tabular figures for numbers.
    // Headings in Syne (bundled, SIL OFL), numbers in Space Mono; body stays SF Pro for legibility.
    // Font.custom falls back to the system face if a font file is missing.
    static func display(_ size: CGFloat = 34) -> Font { .custom("Syne-Bold", size: size, relativeTo: .largeTitle) }
    /// Page and hero titles (kept under its old name so every call site picks up the new face).
    static func serif(_ size: CGFloat = 30) -> Font { .custom("Syne-Bold", size: size, relativeTo: .largeTitle) }
    static func title(_ size: CGFloat = 20) -> Font { .custom("Syne-Bold", size: size, relativeTo: .title3) }
    static let body = Font.system(size: 15, weight: .regular)
    static let bodyBold = Font.system(size: 15, weight: .semibold)
    static let caption = Font.system(size: 12, weight: .regular)
    static let mono = Font.custom("SpaceMono-Regular", size: 13, relativeTo: .footnote)
    static func number(_ size: CGFloat = 28) -> Font { .custom("SpaceMono-Bold", size: size, relativeTo: .title) }

    static let radius: CGFloat = 14
    static let gutter: CGFloat = 16

    /// Global UIKit appearance so navigation bars, lists and sheets match.
    static func applyAppearance() {
        func dyn(_ dark: String, _ light: String, alpha: CGFloat = 1) -> UIColor {
            UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: light, alpha: alpha) : UIColor(hex: dark, alpha: alpha) }
        }
        // Bars are see-through at the top of a page (the gradient runs under them) and frosted once
        // content scrolls beneath. On iOS 26 the system draws them as Liquid Glass.
        let titles: [NSAttributedString.Key: Any] = [.foregroundColor: dyn("#F2F0EA", "#0C0F14"),
                                                     .font: UIFont(name: "Syne-Bold", size: 17) ?? UIFont.systemFont(ofSize: 17, weight: .semibold)]
        let large: [NSAttributedString.Key: Any] = [.foregroundColor: dyn("#F2F0EA", "#0C0F14"),
                                                    .font: UIFont(name: "Syne-Bold", size: 30) ?? UIFont.systemFont(ofSize: 30, weight: .bold)]
        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        nav.titleTextAttributes = titles
        nav.largeTitleTextAttributes = large
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        edge.titleTextAttributes = titles
        edge.largeTitleTextAttributes = large
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = edge
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = dyn("#DCFA5A", "#4D6A00")
        if #unavailable(iOS 26.0) {
            let tab = UITabBarAppearance()
            tab.configureWithDefaultBackground()
            tab.shadowColor = dyn("#FFFFFF", "#0C0F14", alpha: 0.08)
            UITabBar.appearance().standardAppearance = tab
            UITabBar.appearance().scrollEdgeAppearance = tab
        }
        UISegmentedControl.appearance().selectedSegmentTintColor = dyn("#DCFA5A", "#4D6A00")
        UISegmentedControl.appearance().setTitleTextAttributes([.foregroundColor: dyn("#0C0F14", "#FFFFFF"),
                                                                 .font: UIFont.systemFont(ofSize: 13, weight: .semibold)], for: .selected)
        UISegmentedControl.appearance().setTitleTextAttributes([.foregroundColor: dyn("#B9BDC7", "#3A3F49"),
                                                                 .font: UIFont.systemFont(ofSize: 13, weight: .medium)], for: .normal)
    }
}

extension AppearanceMode {
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

/// Applies Settings › General › Appearance. Sheets and full-screen covers need it too.
private struct AppColorScheme: ViewModifier {
    @ObservedObject private var app = AppSettingsStore.shared
    func body(content: Content) -> some View { content.preferredColorScheme(app.settings.appearance.scheme) }
}

extension View {
    func appColorScheme() -> some View { modifier(AppColorScheme()) }
}

// MARK: Haptics

enum Haptics {
    /// Settings › Scanning › Haptics.
    static var enabled = true
    static func tap() { guard enabled else { return }; UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7) }
    static func press() { guard enabled else { return }; UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.5) }
    static func select() { guard enabled else { return }; UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { guard enabled else { return }; UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { guard enabled else { return }; UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

// MARK: Surfaces

/// A glass-look card: a translucent fill the background glows through, a lit rim, and in light
/// mode a barely-there shadow. No live blur, so long lists scroll as cheaply as flat cards.
struct SoftSurface: ViewModifier {
    var radius: CGFloat = Theme.radius
    var fill: Color = Theme.glassFill
    var padding: CGFloat? = 16

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .padding(padding ?? 0)
            .background {
                shape.fill(fill)
                    .glassRim(shape)
                    .shadow(color: Theme.shadow, radius: 2, x: 0, y: 1)
            }
    }
}

/// A recessed well (inputs, value readouts).
struct InsetSurface: ViewModifier {
    var radius: CGFloat = 10
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Theme.well)
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            )
    }
}

extension View {
    func softSurface(radius: CGFloat = Theme.radius, fill: Color = Theme.glassFill, padding: CGFloat? = 16) -> some View {
        modifier(SoftSurface(radius: radius, fill: fill, padding: padding))
    }
    func insetSurface(radius: CGFloat = 10) -> some View { modifier(InsetSurface(radius: radius)) }

    /// Full-screen page background: the liquid gradient, drawn once and held still. Pass
    /// `animated` on the few screens allowed to move (Home, About); PowerPolicy still decides.
    func themedBackground(animated: Bool = false) -> some View {
        background(AuroraBackground(animated: animated).ignoresSafeArea())
    }

    /// Styling for Form/List-based screens and sheets.
    func themedForm(animated: Bool = false) -> some View {
        self.scrollContentBackground(.hidden)
            .background(AuroraBackground(animated: animated).ignoresSafeArea())
            .tint(Theme.accent)
    }
}

// MARK: Buttons

/// Press feedback for tappable cards and rows: a slight dim and a haptic tick.
struct TactileStyle: ButtonStyle {
    var scale: CGFloat = 0.985
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { Haptics.press() } }
    }
}

/// The main action on a screen: a glossy lime liquid-glass capsule, 48 pt tall.
/// Before iOS 26: an accent gradient with a lit rim and a darker bottom lip, like the glossy
/// buttons on deepu.live.
struct PrimaryButtonStyle: ButtonStyle {
    /// Compact: sized to its label, 40 pt tall (header actions such as "New site").
    var compact = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 15 : 16, weight: .semibold))
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 40 : 48)
            .padding(.horizontal, compact ? 16 : 18)
            .background { PrimaryFill(pressed: configuration.isPressed) }
            .glossSheen(in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .modifier(LiquidPress(pressed: configuration.isPressed))
    }
}

private struct PrimaryFill: View {
    let pressed: Bool
    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            Capsule().fill(Color.clear).liquidGlass(in: Capsule(), tint: Theme.accent, interactive: true)
        } else {
            legacy
        }
        #else
        legacy
        #endif
    }
    private var legacy: some View {
        Capsule().fill(Theme.accentDeep)
            .overlay(Capsule().fill(Theme.accentGradient).padding(.bottom, pressed ? 1 : 3))
            .overlay(Capsule().fill(Color.black.opacity(pressed ? 0.10 : 0)))
            .glassRim(Capsule())
            .shadow(color: Theme.accent.opacity(0.28), radius: 6, x: 0, y: 3)
    }
}

/// Secondary actions: a clear liquid-glass capsule, text in the body colour.
struct GhostButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 16)
            .background { Capsule().fill(Color.clear).liquidGlass(in: Capsule(), interactive: true) }
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .modifier(LiquidPress(pressed: configuration.isPressed))
    }
}

// MARK: Building blocks

/// Small uppercase label used as section titles and field captions.
struct Eyebrow: View {
    let text: String
    var color: Color = Theme.textDim
    init(_ text: String, color: Color = Theme.textDim) { self.text = text; self.color = color }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(color)
    }
}

struct SectionTitle: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Eyebrow(title)
            Spacer()
            if let trailing { Text(trailing).font(Theme.caption).foregroundStyle(Theme.textFaint) }
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
    }
}

/// A big number with a caption.
struct StatTile: View {
    let value: String
    let label: String
    var tint: Color = Theme.text
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(Theme.number(26)).foregroundStyle(tint)
                .contentTransition(.numericText())
            Text(label).font(Theme.caption).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Square action tile with an SF Symbol.
struct ActionTile: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var highlighted = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: { Haptics.tap(); action() }) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(highlighted ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.accent.opacity(0.14)))
                        .glassRim(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay { if highlighted { GlossSheen(delay: 0.6).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous)) } }
                        .frame(width: 38, height: 38)
                    Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                        .foregroundStyle(highlighted ? Theme.onAccent : Theme.accent)
                }
                Spacer(minLength: 0)
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    .multilineTextAlignment(.leading).lineLimit(2)
                if let subtitle {
                    Text(subtitle).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            .softSurface(padding: 14)
            .opacity(enabled ? 1 : 0.38)
        }
        .buttonStyle(TactileStyle())
        .disabled(!enabled)
    }
}

/// Pill tag.
struct Chip: View {
    let text: String
    var color: Color = Theme.textDim
    var filled = false
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(filled ? Theme.onAccent : color)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(filled ? color : color.opacity(0.14)))
            // A chip never wraps mid-word ("Draf / t"); the text beside it truncates instead.
            .fixedSize()
    }
}

/// Selectable filter chip.
struct FilterChip: View {
    let text: String
    var symbol: String? = nil
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: { Haptics.select(); action() }) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .bold)) }
                Text(text).font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(selected ? Theme.onAccent : Theme.text)
            .padding(.horizontal, 13).padding(.vertical, 8)
            .background {
                // Flat fills (no live glass): filter rows can hold a dozen chips.
                if selected {
                    Capsule().fill(Theme.accentGradient).glassRim(Capsule())
                } else {
                    Capsule().fill(Theme.glassFill).glassRim(Capsule())
                }
            }
        }
        .buttonStyle(TactileStyle(scale: 0.94))
    }
}

/// Horizontal meter, e.g. confirmation progress or dB per band.
struct Meter: View {
    let fraction: Double
    var tint: Color = Theme.accent
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surfaceHigh.opacity(0.8))
                Capsule().fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, g.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
    }
}

/// Three small bars showing loss per band.
struct BandBars: View {
    let values: BandValues
    var maxDb: Double = 30
    var body: some View {
        HStack(spacing: 10) {
            ForEach(WiFiBand.allCases) { b in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 3) {
                        Text(b.rawValue).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textFaint)
                        Text(String(format: values[b] < 10 ? "%.1f" : "%.0f", values[b]))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.text)
                    }
                    Meter(fraction: values[b] / maxDb, tint: tint(for: values[b]), height: 4)
                }
            }
        }
    }

    private func tint(for db: Double) -> Color {
        db < 5 ? Theme.good : (db < 15 ? Theme.accent : Theme.bad)
    }
}

/// A labelled row inside a card.
struct ValueRow: View {
    let label: String
    let value: String
    var valueColor: Color = Theme.text
    var body: some View {
        HStack {
            Text(label).font(Theme.body).foregroundStyle(Theme.textDim)
            Spacer()
            Text(value).font(Theme.bodyBold).foregroundStyle(valueColor).multilineTextAlignment(.trailing)
        }
    }
}

struct Swatch: View {
    let hex: String
    var size: CGFloat = 12
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Color(hex: hex))
            .frame(width: size, height: size)
            .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).strokeBorder(.white.opacity(0.15)))
    }
}
