import Foundation
import RoomPlan

/// Whether real LiDAR scanning can run. False in the iOS Simulator and on devices without
/// LiDAR; the app then offers demo mode (sample site + simulated scan) instead.
enum ScanSupport {
    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    static var isSupported: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return RoomCaptureSession.isSupported
        #endif
    }
}
