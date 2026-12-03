import SwiftUI

/// First-run setup: who is surveying, units, the country new sites plan for, and an optional
/// sample site to explore. Shown once; everything can be changed later in Settings.
struct OnboardingView: View {
    @EnvironmentObject var store: ProjectStore
    @EnvironmentObject var router: AppRouter
    @ObservedObject private var app = AppSettingsStore.shared
    @State private var page = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $page) {
                    welcome.tag(0)
                    details.tag(1)
                    start.tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                // Leaving the details page puts the keyboard away.
                .onChange(of: page) { _, _ in hideKeyboard() }
            }
            .themedBackground()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip") { finish() }
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Image(systemName: "viewfinder")
                .font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.onAccent)
                .frame(width: 64, height: 64)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Theme.accent))
            Text("Survey a site with your phone").font(Theme.display(32)).foregroundStyle(Theme.text)
            VStack(alignment: .leading, spacing: 12) {
                point("cube.transparent", "Scan floors with LiDAR", "Walls, doors, windows and rooms, with material and thickness.")
                point("wifi.router", "Place and describe APs", "Catalogue model, facing, radios, mount photo and cabling.")
                point("clock.arrow.circlepath", "Keep versions", "Every change is saved, compared and logged.")
                point("shippingbox", "Export to your NMS", "Floor plans and AP positions for OpManager, plus CAD and JSON.")
            }
            Spacer()
            Button("Get started") { withAnimation { page = 1 } }.buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, Theme.gutter).padding(.bottom, 48)
    }

    private var details: some View {
        Form {
            Section {
                TextField("Your name", text: app.binding(\.surveyorName)).textContentType(.name)
                TextField("Company", text: app.binding(\.company)).textContentType(.organizationName)
            } header: { Text("You") } footer: {
                Text("Your name goes on every saved version and audit log entry.")
            }
            .listRowBackground(Theme.surface)
            Section {
                Picker("Units", selection: app.binding(\.units)) {
                    ForEach(UnitSystem.allCases) { Text($0.label).tag($0) }
                }
                Picker("Country", selection: app.binding(\.defaultCountry)) {
                    ForEach(Regulatory.domains) { d in Text(d.name).tag(d.code) }
                }
            } header: { Text("Defaults") } footer: {
                Text("The country sets the Wi-Fi channels and power limits new sites plan for. Exports always use metres.")
            }
            .listRowBackground(Theme.surface)
        }
        .themedForm()
        .scrollDismissesKeyboard(.interactively)
        // A proper button pinned under the form, like the other pages (it used to be a plain
        // row inside the form).
        .safeAreaInset(edge: .bottom) {
            Button("Continue") { hideKeyboard(); withAnimation { page = 2 } }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, Theme.gutter).padding(.top, 8).padding(.bottom, 44)
                .background(Theme.bg)
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text("Where to start").font(Theme.display(30)).foregroundStyle(Theme.text)
            Text("Try the sample office to see a finished survey, or create your own site and scan its first floor.")
                .font(Theme.body).foregroundStyle(Theme.textDim)
            Spacer()
            Button("Open the sample office") {
                let id = store.openDemoSite()
                finish()
                router.openSite(id)
            }
            .buttonStyle(GhostButtonStyle())
            Button("Start with my own site") {
                finish()
                router.tab = .sites
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, Theme.gutter).padding(.bottom, 48)
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.accent.opacity(0.12)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                Text(text).font(Theme.caption).foregroundStyle(Theme.textDim)
            }
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func finish() {
        app.settings.onboardingDone = true
        Haptics.success()
    }
}
