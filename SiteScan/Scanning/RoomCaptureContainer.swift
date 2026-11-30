import SwiftUI
import UIKit
import ARKit
import RoomPlan

/// Hosts Apple's RoomCaptureView (with its coaching UI) on a shared ARSession.
/// UIViewController already conforms to NSCoding, which RoomCaptureViewDelegate requires.
final class RoomCaptureViewController: UIViewController, RoomCaptureViewDelegate {
    var arSession: ARSession!
    var onProcessed: ((CapturedRoom) -> Void)?
    var onError: ((Error) -> Void)?

    private var captureView: RoomCaptureView!
    private var isRunning = false

    override func viewDidLoad() {
        super.viewDidLoad()
        // iOS 17: passing our own ARSession keeps every room in one coordinate frame.
        captureView = RoomCaptureView(frame: view.bounds, arSession: arSession)
        captureView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        captureView.delegate = self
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
        handle.controller = vc
        return vc
    }

    func updateUIViewController(_ vc: RoomCaptureViewController, context: Context) {}
}

/// Full-screen scanning flow for one floor: scan room, next room, ..., finish.
struct ScanFloorView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: FloorScanSession
    @StateObject private var handle = RoomCaptureHandle()
    var onFinished: () -> Void

    var body: some View {
        ZStack {
            RoomCaptureContainer(session: session, handle: handle)
                .id(session.captureGeneration)
                .ignoresSafeArea()
                .onAppear { if session.state == .ready { session.state = .scanning } }
                .onChange(of: session.captureGeneration) { _, _ in session.state = .scanning }

            VStack {
                HStack {
                    Button("Cancel") {
                        session.arSession.pause()
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Text("Rooms captured: \(session.rooms.count)")
                        .font(.caption.bold())
                        .padding(8)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .padding()

                Spacer()

                controls
                    .padding()
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding()
            }
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch session.state {
        case .ready, .scanning:
            VStack(spacing: 8) {
                Text("Walk the room slowly. Point at every wall, door and window. To measure wall thickness, scan the rooms on both sides of a wall in this session.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                Button("Done with this room") {
                    session.state = .processing
                    handle.stopRoom()
                }
                .buttonStyle(.borderedProminent)
            }
        case .processing:
            ProgressView("Processing room…")
        case .roomDone:
            VStack(spacing: 8) {
                Text("Room \(session.rooms.count) captured. Walk to the next room through the door (keep the camera up) and scan it, or finish the floor.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                HStack {
                    Button("Scan next room") { session.scanNextRoom() }
                        .buttonStyle(.bordered)
                    Button("Finish floor") {
                        Task {
                            await session.finish(store: store)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        case .merging:
            ProgressView("Merging rooms and measuring walls…")
        case .finished:
            VStack(spacing: 8) {
                Text("Floor saved").font(.headline)
                if let s = session.lastSummary { Text(s).font(.footnote).multilineTextAlignment(.center) }
                Button("Continue") {
                    onFinished()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        case .failed(let message):
            VStack(spacing: 8) {
                Text("Scan problem").font(.headline)
                Text(message).font(.footnote).multilineTextAlignment(.center)
                HStack {
                    Button("Try this room again") { session.scanNextRoom() }
                        .buttonStyle(.bordered)
                    if !session.rooms.isEmpty {
                        Button("Finish with \(session.rooms.count) room(s)") {
                            Task { await session.finish(store: store) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }
}
