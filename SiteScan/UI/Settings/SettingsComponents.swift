import SwiftUI

// Building blocks for Settings (0.18, after Deepu's "Survey Settings" mockup): a page header with
// a title and a breadcrumb line, uppercase sub-section labels over rounded cards, and rows with a
// title, a one-line description and a value pill, toggle, stepper or chevron on the right.
// Plain views in a ScrollView (no Form), so every page shares one look.

/// Page header: big title and a subtitle (breadcrumb), with the brand mark on the right.
struct SettingsHeader: View {
    let title: String
    var subtitle: String
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.display(28)).foregroundStyle(Theme.text).lineLimit(2)
                Text(subtitle).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
            }
            Spacer(minLength: 8)
            LiquidMark(size: 24)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accentGradient))
                .glossSheen(in: RoundedRectangle(cornerRadius: 12, style: .continuous), delay: 0.5)
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

/// An uppercase label and a card of rows, with an optional note under the card.
struct SettingsSection<Content: View>: View {
    let title: String
    var note: String? = nil
    var index = 0
    @ViewBuilder var content: Content

    init(_ title: String, note: String? = nil, index: Int = 0, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.index = index
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 12, weight: .semibold)).tracking(0.7)
                .foregroundStyle(Theme.textDim)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                _VariadicView.Tree(DividedRows()) { content }
            }
            .softSurface(padding: 0)
            if let note {
                Text(note).font(Theme.caption).foregroundStyle(Theme.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .reveal(index)
    }
}

/// Puts a hairline between the rows of a section card.
private struct DividedRows: _VariadicView_MultiViewRoot {
    @ViewBuilder
    func body(children: _VariadicView.Children) -> some View {
        let last = children.last?.id
        ForEach(children) { child in
            child
            if child.id != last { Divider().overlay(Theme.hairline).padding(.leading, 16) }
        }
    }
}

/// Title and one-line description, with anything on the right.
struct SettingRow<Trailing: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var trailing: Trailing

    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            // The title column always wins the space; the value on the right shrinks or truncates
            // (a long pill once squeezed "Storage and backup" to one letter per line).
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                    .lineLimit(2).minimumScaleFactor(0.85)
                if let detail {
                    Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textDim)
                        .lineLimit(2)
                }
            }
            .frame(minWidth: 120, alignment: .leading)
            .layoutPriority(1)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

/// A value in a soft lime pill, in mono (like "Metric (m/mm)").
struct ValuePill: View {
    let text: String
    var maxWidth: CGFloat = 150
    var body: some View {
        Text(text).font(Theme.mono).foregroundStyle(Theme.onPill).lineLimit(1).truncationMode(.tail)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Theme.pill))
            .frame(maxWidth: maxWidth, alignment: .trailing)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A plain value on the right, in mono accent (like "85%").
struct ValueText: View {
    let text: String
    var tint: Color = Theme.accent
    var body: some View {
        Text(text).font(.custom("SpaceMono-Bold", size: 14, relativeTo: .body)).foregroundStyle(tint)
            .lineLimit(1).minimumScaleFactor(0.75).truncationMode(.middle)
            .frame(maxWidth: 170, alignment: .trailing)
    }
}

/// A row that opens a menu of choices; the current choice shows as a pill.
struct PickerRow<Value: Hashable>: View {
    let title: String
    var detail: String? = nil
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            }
        } label: {
            SettingRow(title, detail: detail) {
                HStack(spacing: 4) {
                    ValuePill(text: label(selection))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textFaint)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// A row with a switch.
struct ToggleRow: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool
    var body: some View {
        SettingRow(title, detail: detail) {
            Toggle("", isOn: $isOn).labelsHidden().tint(Theme.accent)
        }
    }
}

/// A row with a value and minus / plus buttons.
struct StepperRow<V: Strideable>: View where V.Stride: BinaryFloatingPoint {
    let title: String
    var detail: String? = nil
    let value: String
    @Binding var number: V
    let range: ClosedRange<V>
    let step: V.Stride
    var body: some View {
        SettingRow(title, detail: detail) {
            HStack(spacing: 8) {
                ValueText(text: value)
                Stepper("", value: $number, in: range, step: step).labelsHidden()
            }
        }
    }
}

/// Integer steps.
struct IntStepperRow: View {
    let title: String
    var detail: String? = nil
    let value: String
    @Binding var number: Int
    let range: ClosedRange<Int>
    var body: some View {
        SettingRow(title, detail: detail) {
            HStack(spacing: 8) {
                ValueText(text: value)
                Stepper("", value: $number, in: range).labelsHidden()
            }
        }
    }
}

/// A row that opens another screen.
struct LinkRow<Destination: View>: View {
    let title: String
    var detail: String? = nil
    var value: String? = nil
    @ViewBuilder var destination: () -> Destination
    var body: some View {
        NavigationLink {
            destination()
        } label: {
            SettingRow(title, detail: detail) {
                HStack(spacing: 6) {
                    if let value { ValuePill(text: value) }
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textFaint)
                }
            }
        }
        .buttonStyle(TactileStyle(scale: 0.99))
    }
}

/// A row that opens an app route (Backups, Storage, catalogues).
struct RouteRow<R: Hashable>: View {
    let title: String
    var detail: String? = nil
    var value: String? = nil
    let route: R
    var body: some View {
        NavigationLink(value: route) {
            SettingRow(title, detail: detail) {
                HStack(spacing: 6) {
                    if let value { ValuePill(text: value) }
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textFaint)
                }
            }
        }
        .buttonStyle(TactileStyle(scale: 0.99))
    }
}

/// A row with a text field on the right.
struct TextFieldRow: View {
    let title: String
    var detail: String? = nil
    var placeholder = ""
    @Binding var text: String
    var body: some View {
        SettingRow(title, detail: detail) {
            TextField(placeholder, text: $text)
                .multilineTextAlignment(.trailing)
                .font(Theme.body).foregroundStyle(Theme.text)
                .frame(maxWidth: 170)
        }
    }
}

/// Search field that sits in the page (scrolls with it), instead of the navigation-bar drawer
/// that floated over the content.
struct SettingsSearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.textDim)
            TextField("Search settings", text: $text)
                .focused($focused)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = ""; focused = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textFaint)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .font(Theme.body)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .liquidGlass(in: Capsule(), interactive: true)
    }
}

/// The red outlined button at the bottom of a page ("Reset settings").
struct DestructiveOutlineButton: View {
    let title: String
    var symbol = "trash"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.bad)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.bad.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.bad.opacity(0.55), lineWidth: 1))
        }
        .buttonStyle(TactileStyle(scale: 0.98))
    }
}

extension View {
    /// The scrolling page every Settings screen uses.
    func settingsPage(animated: Bool = false) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { self }
                .padding(.horizontal, Theme.gutter)
                // Clears the floating tab bar.
                .padding(.bottom, 110)
        }
        .scrollDismissesKeyboard(.interactively)
        .themedBackground(animated: animated)
        .tint(Theme.accent)
    }
}
