import SwiftUI

// Swipe left on a card to reveal actions, like Mail. The site and floor lists are cards in a
// ScrollView rather than a List, so List's .swipeActions isn't available; this does the same job.

struct SwipeAction: Identifiable {
    let id = UUID()
    var title: String
    var symbol: String
    var tint: Color
    var action: () -> Void
}

/// Only one card is open at a time: opening another closes the last.
final class SwipeRowCoordinator: ObservableObject {
    static let shared = SwipeRowCoordinator()
    @Published var openId: UUID?
}

private struct SwipeActionsModifier: ViewModifier {
    let actions: [SwipeAction]
    @ObservedObject private var coordinator = SwipeRowCoordinator.shared
    @State private var id = UUID()
    @State private var offset: CGFloat = 0
    @State private var dragStart: CGFloat?
    @State private var isHorizontal: Bool?

    private let buttonWidth: CGFloat = 74
    private let spacing: CGFloat = 8
    private var revealWidth: CGFloat { CGFloat(actions.count) * (buttonWidth + spacing) }
    private var isOpenOrDragging: Bool { offset != 0 || dragStart != nil }

    func body(content: Content) -> some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: spacing) {
                ForEach(actions) { a in
                    Button {
                        close()
                        a.action()
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: a.symbol).font(.system(size: 18, weight: .semibold))
                            Text(a.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(.white)
                        .frame(width: buttonWidth)
                        .frame(maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(a.tint))
                    }
                    .buttonStyle(.plain)
                }
            }
            .opacity(min(1, Double(-offset / 40)))
            .allowsHitTesting(offset < 0)

            content
                // While swiping or open, a tap on the card closes it instead of opening the site or floor.
                .allowsHitTesting(!isOpenOrDragging)
                .overlay {
                    if offset < 0 {
                        Color.clear.contentShape(Rectangle()).onTapGesture { close() }
                    }
                }
                .offset(x: offset)
        }
        .simultaneousGesture(drag)
        .onChange(of: coordinator.openId) { _, open in
            if open != id && offset != 0 { close() }
        }
        .accessibilityActions {
            ForEach(actions) { a in Button(a.title, action: a.action) }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { v in
                // Decide once per drag: horizontal drags swipe, vertical ones are left to the scroll view.
                if isHorizontal == nil { isHorizontal = abs(v.translation.width) > abs(v.translation.height) * 1.3 }
                guard isHorizontal == true else { return }
                if dragStart == nil { dragStart = offset; coordinator.openId = id }
                let proposed = (dragStart ?? 0) + v.translation.width
                // Rubber-band past the buttons; never move right of rest.
                offset = min(0, proposed < -revealWidth ? -revealWidth + (proposed + revealWidth) / 3 : proposed)
            }
            .onEnded { v in
                defer { isHorizontal = nil; dragStart = nil }
                guard isHorizontal == true else { return }
                let open = (dragStart ?? 0) + v.predictedEndTranslation.width < -revealWidth / 2
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { offset = open ? -revealWidth : 0 }
                if open { Haptics.tap() } else if coordinator.openId == id { coordinator.openId = nil }
            }
    }

    private func close() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { offset = 0 }
        if coordinator.openId == id { coordinator.openId = nil }
    }
}

extension View {
    /// Swipe left to reveal these actions, right to left. Put the destructive one last.
    func swipeToReveal(_ actions: [SwipeAction]) -> some View {
        modifier(SwipeActionsModifier(actions: actions))
    }
}

/// A one-field rename prompt, shared by sites and floors.
struct RenameTarget: Identifiable {
    var id: String
    var kind: String      // "site" or "floor"
    var current: String
}

extension View {
    func renameAlert(_ target: Binding<RenameTarget?>, text: Binding<String>, onSave: @escaping (RenameTarget, String) -> Void) -> some View {
        alert("Rename \(target.wrappedValue?.kind ?? "")",
              isPresented: Binding(get: { target.wrappedValue != nil }, set: { if !$0 { target.wrappedValue = nil } })) {
            TextField("Name", text: text)
            Button("Save") {
                let name = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if let t = target.wrappedValue, !name.isEmpty { onSave(t, name); Haptics.success() }
                target.wrappedValue = nil
            }
            Button("Cancel", role: .cancel) { target.wrappedValue = nil }
        }
    }
}
