import SwiftUI
import UIKit
import ARKit
import RoomPlan

/// Hosts Apple's RoomCaptureView (with its coaching UI) on a shared ARSession, and forwards
/// RoomPlan's live updates and coaching instructions to the scan HUD.
/// UIViewController already conforms to NSCoding, which RoomCaptureViewDelegate requires.
final class RoomCaptureViewController: UIViewController, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
    var arSession: ARSession!
    var onProcessed: ((CapturedRoom) -> Void)?
    var onError: ((Error) -> Void)?
    var onLiveUpdate: ((CapturedRoom) -> Void)?
    var onInstruction: ((String) -> Void)?
    /// A paused scan's map: the session first relocalises with it, then the room starts.
    var initialWorldMap: ARWorldMap?
    /// true when ARKit relocalised, false when the surveyor went on without it.
    var onRelocalized: ((Bool) -> Void)?

    private var captureView: RoomCaptureView!
    private var isRunning = false
    private var relocTimer: Timer?
    private var relocTicks = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        // iOS 17: passing our own ARSession keeps every room in one coordinate frame.
        captureView = RoomCaptureView(frame: view.bounds, arSession: arSession)
        captureView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        captureView.delegate = self
        // [Verify] Apple's RoomPlan sample sets the session delegate alongside the view delegate.
        captureView.captureSession.delegate = self
        view.addSubview(captureView)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !isRunning, relocTimer == nil else { return }
        if let map = initialWorldMap { relocalize(with: map) } else { startCapture() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        relocTimer?.invalidate()
        relocTimer = nil
    }

    private func startCapture() {
        guard !isRunning else { return }
        isRunning = true
        captureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
    }

    // MARK: Continuing a paused scan

    /// Runs world tracking with the saved map until ARKit recognises the place, then starts the
    /// room on the same session, so new rooms land in the paused scan's coordinates.
    /// [Verify] WWDC23 "Explore enhancements to RoomPlan": relocalise the ARSession with the saved
    /// ARWorldMap first, then run RoomCaptureSession on that ARSession.
    private func relocalize(with map: ARWorldMap) {
        let cfg = ARWorldTrackingConfiguration()
        cfg.initialWorldMap = map
        cfg.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            cfg.sceneReconstruction = .meshWithClassification
        }
        arSession.run(cfg, options: [.resetTracking, .removeExistingAnchors])
        // Twice a second is plenty to notice tracking change; nothing else runs meanwhile.
        relocTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkRelocalization() }
        }
    }

    private func checkRelocalization() {
        relocTicks += 1
        // With an initial map, tracking stays limited (relocalizing) until ARKit matches the place.
        if let frame = arSession.currentFrame, case .normal = frame.camera.trackingState {
            endRelocalization(ok: true)
            return
        }
        // ARKit hasn't recognised the place in time (it changed, or the map is from elsewhere):
        // go on without it rather than leave the surveyor waiting on a black screen.
        if Double(relocTicks) * 0.5 >= Self.relocalizeTimeoutS { endRelocalization(ok: false) }
    }

    /// How long lining up may take before the scan starts without it.
    static let relocalizeTimeoutS = 30.0

    /// Goes on without lining up (the place changed, or it's taking too long).
    func skipRelocalization() {
        guard initialWorldMap != nil else { return }
        endRelocalization(ok: false)
    }

    private func endRelocalization(ok: Bool) {
        relocTimer?.invalidate()
        relocTimer = nil
        initialWorldMap = nil
        if !ok {
            // The session is still trying to match the saved map, and RoomPlan, started on top of
            // that, gives up with "World tracking failure". Start tracking afresh first.
            Self.restartTracking(arSession)
        }
        onRelocalized?(ok)
        startCapture()
    }

    /// Fresh world tracking on the session: no saved map, no old anchors. RoomPlan sets its own
    /// configuration when the room starts.
    static func restartTracking(_ session: ARSession) {
        session.run(ARWorldTrackingConfiguration(), options: [.resetTracking, .removeExistingAnchors])
    }

    /// Ends this room but keeps the ARSession running for the next room / AR annotation.
    func stopRoom() {
        guard isRunning else { return }
        isRunning = false
        captureView.captureSession.stop(pauseARSession: false)
    }

    // MARK: RoomCaptureViewDelegate

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        if let error { onError?(error) }
        return true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        if let error { onError?(error); return }
        onProcessed?(processedResult)
    }

    // MARK: RoomCaptureSessionDelegate (live coverage and coaching)

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        // Hand over the room as is: ScanCoach converts only the updates it actually shows.
        Task { @MainActor in self.onLiveUpdate?(room) }
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        let id = ScanCoach.instructionId(instruction)
        Task { @MainActor in self.onInstruction?(id) }
    }
}

/// Lets SwiftUI buttons talk to the current capture controller.
@MainActor
final class RoomCaptureHandle: ObservableObject {
    weak var controller: RoomCaptureViewController?
    func stopRoom() { controller?.stopRoom() }
    func skipRelocalization() { controller?.skipRelocalization() }
}

struct RoomCaptureContainer: UIViewControllerRepresentable {
    let session: FloorScanSession
    let handle: RoomCaptureHandle

    func makeUIViewController(context: Context) -> RoomCaptureViewController {
        let vc = RoomCaptureViewController()
        vc.arSession = session.arSession
        vc.onProcessed = { room in Task { @MainActor in session.roomProcessed(room) } }
        vc.onError = { error in Task { @MainActor in session.roomFailed(error) } }
        vc.onLiveUpdate = { room in Task { @MainActor in session.coach.update(room) } }
        vc.onInstruction = { id in Task { @MainActor in session.coach.instruction(id) } }
        vc.initialWorldMap = session.relocalizing ? session.relocalizeMap : nil
        vc.onRelocalized = { ok in Task { @MainActor in session.relocalizationEnded(ok: ok) } }
        handle.controller = vc
        return vc
    }

    func updateUIViewController(_ vc: RoomCaptureViewController, context: Context) {}
}

/// Full-screen scanning flow for one floor: scan room, next room, ..., finish.
/// Split screen: the camera on top with every scanned surface glowing (LiDAR mesh), the floor
/// plan being sketched below as RoomPlan finds walls (over the blueprint when one is aligned).
/// Either half can go full screen. Coaching, object filters, checklists and controls stay
/// available in every layout.
struct ScanFloorView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: FloorScanSession
    @ObservedObject private var coach: ScanCoach
    @StateObject private var handle = RoomCaptureHandle()
    @State private var showFloorList = false
    @State private var showPointPicker = false
    @State private var showChecklist = false
    @State private var focus: ScanPaneFocus = .split
    @State private var look: MeshLook = .glow
    @State private var showReview = false
    @ObservedObject private var power = PowerMonitor.shared
    var onFinished: () -> Void

    /// The look actually drawn. The glow is skipped while the camera is the small corner window
    /// (it can't be seen there) and when the phone is hot; the menu keeps the user's choice.
    private var shownLook: MeshLook {
        if focus == .plan && look != .off { return .off }
        if look == .glow && !power.budget.glowAllowed { return .off }
        return look
    }

    private var blueprintImage: UIImage? {
        BlueprintImporter.image(for: coach.underlay, store: store, projectId: session.projectId)
    }
    private var isBlueprintMode: Bool { session.setup.mode == .blueprintAssisted && coach.underlay != nil }

    init(session: FloorScanSession, onFinished: @escaping () -> Void) {
        self._session = ObservedObject(wrappedValue: session)
        self._coach = ObservedObject(wrappedValue: session.coach)
        self.onFinished = onFinished
    }

    var body: some View {
        GeometryReader { outer in
            let top = outer.safeAreaInsets.top
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    SplitScanLayout(focus: $focus, topInset: top) {
                        cameraPane
                    } plan: {
                        planPane(top: top)
                    }
                    VStack(spacing: 8) {
                        topBar
                        if let id = coach.instruction, let t = ScanCompleteness.instructionText(id), session.state == .scanning {
                            Label(t.text, systemImage: t.symbol)
                                .font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Capsule().fill(Theme.accent))
                                .transition(.move(edge: .top).combined(with: .opacity))
                        } else if let msg = session.alignMessage, session.state == .scanning {
                            banner(msg, symbol: "map")
                        } else if let heat = power.scanNotice, session.state == .scanning {
                            banner(heat, symbol: "thermometer.medium")
                        } else if let p = coach.prompt, session.state == .scanning, focus != .plan {
                            banner(p, symbol: "lightbulb")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, top)
                    .animation(.spring(response: 0.35), value: coach.instruction)
                    .animation(.easeInOut(duration: 0.3), value: coach.prompt)
                }
                controlPanel
                    .padding(.bottom, outer.safeAreaInsets.bottom)
            }
            .ignoresSafeArea()
        }
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            power.scanStarted()
            coach.apply(power.budget)
            coach.wantsOverlayPoints = shownLook == .coverage
        }
        .onDisappear {
            power.scanEnded()
            coach.stop()
            // Closed without the review: keep what Settings says, so the version is still saved.
            if session.needsReview { session.completeReview(store: store, retention: AppSettingsStore.shared.settings.retention) }
            // Nothing shows the camera now: stop the camera and LiDAR. AR marking runs the same
            // session again (same world frame) when it opens.
            session.arSession.pause()
        }
        .onChange(of: power.tier) { _, _ in coach.apply(power.budget) }
        .onChange(of: shownLook) { _, l in coach.wantsOverlayPoints = l == .coverage }
        .fullScreenCover(item: $session.placement) { p in
            PlaceRoomsView(session: session, pending: p).environmentObject(store)
        }
        .sheet(isPresented: $showReview) {
            ScanReviewView(projectId: session.projectId, floorId: session.floorId, deletable: session.writtenFiles) { keep in
                session.completeReview(store: store, retention: keep)
            }
        }
        .sheet(isPresented: $showPointPicker) {
            if let img = blueprintImage {
                BlueprintPointPicker(image: img, used: session.alignPairs.map { $0.image }) { px in
                    session.pendingImagePoint = px
                    session.alignMessage = "Aim the crosshair at that spot in the room, then tap Mark."
                    focus = .split
                }
            }
        }
    }

    // MARK: Panes

    /// Top half: the camera with the scanned surfaces glowing (or coverage dots).
    private var cameraPane: some View {
        ZStack {
            Color.black
            RoomCaptureContainer(session: session, handle: handle)
                .id(session.captureGeneration)
                .onAppear {
                    if session.state == .ready { session.state = .scanning }
                    coach.arSession = session.arSession
                    coach.start()
                }
                .onDisappear { coach.stop() }
                .onChange(of: session.captureGeneration) { _, _ in session.state = .scanning }
            switch shownLook {
            case .glow: LiveMeshView(session: session.arSession, hidden: coach.filter.hiddenMeshClasses, budget: power.budget)
            case .coverage: MeshCoverageOverlay(coach: coach, fps: power.budget.overlayFPS)
            case .off: EmptyView()
            }
            if session.pendingImagePoint != nil && focus != .plan { AlignCrosshair() }
        }
        .overlay(alignment: .bottomLeading) {
            if focus != .plan { lookMenu.padding(10) }
        }
    }

    private var lookMenu: some View {
        Menu {
            Picker("Scanned surfaces", selection: $look) {
                ForEach(MeshLook.allCases) { l in Label(l.title, systemImage: l.symbol).tag(l) }
            }
            if look == .glow && !power.budget.glowAllowed {
                Text("Mesh is paused while the phone is hot. It comes back when it cools.")
            }
        } label: {
            Label(shownLook == look ? look.title : "\(look.title) paused (hot)", systemImage: shownLook.symbol)
                .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.text)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(Capsule().fill(.ultraThinMaterial))
        }
    }

    /// Bottom half: the floor plan being sketched as RoomPlan finds walls, over the blueprint if aligned.
    private func planPane(top: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Theme.bg
            TickerReader(ticker: coach.ticker) { t in
            LiveScanMap(finished: coach.finishedWalls, live: coach.live.walls, openings: coach.live.openings,
                        openEnds: coach.openEnds,
                        outline: coach.outlineSoFar,
                        camera: t.camera, coverage: coach.coverage,
                        objects: coach.live.objectShapes.filter { coach.filter.shows($0) },
                        underlay: isBlueprintMode ? coach.underlay : nil,
                        underlayImage: isBlueprintMode ? blueprintImage : nil,
                        sketch: focus != .camera && power.budget.animations,
                        animated: power.budget.animations,
                        framePoints: isBlueprintMode && coach.underlay?.isAligned == true ? (coach.underlay?.targetPolygon ?? []) : [],
                        ghostWalls: session.ghostWalls, ghostRooms: session.ghostRooms, ghostTarget: session.ghostTarget)
            }
                .padding(.top, focus == .camera ? 0 : 34)
            if focus != .camera {
                VStack(alignment: .leading, spacing: 8) {
                    ScanPaneLabel(title: isBlueprintMode ? "Blueprint" : "Floor plan",
                                  detail: "\(coach.finishedWalls.count + coach.live.walls.count) walls")
                    if session.appendMode {
                        Text(session.ghostWalls.isEmpty ? "Adding rooms · not lined up yet" : "Adding rooms · earlier rooms shown faint")
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(session.ghostWalls.isEmpty ? Theme.warn : Theme.textDim)
                    }
                    if isBlueprintMode && coach.underlay?.isAligned != true {
                        Text("Blueprint not aligned yet").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.warn)
                    }
                    if showChecklist {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(showFloorList ? "This floor" : "This room").font(.system(size: 11, weight: .bold)).tracking(1.2)
                                    .foregroundStyle(Theme.accent)
                                Spacer()
                                Button(showFloorList ? "Room" : "Floor") { showFloorList.toggle() }
                                    .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textDim)
                            }
                            ScanChecklistView(items: showFloorList ? coach.floorChecklist : coach.roomChecklist, compact: true)
                                .transaction { $0.animation = nil }
                        }
                        .padding(12)
                        .frame(maxWidth: 260)
                        .background(RoundedRectangle(cornerRadius: 14).fill(.ultraThinMaterial))
                    }
                    Spacer()
                    CoverageLegend()
                }
                .padding(10)
                .padding(.top, focus == .plan ? top + 50 : 0)
            }
        }
    }

    // MARK: Controls

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ObjectFilterBar(filter: $coach.filter,
                                counts: Dictionary(grouping: coach.live.objectShapes, by: { $0.group }).mapValues { $0.count })
                if coach.detectionMode == .live {
                    // Devices found so far; grey while detection is paused because the phone is hot.
                    Label("\(coach.deviceCount)", systemImage: power.budget.detectionAllowed ? "network" : "thermometer.medium")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(power.budget.detectionAllowed ? Theme.text : Theme.textFaint)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Capsule().fill(Theme.surfaceHigh.opacity(0.8)))
                        .accessibilityLabel(power.budget.detectionAllowed ? "\(coach.deviceCount) devices found" : "Device detection paused while the phone is hot")
                }
                Button {
                    Haptics.select()
                    withAnimation(.easeInOut(duration: 0.2)) { showChecklist.toggle() }
                } label: {
                    Image(systemName: showChecklist ? "checklist.checked" : "checklist")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(showChecklist ? Theme.accent : Theme.text)
                        .frame(width: 32, height: 30)
                        .background(Capsule().fill(Theme.surfaceHigh.opacity(0.8)))
                }
                .accessibilityLabel(showChecklist ? "Hide checklist" : "Show checklist")
            }
            if isBlueprintMode && (session.state == .scanning || session.state == .ready) { alignControls }
            controls
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
        .background(Theme.surface.opacity(0.96))
    }

    private func banner(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial))
            .transition(.opacity)
    }

    private var topBar: some View {
        HStack {
            Button {
                coach.stop()
                session.arSession.pause()
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                    .frame(width: 38, height: 38).background(Circle().fill(.ultraThinMaterial))
            }
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "timer").font(.system(size: 11, weight: .bold))
                TickerReader(ticker: coach.ticker) { t in Text(timeString(t.elapsed)).monospacedDigit() }
                Text("·")
                Text("Room \(session.rooms.count + (session.state == .roomDone ? 0 : 1))")
                Text("·")
                Text("\(Int((coach.coverageFraction * 100).rounded()))%").monospacedDigit()
                    .foregroundStyle(Color(hex: CoverageGrid.hex(coach.coverageFraction >= 0.85 ? .good : (coach.coverageFraction >= 0.5 ? .fair : .low))))
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Capsule().fill(.ultraThinMaterial))
            Spacer()
            // Shutter: a photo tied to the wall in view, kept as evidence.
            Button {
                Haptics.press()
                coach.captureManual()
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "camera.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                        .frame(width: 38, height: 38).background(Circle().fill(.ultraThinMaterial))
                    if coach.evidenceCount > 0 {
                        Text("\(coach.evidenceCount)").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 4).padding(.vertical, 1).background(Capsule().fill(Theme.accent))
                            .offset(x: 6, y: -4)
                    }
                }
            }
            .disabled(session.state != .scanning)
        }
        .padding(.top, 6)
    }

    private func timeString(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var alignControls: some View {
        let n = session.alignPairs.count
        let aligned = coach.underlay?.isAligned == true
        return HStack(spacing: 8) {
            if session.pendingImagePoint == nil {
                Button {
                    showPointPicker = true
                } label: {
                    Label(aligned ? "Re-align" : "Align blueprint (\(n % 2)/2)", systemImage: aligned ? "checkmark.seal" : "map")
                        .font(.system(size: 13, weight: .bold))
                }
                .buttonStyle(GhostButtonStyle())
            } else {
                Button {
                    session.markAlignmentPoint()
                } label: {
                    Label("Mark here", systemImage: "scope").font(.system(size: 13, weight: .bold))
                }
                .buttonStyle(PrimaryButtonStyle())
                Button("Cancel") { session.pendingImagePoint = nil; session.alignMessage = nil }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textDim)
            }
            if n > 0 && session.pendingImagePoint == nil {
                Button("Reset") { session.resetAlignment() }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textDim)
            }
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch session.state {
        case .ready where session.relocalizing, .scanning where session.relocalizing:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(session.appendMode && session.relocalizeTarget == .floorMap ? "Lining up with the rooms scanned before…"
                         : (session.relocalizeTarget == .floorMap ? "Lining up with this floor's earlier scan…" : "Lining up with the paused scan…"))
                        .font(Theme.bodyBold).foregroundStyle(Theme.text)
                }
                Text(session.appendMode && session.relocalizeTarget == .floorMap
                     ? "Stand in the doorway and point the camera at the room you came from, moving slowly. Once lined up, the earlier rooms show faintly on the plan below."
                     : session.relocalizeTarget == .floorMap
                     ? "Point the camera at walls from the earlier scan and move slowly. Once lined up, materials, thickness and device decisions carry over exactly."
                     : (session.pauseRecord?.resumeAdvice ?? "Point the camera at walls you scanned before, and move slowly."))
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                Button("Start without lining up") { handle.skipRelocalization() }
                    .buttonStyle(GhostButtonStyle())
                Text(session.appendMode
                     ? "Without it, scan a few metres of the room you came from first. The app matches those walls and the door when you finish, or you place the rooms by hand."
                     : session.relocalizeTarget == .floorMap
                     ? "Without it, the app lines the new scan up by matching walls when it finishes."
                     : "Without it, new rooms get their own coordinates and may not join the saved ones exactly.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
        case .ready, .scanning:
            let checklist = ScanCompleteness.progress(coach.roomChecklist)
            let progress = ScanProgress.overall(coverage: coach.coverageFraction, checklist: checklist, mode: session.setup.mode)
            VStack(spacing: 8) {
                if let n = session.scanNotice {
                    Label(n, systemImage: "info.circle").font(Theme.caption).foregroundStyle(Theme.textDim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Text("Coverage \(Int((coach.coverageFraction * 100).rounded()))% · room checklist \(Int((checklist * 100).rounded()))%")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textDim)
                    Spacer()
                }
                Meter(fraction: progress, tint: progress >= 0.8 ? Theme.good : Theme.accent)
                Button(checklist >= 0.6 ? "Done with this room" : "Done with this room (checklist not complete)") {
                    session.state = .processing
                    handle.stopRoom()
                }
                .buttonStyle(PrimaryButtonStyle())
                if session.checkpointFolder != nil {
                    Button {
                        session.pauseAfterRoom = true
                        session.state = .processing
                        handle.stopRoom()
                    } label: {
                        Label("Finish this room and pause", systemImage: "pause.circle").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Theme.textDim)
                }
            }
        case .processing:
            HStack { ProgressView(); Text("Processing room…").font(Theme.bodyBold).foregroundStyle(Theme.text) }
        case .roomDone:
            VStack(spacing: 8) {
                Text("Room \(session.rooms.count) captured. Walk through the door to the next room with the camera up, so the rooms line up. Scanning both sides of a wall measures its thickness.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                if session.pausing {
                    HStack { ProgressView(); Text("Saving the scan to continue later…").font(Theme.caption).foregroundStyle(Theme.text) }
                } else {
                    HStack {
                        Button("Scan next room") { session.scanNextRoom() }.buttonStyle(GhostButtonStyle())
                        Button("Finish floor") { Task { await session.finish(store: store) } }.buttonStyle(PrimaryButtonStyle())
                    }
                    if session.checkpointFolder != nil {
                        Button {
                            Task { await session.pause() }
                        } label: {
                            Label("Pause and continue later", systemImage: "pause.circle").font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(Theme.textDim)
                    }
                }
            }
        case .paused:
            VStack(alignment: .leading, spacing: 8) {
                Label("Scan paused", systemImage: "pause.circle.fill").font(Theme.bodyBold).foregroundStyle(Theme.accent)
                if let s = session.lastSummary { Text(s).font(Theme.caption).foregroundStyle(Theme.textDim) }
                HStack {
                    Button("Keep scanning now") { session.continueAfterPause() }.buttonStyle(GhostButtonStyle())
                    Button("Close") {
                        coach.stop()
                        dismiss()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
        case .placing:
            VStack(alignment: .leading, spacing: 8) {
                Label("Place the new rooms", systemImage: "hand.draw").font(Theme.bodyBold).foregroundStyle(Theme.warn)
                Text("The new rooms couldn't be lined up with the plan on their own. Drag them into place on the next screen.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
        case .merging:
            HStack { ProgressView(); Text(session.finishStep ?? "Merging rooms, measuring walls, stitching the outline…").font(Theme.caption).foregroundStyle(Theme.text) }
        case .finished:
            VStack(alignment: .leading, spacing: 8) {
                Label("Floor saved", systemImage: "checkmark.seal.fill").font(Theme.bodyBold).foregroundStyle(Theme.good)
                if let s = session.lastSummary { Text(s).font(Theme.caption).foregroundStyle(Theme.textDim) }
                if session.needsReview {
                    Button(session.devicesFound > 0 ? "Review \(session.devicesFound) device(s) and what to keep" : "Review what to keep") {
                        showReview = true
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button("Keep my defaults and continue") {
                        session.completeReview(store: store, retention: AppSettingsStore.shared.settings.retention)
                        onFinished()
                        dismiss()
                    }
                    .buttonStyle(GhostButtonStyle())
                } else {
                    Button("Continue to AR marking") {
                        onFinished()
                        dismiss()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label("Scan problem", systemImage: "exclamationmark.triangle.fill").font(Theme.bodyBold).foregroundStyle(Theme.warn)
                Text(message).font(Theme.caption).foregroundStyle(Theme.textDim)
                HStack {
                    Button("Try this room again") { session.retryRoom() }.buttonStyle(GhostButtonStyle())
                    if !session.rooms.isEmpty {
                        Button("Finish with \(session.rooms.count) room(s)") {
                            Task { await session.finish(store: store) }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                }
            }
        }
    }
}
