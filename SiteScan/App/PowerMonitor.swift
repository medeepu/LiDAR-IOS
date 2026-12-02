import Foundation
import UIKit
import Combine

/// Watches the phone's heat and Low Power Mode, picks the live-effects tier (PowerPolicy), and
/// keeps the screen awake per Settings. One instance for the whole app.
@MainActor
final class PowerMonitor: ObservableObject {
    static let shared = PowerMonitor()

    @Published private(set) var thermal: ThermalLevel = .nominal
    @Published private(set) var lowPowerMode = false
    @Published private(set) var tier: PowerTier = .full
    /// Number of live scan or AR screens on screen (keeps the screen awake in "During scans only").
    @Published private(set) var activeScans = 0

    var budget: PowerBudget { tier.budget }

    private var appActive = true
    private var bag: Set<AnyCancellable> = []

    private init() {
        let nc = NotificationCenter.default
        nc.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .merge(with: nc.publisher(for: Notification.Name.NSProcessInfoPowerStateDidChange))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &bag)
        // UIApplication posts these on the main thread.
        nc.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.appActive = true; self?.refresh() } }
            .store(in: &bag)
        nc.publisher(for: UIApplication.willResignActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.appActive = false; self?.applyIdleTimer() } }
            .store(in: &bag)
        AppSettingsStore.shared.$settings
            .map { ($0.powerMode, $0.keepAwake) }
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &bag)
        refresh()
    }

    /// Call when a live scan or AR screen appears / disappears.
    func scanStarted() { activeScans += 1; applyIdleTimer() }
    func scanEnded() { activeScans = max(0, activeScans - 1); applyIdleTimer() }

    private func refresh() {
        let info = ProcessInfo.processInfo
        let t = ThermalLevel(info.thermalState)
        if t != thermal { thermal = t }
        if info.isLowPowerModeEnabled != lowPowerMode { lowPowerMode = info.isLowPowerModeEnabled }
        let next = PowerTier.choose(mode: AppSettingsStore.shared.settings.powerMode, thermal: t, lowPowerMode: lowPowerMode)
        if next != tier { tier = next }
        applyIdleTimer()
    }

    private func applyIdleTimer() {
        let keep: Bool
        switch AppSettingsStore.shared.settings.keepAwake {
        case .whileOpen: keep = appActive
        case .duringScans: keep = appActive && activeScans > 0
        case .never: keep = false
        }
        if UIApplication.shared.isIdleTimerDisabled != keep { UIApplication.shared.isIdleTimerDisabled = keep }
    }

    /// One line for the scan screen when the phone is warm or effects are reduced; nil when all is normal.
    var scanNotice: String? {
        switch thermal {
        case .critical:
            return "Phone is very hot. Live effects are off. Your scan is safe; pause in a cool spot if it keeps warming."
        case .serious:
            return "Phone is hot, so live effects are reduced. Scan accuracy is not affected."
        default:
            return lowPowerMode && tier > .full ? "Low Power Mode: live effects reduced. Scan accuracy is not affected." : nil
        }
    }
}

extension ThermalLevel {
    init(_ s: ProcessInfo.ThermalState) {
        switch s {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .serious
        }
    }
}
