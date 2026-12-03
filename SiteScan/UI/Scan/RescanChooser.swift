import SwiftUI

/// Re-scanning a floor that already has a plan: only the three things that make sense for an
/// existing floor. The floor's space type and scan settings are reused (they are changed in
/// Floor settings), so there is no new-scan setup here.
struct RescanChooser: View {
    @Environment(\.dismiss) private var dismiss
    let floor: Floor
    var onAddRooms: () -> Void
    var onPatch: () -> Void
    var onStartOver: () -> Void

    @State private var confirmStartOver = false

    private var canScanParts: Bool { ScanSupport.isSupported }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Scans use this floor's space type, \(floor.surveyEnvironment?.title ?? SurveyEnvironment.office.title). Change it in Floor settings.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                    if canScanParts {
                        option("plus.square.dashed", "Add rooms",
                               "Scan more of this floor. Everything already on the plan stays as it is.") { pick(onAddRooms) }
                        if !floor.rooms.isEmpty {
                            option("square.dashed.inset.filled", "Patch a room",
                                   "Re-scan one room after a change. The rest of the floor stays as it is.") { pick(onPatch) }
                        }
                    }
                    option("arrow.triangle.2.circlepath", "Start from scratch",
                           "Scan the whole floor again. It replaces the walls, doors and objects; APs, materials and device decisions carry over where the scans line up.",
                           caution: true) { confirmStartOver = true }
                    if confirmStartOver {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("The current plan is kept in version history, so you can roll back.", systemImage: "clock.arrow.circlepath")
                                .font(Theme.caption).foregroundStyle(Theme.textDim)
                            HStack(spacing: 10) {
                                Button("Cancel") { withAnimation { confirmStartOver = false } }.buttonStyle(GhostButtonStyle())
                                Button("Re-scan whole floor") { pick(onStartOver) }.buttonStyle(PrimaryButtonStyle())
                            }
                        }
                        .softSurface()
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 24)
                .animation(.easeOut(duration: 0.2), value: confirmStartOver)
            }
            .themedBackground()
            .navigationTitle("Re-scan \(floor.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func pick(_ action: @escaping () -> Void) {
        Haptics.select()
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { action() }
    }

    private func option(_ symbol: String, _ title: String, _ detail: String, caution: Bool = false,
                        tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(caution ? Theme.warn : Theme.accent).frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                    Text(detail).font(Theme.caption).foregroundStyle(Theme.textDim).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileStyle(scale: 0.98))
        .softSurface(padding: 0)
    }
}

extension ScanSetup {
    /// A re-scan of an existing floor: the app's default way of scanning (over the blueprint only
    /// when the floor has one) in the floor's own space type.
    static func rescan(of floor: Floor, settings: AppSettings) -> ScanSetup {
        let mode: ScanMode = settings.defaultScanMode == .blueprintAssisted && floor.underlay != nil ? .blueprintAssisted : .fromScratch
        return ScanSetup.defaults(for: mode).with(environment: floor.surveyEnvironment ?? .office)
    }
}
