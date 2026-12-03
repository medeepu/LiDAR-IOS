import SwiftUI
import UIKit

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

    private let buttonWidth: CGFloat = 74
    private let spacing: CGFloat = 8
    private var revealWidth: CGFloat { CGFloat(actions.count) * (buttonWidth + spacing) }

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
                .overlay {
                    // While open, a tap on the card closes it instead of opening the site or floor.
                    if offset < 0 {
                        Color.clear.contentShape(Rectangle()).onTapGesture { close() }
                    }
                }
                .offset(x: offset)
        }
        .modifier(SwipePanAttachment(onChanged: changed, onEnded: ended))
        .onChange(of: coordinator.openId) { _, open in
            if open != id && offset != 0 { close() }
        }
        .accessibilityActions {
            ForEach(actions) { a in Button(a.title, action: a.action) }
        }
    }

    private func changed(_ dx: CGFloat) {
        if dragStart == nil { dragStart = offset; coordinator.openId = id }
        let proposed = (dragStart ?? 0) + dx
        // Rubber-band past the buttons; never move right of rest.
        offset = min(0, proposed < -revealWidth ? -revealWidth + (proposed + revealWidth) / 3 : proposed)
    }

    private func ended(_ predictedDx: CGFloat) {
        let open = (dragStart ?? 0) + predictedDx < -revealWidth / 2
        dragStart = nil
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { offset = open ? -revealWidth : 0 }
        if open { Haptics.tap() } else if coordinator.openId == id { coordinator.openId = nil }
    }

    private func close() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { offset = 0 }
        if coordinator.openId == id { coordinator.openId = nil }
    }
}

/// The sideways drag. On iOS 18 and later it's a UIKit pan that only starts when the finger moves
/// sideways: once it starts, UIKit cancels the card's tap (as scrolling does), so a swipe never
/// opens the site or floor, and vertical drags are left to the scroll view.
private struct SwipePanAttachment: ViewModifier {
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(HorizontalPan(onChanged: onChanged, onEnded: onEnded))
        } else {
            content.highPriorityGesture(
                DragGesture(minimumDistance: 16)
                    .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { onChanged(v.translation.width) } }
                    .onEnded { v in onEnded(v.predictedEndTranslation.width) }
            )
        }
    }
}

@available(iOS 18.0, *)
private struct HorizontalPan: UIGestureRecognizerRepresentable {
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.delegate = context.coordinator
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let dx = g.translation(in: g.view).x
        switch g.state {
        case .began, .changed: onChanged(dx)
        case .ended: onEnded(dx + g.velocity(in: g.view).x * 0.15)
        case .cancelled, .failed: onEnded(dx)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.2
        }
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
