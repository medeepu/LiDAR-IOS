import SwiftUI
import UIKit

// SiteScan design system: dark, high-contrast, soft-depth surfaces, bold type, one restrained
// accent, tactile press states and haptics. Original styling; no third-party brand assets.

enum Theme {
    // Palette: dark is the house look; light is for bright sites and printed screenshots.
    // Each token resolves against the view's colour scheme (Settings › General › Appearance).
    static func adaptive(dark: String, light: String) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: light) : UIColor(hex: dark) })
    }
    static let bg = adaptive(dark: "#0A0A0C", light: "#F4F4F6")
    static let bgRaised = adaptive(dark: "#111114", light: "#FAFAFB")
    static let surface = adaptive(dark: "#16161A", light: "#FFFFFF")
    static let surfaceHigh = adaptive(dark: "#1E1E23", light: "#ECECEF")
    static let hairline = Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor.black.withAlphaComponent(0.09) : UIColor.white.withAlphaComponent(0.07) })
    static let text = adaptive(dark: "#F4F4F5", light: "#141416")
    static let textDim = adaptive(dark: "#9A9AA2", light: "#5A5A63")
    static let textFaint = adaptive(dark: "#5E5E66", light: "#9A9AA2")
    static let accent = adaptive(dark: "#D9B77E", light: "#9A7438")          // champagne, used sparingly
    static let accentDeep = adaptive(dark: "#A8854C", light: "#7D5C27")
    static let good = adaptive(dark: "#47D6A0", light: "#13865C")
    static let warn = adaptive(dark: "#F2B04A", light: "#A86A0C")
    static let bad = adaptive(dark: "#FF6B6B", light: "#C93A3A")
    static let ap = adaptive(dark: "#47D6A0", light: "#13865C")
    static let shadow = Color(uiColor: UIColor { UIColor.black.withAlphaComponent($0.userInterfaceStyle == .light ? 0.08 : 0.55) })

    // Type
    static func display(_ size: CGFloat = 34) -> Font { .system(size: size, weight: .heavy, design: .default) }
    static func serif(_ size: CGFloat = 30) -> Font { .system(size: size, weight: .semibold, design: .serif) }
    static func title(_ size: CGFloat = 20) -> Font { .system(size: size, weight: .bold) }
    static let body = Font.system(size: 15, weight: .regular)
    static let bodyBold = Font.system(size: 15, weight: .semibold)
    static let caption = Font.system(size: 12, weight: .medium)
    static let mono = Font.system(size: 13, weight: .semibold, design: .monospaced)
    static func number(_ size: CGFloat = 28) -> Font { .system(size: size, weight: .bold, design: .rounded).monospacedDigit() }

    static let radius: CGFloat = 22
    static let gutter: CGFloat = 18

    /// Global UIKit appearance so navigation bars, lists and sheets match.
    static func applyAppearance() {
        func dyn(_ dark: String, _ light: String, alpha: CGFloat = 1) -> UIColor {
            UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: light, alpha: alpha) : UIColor(hex: dark, alpha: alpha) }
        }
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundColor = dyn("#0A0A0C", "#F4F4F6", alpha: 0.92)
        nav.titleTextAttributes = [.foregroundColor: dyn("#F4F4F5", "#141416"),
                                   .font: UIFont.systemFont(ofSize: 16, weight: .bold)]
        nav.largeTitleTextAttributes = [.foregroundColor: dyn("#F4F4F5", "#141416"),
                                        .font: UIFont.systemFont(ofSize: 32, weight: .heavy)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = dyn("#D9B77E", "#9A7438")
        UISegmentedControl.appearance().selectedSegmentTintColor = dyn("#2A2A30", "#FFFFFF")
        UISegmentedControl.appearance().setTitleTextAttributes([.foregroundColor: dyn("#F4F4F5", "#141416")], for: .selected)
        UISegmentedControl.appearance().setTitleTextAttributes([.foregroundColor: dyn("#9A9AA2", "#5A5A63")], for: .normal)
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

/// A raised, soft-depth card: dark fill, a faint top highlight, and a deep drop shadow.
struct SoftSurface: ViewModifier {
    var radius: CGFloat = Theme.radius
    var fill: Color = Theme.surface
    var padding: CGFloat? = 18

    func body(content: Content) -> some View {
        content
            .padding(padding ?? 0)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(colors: [fill.opacity(1), fill.opacity(0.92)], startPoint: .top, endPoint: .bottom))
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [Theme.hairline, Theme.hairline.opacity(0.3)],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    )
                    .shadow(color: Theme.shadow, radius: 18, x: 0, y: 12)
                    .shadow(color: .white.opacity(0.025), radius: 2, x: 0, y: -1)
            }
    }
}

/// A recessed well (inputs, value readouts).
struct InsetSurface: ViewModifier {
    var radius: CGFloat = 14
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Theme.bg)
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1))
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.04), lineWidth: 1).padding(1))
            )
    }
}

extension View {
    func softSurface(radius: CGFloat = Theme.radius, fill: Color = Theme.surface, padding: CGFloat? = 18) -> some View {
        modifier(SoftSurface(radius: radius, fill: fill, padding: padding))
    }
    func insetSurface(radius: CGFloat = 14) -> some View { modifier(InsetSurface(radius: radius)) }

    /// Full-screen dark backdrop with a faint top glow.
    func themedBackground() -> some View {
        background(
            ZStack {
                Theme.bg
                RadialGradient(colors: [Theme.accent.opacity(0.07), .clear], center: .top, startRadius: 0, endRadius: 420)
            }
            .ignoresSafeArea()
        )
    }

    /// Dark styling for Form/List-based sheets.
    func themedForm() -> some View {
        self.scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .tint(Theme.accent)
    }
}

// MARK: Buttons

/// Tactile press: sinks slightly with a haptic tick.
struct TactileStyle: ButtonStyle {
    var scale: CGFloat = 0.965
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.03 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.62), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { Haptics.press() } }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(Color(hex: "#141414"))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 17)
            .background(
                Capsule().fill(LinearGradient(colors: [Theme.accent, Theme.accentDeep], startPoint: .top, endPoint: .bottom))
                    .shadow(color: Theme.accent.opacity(configuration.isPressed ? 0.15 : 0.32), radius: 16, y: 8)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.6), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { Haptics.press() } }
    }
}

struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(Capsule().fill(Theme.surfaceHigh).overlay(Capsule().strokeBorder(Theme.hairline)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.6), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { Haptics.press() } }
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
            .font(.system(size: 11, weight: .bold))
            .tracking(1.6)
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
                    Circle().fill(highlighted ? Theme.accent.opacity(0.16) : Theme.surfaceHigh)
                        .frame(width: 40, height: 40)
                    Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(highlighted ? Theme.accent : Theme.text)
                }
                Spacer(minLength: 0)
                Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    .multilineTextAlignment(.leading).lineLimit(2)
                if let subtitle {
                    Text(subtitle).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
            .softSurface(radius: 20, padding: 16)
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
            .font(.system(size: 11, weight: .bold))
            .lineLimit(1)
            .foregroundStyle(filled ? Color(hex: "#141414") : color)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Capsule().fill(filled ? color : color.opacity(0.12)))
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
                Text(text).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(selected ? Color(hex: "#141414") : Theme.text)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Capsule().fill(selected ? Theme.accent : Theme.surfaceHigh))
            .overlay(Capsule().strokeBorder(selected ? .clear : Theme.hairline))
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
                Capsule().fill(Theme.bg)
                Capsule().fill(LinearGradient(colors: [tint.opacity(0.7), tint], startPoint: .leading, endPoint: .trailing))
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
                            .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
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
