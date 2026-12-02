import SwiftUI
import UIKit
import ARKit
import simd

/// LiDAR mesh points drawn over the camera, coloured by how well their area is covered
/// (red: seen once, amber: fair, green: good). Points of hidden object types are left out.
/// Up to 4,000 points (fewer when the phone is warm), redrawn 5 to 12 times a second from the
/// current camera pose.
///
/// [Verify] on device: ARCamera.projectPoint assumes the image fills the viewport the way
/// ARSCNView does; RoomCaptureView should match, but check the dots sit on the surfaces.
struct MeshCoverageOverlay: View {
    @ObservedObject var coach: ScanCoach
    /// Redraws per second (power tier).
    var fps: Int = 12

    private static let colors: [CoverageGrid.Quality: Color] = [
        .none: Color(hex: CoverageGrid.hex(.none)), .low: Color(hex: CoverageGrid.hex(.low)),
        .fair: Color(hex: CoverageGrid.hex(.fair)), .good: Color(hex: CoverageGrid.hex(.good)),
    ]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / Double(max(1, fps)))) { _ in
            Canvas { ctx, size in
                guard let frame = coach.arSession?.currentFrame else { return }
                let cam = frame.camera
                let view = cam.viewMatrix(for: .portrait)
                let hidden = coach.filter.hiddenMeshClasses
                var paths: [CoverageGrid.Quality: Path] = [:]
                for p in coach.overlayPoints where !hidden.contains(p.cls) {
                    let v = view * SIMD4<Float>(p.world, 1)
                    guard v.z < -0.15, v.z > -7 else { continue }          // in front of the camera, within 7 m
                    let s = cam.projectPoint(p.world, orientation: .portrait, viewportSize: size)
                    guard s.x >= 0, s.y >= 0, s.x <= size.width, s.y <= size.height else { continue }
                    let r = max(1.2, 3.4 - CGFloat(-v.z) * 0.4)
                    paths[p.quality, default: Path()].addEllipse(in: CGRect(x: s.x - r, y: s.y - r, width: 2 * r, height: 2 * r))
                }
                for (q, path) in paths { ctx.fill(path, with: .color((Self.colors[q] ?? .white).opacity(0.55))) }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Crosshair shown while marking a blueprint alignment point in AR.
struct AlignCrosshair: View {
    var body: some View {
        ZStack {
            Circle().stroke(Theme.accent, lineWidth: 2).frame(width: 46, height: 46)
            Rectangle().fill(Theme.accent).frame(width: 2, height: 64)
            Rectangle().fill(Theme.accent).frame(width: 64, height: 2)
            Circle().fill(Theme.accent).frame(width: 6, height: 6)
        }
        .shadow(color: .black.opacity(0.6), radius: 4)
        .allowsHitTesting(false)
    }
}

/// Object-type filters per floor, shared by the objects list and the floor's plan. Held outside
/// any one view so the choice survives navigation and view rebuilds.
@MainActor
final class ObjectFilters: ObservableObject {
    static let shared = ObjectFilters()
    @Published var byFloor: [String: ObjectFilter] = [:]

    func binding(_ floorId: String) -> Binding<ObjectFilter> {
        Binding(get: { self.byFloor[floorId] ?? ObjectFilter() },
                set: { self.byFloor[floorId] = $0 })
    }
}

/// Show/hide chips for object types. Used in the scan HUD, the simulated scan and the objects list.
struct ObjectFilterBar: View {
    @Binding var filter: ObjectFilter
    var counts: [ObjectGroup: Int] = [:]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ObjectGroup.allCases) { g in
                    let on = filter.shows(g)
                    Button {
                        Haptics.select()
                        filter.toggle(g)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: g.symbol).font(.system(size: 10, weight: .bold))
                            Text(g.title).font(.system(size: 11, weight: .semibold))
                            if let n = counts[g], n > 0 { Text("\(n)").font(.system(size: 10, weight: .bold)).opacity(0.7) }
                        }
                        .foregroundStyle(on ? Color(hex: "#141414") : Theme.textDim)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(Capsule().fill(on ? Theme.accent.opacity(0.9) : Theme.surfaceHigh.opacity(0.8)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }
}

/// Pick a spot on the blueprint for alignment (shown as a sheet during the scan).
struct BlueprintPointPicker: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    /// Image points already used.
    var used: [Vec2]
    var onPick: (Vec2) -> Void
    @State private var picked: Vec2?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("Tap a spot you can stand on or point at in the room: a room corner, a door jamb, a column. Then aim the crosshair at it and tap Mark.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim).frame(maxWidth: .infinity, alignment: .leading)
                FittedBlueprintImage(image: image, markers: markers) { px in picked = px }
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .padding()
            .themedBackground()
            .navigationTitle("Pick point \(used.count % 2 + 1) of 2")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use point") { if let p = picked { onPick(p); dismiss() } }.disabled(picked == nil)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var markers: [FittedBlueprintImage.Marker] {
        used.enumerated().map { i, p in FittedBlueprintImage.Marker(px: p, label: "\(i + 1)", color: Theme.good) }
            + (picked.map { [FittedBlueprintImage.Marker(px: $0, label: "\(used.count % 2 + 1)", color: Theme.accentDeep)] } ?? [])
    }
}
