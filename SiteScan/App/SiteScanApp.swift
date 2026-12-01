import SwiftUI

@main
struct SiteScanApp: App {
    @StateObject private var store = ProjectStore()
    @StateObject private var live = LiveScanSessions.shared

    init() {
        Theme.applyAppearance()
        _ = AppSettingsStore.shared   // applies units and haptics before the first screen draws
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(live)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}
