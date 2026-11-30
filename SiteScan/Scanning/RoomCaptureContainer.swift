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
    var onLiveUpdate: ((LiveRoomSnapshot) -> Void)?
    var onInstruction: ((String) -> Void)?

    private var captureView: RoomCaptureView!
    private var isRunning = false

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
        guard !isRunning else { return }
        isRunning = true
        captureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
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
        let snapshot = LiveRoomSnapshot(room: room)
        Task { @MainActor in self.onLiveUpdate?(snapshot) }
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
}

struct RoomCaptureContainer: UIViewControllerRepresentable {
    let session: FloorScanSession
    let handle: RoomCaptureHandle

    func makeUIViewController(context: Context) -> RoomCaptureViewController {
        let vc = RoomCaptureViewController()
        vc.arSession = session.arSession
        vc.onProcessed = { room in Task { @MainActor in session.roomProcessed(room) } }
        vc.onError = { error in Task { @MainActor in session.roomFailed(error) } }
        vc.onLiveUpdate = { snap in Task { @MainActor in session.coach.update(snap) } }
        vc.onInstruction = { id in Task { @MainActor in session.coach.instruction(id) } }
        handle.controller = vc
        return vc
    }

    func updateUIViewController(_ vc: RoomCaptureViewController, context: Context) {}
}

/// Full-screen scanning flow for one floor: scan room, next room, ..., finish.
/// The HUD shows RoomPlan's coaching, a live map coloured by scan confidence with
/// the rooms already finished and the stitched outline, and room/floor checklists.
struct ScanFloorView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: FloorScanSession
    @ObservedObject private var coach: ScanCoach
    @StateObject private var handle = RoomCaptureHandle()
    @State private var showFloorList = false
    var onFinished: () -> Void

    init(session: FloorScanSession, onFinished: @escaping () -> Void) {
        self._session = ObservedObject(wrappedValue: session)
        self._coach = ObservedObject(wrappedValue: session.coach)
        self.onFinished = onFinished
    }

    var body: some View {
        ZStack {
            RoomCaptureContainer(session: session, handle: handle)
                .id(session.captureGeneration)
                .ignoresSafeArea()
                .onAppear {
                    if session.state == .ready { session.state = .scanning }
                    coach.arSession = session.arSession
                    coach.start()
                }
                .onDisappear { coach.stop() }
                .onChange(of: session.captureGeneration) { _, _ in session.state = .scanning }

            VStack(spacing: 10) {
                topBar
                if let id = coach.instruction, let t = ScanCompleteness.instructionText(id), session.state == .scanning {
                    Label(t.text, systemImage: t.symbol)
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(Color(hex: "#141414"))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Capsule().fill(Theme.accent))
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
                hud
            }
            .padding(.horizontal, 14)
            .animation(.spring(response: 0.35), value: coach.instruction)
        }
        .preferredColorScheme(.dark)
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
                Text(timeString(coach.elapsed)).monospacedDigit()
                Text("·")
                Text("Room \(session.rooms.count + (session.state == .roomDone ? 0 : 1))")
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Capsule().fill(.ultraThinMaterial))
        }
        .padding(.top, 6)
    }

    private var hud: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                let floor = coach.floorSoFar
                LiveScanMap(finished: coach.finishedWalls, live: coach.live.walls, openings: coach.live.openings,
                            openEnds: coach.openEnds,
                            outline: coach.finishedRooms > 0 ? FloorOutlineBuilder.build(floor: floor).polygon : [],
                            camera: coach.camera)
                    .frame(width: 150, height: 150)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Theme.bg.opacity(0.75)))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(showFloorList ? "This floor" : "This room").font(.system(size: 11, weight: .bold)).tracking(1.2)
                            .foregroundStyle(Theme.accent)
                        Spacer()
                        Button(showFloorList ? "Room" : "Floor") { withAnimation { showFloorList.toggle() } }
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textDim)
                    }
                    ScanChecklistView(items: showFloorList ? coach.floorChecklist : coach.roomChecklist, compact: true)
                }
            }
            CoverageLegend()
            controls
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.ultraThinMaterial))
        .padding(.bottom, 8)
    }

    private func timeString(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    @ViewBuilder
    private var controls: some View {
        switch session.state {
        case .ready, .scanning:
            let progress = ScanCompleteness.progress(coach.roomChecklist)
            VStack(spacing: 8) {
                Meter(fraction: progress, tint: progress >= 0.8 ? Theme.good : Theme.accent)
                Button(progress >= 0.6 ? "Done with this room" : "Done with this room (checklist not complete)") {
                    session.state = .processing
                    handle.stopRoom()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        case .processing:
            HStack { ProgressView(); Text("Processing room…").font(Theme.bodyBold).foregroundStyle(Theme.text) }
        case .roomDone:
            VStack(spacing: 8) {
                Text("Room \(session.rooms.count) captured. Walk through the door to the next room with the camera up, so the rooms line up. Scanning both sides of a wall measures its thickness.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                HStack {
                    Button("Scan next room") { session.scanNextRoom() }.buttonStyle(GhostButtonStyle())
                    Button("Finish floor") { Task { await session.finish(store: store) } }.buttonStyle(PrimaryButtonStyle())
                }
            }
        case .merging:
            HStack { ProgressView(); Text("Merging rooms, measuring walls, stitching the outline…").font(Theme.caption).foregroundStyle(Theme.text) }
        case .finished:
            VStack(alignment: .leading, spacing: 8) {
                Label("Floor saved", systemImage: "checkmark.seal.fill").font(Theme.bodyBold).foregroundStyle(Theme.good)
                if let s = session.lastSummary { Text(s).font(Theme.caption).foregroundStyle(Theme.textDim) }
                Button("Continue to AR marking") {
                    onFinished()
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label("Scan problem", systemImage: "exclamationmark.triangle.fill").font(Theme.bodyBold).foregroundStyle(Theme.warn)
                Text(message).font(Theme.caption).foregroundStyle(Theme.textDim)
                HStack {
                    Button("Try this room again") { session.scanNextRoom() }.buttonStyle(GhostButtonStyle())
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
