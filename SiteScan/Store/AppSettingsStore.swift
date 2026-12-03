import Foundation
import SwiftUI

/// App-wide settings, saved as JSON in UserDefaults. A singleton so non-view code
/// (AP naming in the AR view, scan defaults) reads the same values the Settings tab edits.
final class AppSettingsStore: ObservableObject {
    static let shared = AppSettingsStore()

    private static let key = "appSettings.v1"

    @Published var settings: AppSettings {
        didSet { persist() }
    }

    private init() {
        var s = AppSettings()
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(AppSettings.self, from: data) {
            s = saved
        } else {
            // First launch of the settings-aware build: keep the surveyor name typed in Site details.
            s.surveyorName = UserDefaults.standard.string(forKey: "surveyorName") ?? ""
        }
        // The enterprise theme has light and dark versions; the old default was always dark.
        // Once, move "Dark" to "Match iPhone" so the new look follows the phone. It can be set
        // back in Settings › General.
        let themeKey = "theme.enterprise.v1"
        var migrated = false
        if !UserDefaults.standard.bool(forKey: themeKey) {
            UserDefaults.standard.set(true, forKey: themeKey)
            if s.appearance == .dark { s.appearance = .system; migrated = true }
        }
        // Appliances (microwaves, fridges, DECT) arrived with the device catalogue: draw them on
        // plans like every other type unless the surveyor turns them off.
        let appliancesKey = "devices.appliances.v1"
        if !UserDefaults.standard.bool(forKey: appliancesKey) {
            UserDefaults.standard.set(true, forKey: appliancesKey)
            if !s.devicePlanFamilies.contains(.appliances) { s.devicePlanFamilies.insert(.appliances); migrated = true }
        }
        settings = s
        s.applyGlobals()
        Haptics.enabled = s.haptics
        if migrated { persist() }
    }

    private func persist() {
        settings.applyGlobals()
        Haptics.enabled = settings.haptics
        // The audit log reads this key (ProjectStore.userName).
        UserDefaults.standard.set(settings.surveyorName, forKey: "surveyorName")
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// Two-way binding to one setting.
    func binding<T>(_ key: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: key] }, set: { self.settings[keyPath: key] = $0 })
    }

    func resetToDefaults() {
        let name = settings.surveyorName, company = settings.company
        var s = AppSettings()
        s.surveyorName = name
        s.company = company
        s.onboardingDone = true
        settings = s
    }

    var appVersion: String { "\(AppInfo.version) (\(AppInfo.build))" }
}

/// The installed app's version, build and commit. The build number and commit are stamped at
/// build time (the "Stamp build number" build phase: build = git commit count).
enum AppInfo {
    private static var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }
    static var version: String { info["CFBundleShortVersionString"] as? String ?? "?" }
    static var build: String { info["CFBundleVersion"] as? String ?? "?" }
    /// Short git commit; ends in + when built with uncommitted changes.
    static var commit: String? { info["SiteScanCommit"] as? String }
    /// UTC build time, e.g. 2026-12-02T12:50Z.
    static var builtAt: String? { info["SiteScanBuildDate"] as? String }
    /// "0.9.0 (53) · 3f513f3"
    static var full: String { "\(version) (\(build))" + (commit.map { " · \($0)" } ?? "") }
}

/// Units follow the open site's override, or the app setting outside a site.
enum SiteUnits {
    /// Call at the top of an in-site screen's body (before any length is formatted) and on appear,
    /// and with nil when a screen outside any site appears. Not from a body that stays alive under
    /// a pushed site screen: its redraws would switch the site back to the app's units.
    static func apply(_ project: SiteProject?) {
        DisplayUnits.siteOverride = project?.unitsOverride
        let u = DisplayUnits.siteOverride ?? AppSettingsStore.shared.settings.units
        if DisplayUnits.system != u { DisplayUnits.system = u }
    }
}

