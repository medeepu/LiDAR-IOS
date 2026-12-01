import SwiftUI

/// Which half of the live scan has the screen.
enum ScanPaneFocus: String, Equatable {
    case split, camera, plan
}

/// The live scan screen: the camera (with the glowing mesh) on top, the blueprint being sketched
/// below. Either half can take the whole area; the other then shrinks to a small window in the
/// corner, which goes back to the split view when tapped. The camera view is never removed while
/// it is small, so the scan keeps running.
struct SplitScanLayout<Camera: View, Plan: View>: View {
    @Binding var focus: ScanPaneFocus
    /// Room for the status bar / top controls inside the top pane.
    var topInset: CGFloat = 0
    /// Height share of the camera in the split view.
    var cameraShare: CGFloat = 0.52
    @ViewBuilder var camera: () -> Camera
    @ViewBuilder var plan: () -> Plan

    private var pip: CGSize { CGSize(width: 116, height: 150) }

    var body: some View {
        GeometryReader { geo in
            let s = geo.size
            let (cam, map) = frames(s)
            let camSmall = focus == .plan, mapSmall = focus == .camera
            ZStack(alignment: .topLeading) {
                pane(camera(), small: camSmall, which: .camera)
                    .frame(width: cam.width, height: cam.height)
                    .offset(x: cam.minX, y: cam.minY)
                    .zIndex(camSmall ? 3 : 1)
                pane(plan(), small: mapSmall, which: .plan)
                    .frame(width: map.width, height: map.height)
                    .offset(x: map.minX, y: map.minY)
                    .zIndex(mapSmall ? 3 : 2)
            }
            .frame(width: s.width, height: s.height, alignment: .topLeading)
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: focus)
        }
    }

    private func frames(_ s: CGSize) -> (CGRect, CGRect) {
        let full = CGRect(origin: .zero, size: s)
        let corner = CGRect(x: s.width - pip.width - 12, y: topInset + 56, width: pip.width, height: pip.height)
        switch focus {
        case .split:
            let h = (s.height * cameraShare).rounded()
            return (CGRect(x: 0, y: 0, width: s.width, height: h),
                    CGRect(x: 0, y: h, width: s.width, height: s.height - h))
        case .camera: return (full, corner)
        case .plan: return (corner, full)
        }
    }

    @ViewBuilder
    private func pane<V: View>(_ content: V, small: Bool, which: ScanPaneFocus) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: small ? 14 : 0, style: .continuous))
            .overlay {
                if small {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 1)
                        .contentShape(Rectangle())
                        .onTapGesture { Haptics.select(); focus = .split }
                        .accessibilityLabel("Back to split view")
                        .accessibilityAddTraits(.isButton)
                }
            }
            .overlay(alignment: which == .camera ? .bottomTrailing : .topTrailing) {
                if !small {
                    Button {
                        Haptics.select()
                        focus = focus == which ? .split : which
                    } label: {
                        Image(systemName: focus == which ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(.ultraThinMaterial))
                    }
                    .accessibilityLabel(focus == which ? "Split view" : (which == .camera ? "Camera full screen" : "Blueprint full screen"))
                    .padding(10)
                    .padding(.top, which == .plan && focus == .plan ? topInset + 50 : 0)
                }
            }
            .shadow(color: .black.opacity(small ? 0.5 : 0), radius: 8)
    }
}

/// Header shown at the top of the plan pane.
struct ScanPaneLabel: View {
    let title: String
    var detail: String? = nil
    var symbol = "pencil.and.outline"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
            Text(title.uppercased()).font(.system(size: 10, weight: .heavy)).tracking(1.1)
            if let detail { Text(detail).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textDim) }
        }
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(.ultraThinMaterial))
    }
}
