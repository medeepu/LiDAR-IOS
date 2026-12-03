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
            LiquidMark(size: 24, animated: false)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent))
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

/// An uppercase label and a card of rows, with an optional note under the card.
struct SettingsSection<Content: View>: View {
    let title: String
    var note: String? = nil
    @ViewBuilder var content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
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
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

/// A value in a soft teal pill, in mono (like "Metric (m/mm)").
struct ValuePill: View {
    let text: String
    var body: some View {
        Text(text).font(Theme.mono).foregroundStyle(Theme.onPill).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Theme.pill))
            .fixedSize()
    }
}

/// A plain value on the right, in mono teal (like "85%").
struct ValueText: View {
    let text: String
    var tint: Color = Theme.accent
    var body: some View {
        Text(text).font(.custom("SpaceMono-Bold", size: 14, relativeTo: .body)).foregroundStyle(tint)
            .lineLimit(1).fixedSize()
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
    func settingsPage() -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { self }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .themedBackground()
        .tint(Theme.accent)
    }
}
