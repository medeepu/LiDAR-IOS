import SwiftUI

@main
struct SiteScanApp: App {
    @StateObject private var store = ProjectStore()
    @StateObject private var live = LiveScanSessions.shared

    var body: some Scene {
        WindowGroup {
            ProjectListView()
                .environmentObject(store)
                .environmentObject(live)
        }
    }
}
