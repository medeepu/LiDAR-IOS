import SwiftUI

// Confirmation for deletes and other changes that can't be undone, as a themed bottom sheet:
// an icon, a plain title, what will be removed as a short list, and a full-width action in the
// tone of the change. Replaces the system action sheet, which can't be themed.
//
// Cost: a small sheet, shown only on request.

struct ConfirmSpec {
    enum Tone { case destructive, caution }

    var title: String
    var message: String
    /// What the change touches, one line each: (SF Symbol, text).
    var details: [(symbol: String, text: String)] = []
    var confirmLabel: String
    var symbol: String = "trash"
    var tone: Tone = .destructive
    /// When set, the action stays disabled until this is typed (for whole sites).
    var typeToConfirm: String? = nil
    var cancelLabel: String = "Cancel"
    var action: () -> Void
}

extension View {
    /// Shows `spec` as a confirmation sheet while `isPresented` is true.
    func confirmSheet(isPresented: Binding<Bool>, _ spec: @escaping () -> ConfirmSpec) -> some View {
        sheet(isPresented: isPresented) {
            ConfirmSheetView(spec: spec(), isPresented: isPresented)
        }
    }

    /// Shows the confirmation for `item` while it is set; it is cleared when the sheet closes.
    func confirmSheet<Item>(item: Binding<Item?>, _ spec: @escaping (Item) -> ConfirmSpec) -> some View {
        let shown = Binding<Bool>(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
        return sheet(isPresented: shown) {
            ConfirmSheetHost(current: item.wrappedValue.map(spec), isPresented: shown)
        }
    }
}

/// Keeps the spec the sheet opened with, so it doesn't go blank while it slides away after the
/// item is cleared.
private struct ConfirmSheetHost: View {
    let current: ConfirmSpec?
    @Binding var isPresented: Bool
    @State private var kept: ConfirmSpec?

    init(current: ConfirmSpec?, isPresented: Binding<Bool>) {
        self.current = current
        _isPresented = isPresented
        _kept = State(initialValue: current)
    }

    var body: some View {
        if let s = kept ?? current { ConfirmSheetView(spec: s, isPresented: $isPresented) }
    }
}

struct ConfirmSheetView: View {
    let spec: ConfirmSpec
    @Binding var isPresented: Bool
    @State private var typed = ""
    @State private var height: CGFloat = 340

    private var tint: Color { spec.tone == .destructive ? Theme.bad : Theme.warn }
    private var unlocked: Bool {
        guard let need = spec.typeToConfirm else { return true }
        return typed.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(need) == .orderedSame
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    Circle().fill(tint.opacity(0.14)).frame(width: 48, height: 48)
                    Image(systemName: spec.symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(spec.title).font(Theme.title(19)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(spec.message).font(Theme.caption).foregroundStyle(Theme.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !spec.details.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(spec.details.enumerated()), id: \.offset) { i, d in
                        if i > 0 { Divider().overlay(Theme.hairline) }
                        HStack(spacing: 12) {
                            Image(systemName: d.symbol).font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.textDim).frame(width: 20)
                            Text(d.text).font(Theme.body).foregroundStyle(Theme.text)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10).padding(.horizontal, 12)
                    }
                }
                .insetSurface()
            }

            if let need = spec.typeToConfirm {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Type \(need) to confirm").font(Theme.caption).foregroundStyle(Theme.textDim)
                    TextField(need, text: $typed)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(.horizontal, 12).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.glassFill)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(unlocked ? tint.opacity(0.6) : Theme.hairline, lineWidth: 1)))
                }
            }

            VStack(spacing: 10) {
                Button {
                    Haptics.warning()
                    spec.action()
                    isPresented = false
                } label: {
                    Text(spec.confirmLabel)
                }
                .buttonStyle(ToneButtonStyle(tint: tint))
                .disabled(!unlocked)

                Button(spec.cancelLabel) { isPresented = false }
                    .buttonStyle(GhostButtonStyle())
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 26)
        .padding(.bottom, 12)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { height = g.size.height }
                .onChange(of: g.size.height) { _, h in height = h }
        })
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
        .presentationBackground(Theme.bgRaised)
    }
}

/// A full-width button filled with a status colour (red for deletes, amber for cautions).
struct ToneButtonStyle: ButtonStyle {
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(configuration.isPressed ? 0.8 : 1)))
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The confirmation for deleting a floor, shared by the site and building pages.
enum FloorDeleteSpec {
    static func make(_ f: Floor, action: @escaping () -> Void) -> ConfirmSpec {
        ConfirmSpec(title: "Delete \(f.name)?",
                    message: "The floor is removed from the site. This can't be undone, except from a backup.",
                    details: [("square.split.bottomrightquarter", FloorVersioning.plural(f.rooms.count, "room") + ", "
                                + FloorVersioning.plural(f.walls.count, "wall")),
                              ("wifi.router", FloorVersioning.plural(f.accessPoints.count, "access point")),
                              ("clock.arrow.circlepath", "Plan, scans, photos and version history")],
                    confirmLabel: "Delete floor", action: action)
    }
}
