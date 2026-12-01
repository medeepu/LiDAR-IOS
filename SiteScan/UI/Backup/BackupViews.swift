import SwiftUI

/// Makes a .sitescan backup of one site and offers to share it.
struct BackupSiteSheet: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String

    @State private var made: URL?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let p = store.project(projectId) {
                        VStack(alignment: .leading, spacing: 10) {
                            Eyebrow("What's in the backup", color: Theme.accent)
                            ValueRow(label: "Buildings", value: "\(p.buildings?.count ?? 1)")
                            ValueRow(label: "Floors", value: "\(p.floors.count)")
                            ValueRow(label: "Versions", value: "\(p.floors.reduce(0) { $0 + ($1.versions?.count ?? 0) })")
                            ValueRow(label: "Photos, meshes, blueprints", value: "Included")
                            ValueRow(label: "Custom materials", value: "\(p.materials.materials.filter { $0.custom == true }.count)")
                        }
                        .softSurface()
                        .padding(.top, 8)

                        Text("A backup is one .sitescan file. Restore it on any phone with SiteScan: open it from Files, AirDrop or mail. If that phone already has this site, the backup's work is added to each floor's history and nothing there is overwritten.")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)

                        if let made {
                            Label("Saved to Files › SiteScan › Backups", systemImage: "checkmark.circle.fill")
                                .font(Theme.caption).foregroundStyle(Theme.good)
                            ShareLink(item: made) { Label("Share \(made.lastPathComponent)", systemImage: "square.and.arrow.up") }
                                .buttonStyle(PrimaryButtonStyle())
                        } else {
                            Button {
                                working = true
                                do { made = try BackupService.makeBackup(projectId: projectId, store: store); Haptics.success() }
                                catch { self.error = error.localizedDescription }
                                working = false
                            } label: {
                                Label(working ? "Backing up…" : "Back up now", systemImage: "externaldrive.badge.timemachine")
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(working)
                        }
                        if let error {
                            Label(error, systemImage: "xmark.octagon.fill").font(Theme.caption).foregroundStyle(Theme.bad)
                        }

                        let older = BackupService.backups(siteId: projectId).filter { $0.url != made }
                        if !older.isEmpty {
                            SectionTitle(title: "Earlier backups", trailing: "\(older.count)")
                            VStack(spacing: 0) {
                                ForEach(older) { b in BackupFileRow(file: b) }
                            }
                            .softSurface(padding: 6)
                        }
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 30)
            }
            .themedBackground()
            .navigationTitle("Back up site")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct BackupFileRow: View {
    let file: BackupService.BackupFile
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.zipper").foregroundStyle(Theme.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.url.deletingPathExtension().lastPathComponent).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                Text("\(file.date.formatted(date: .abbreviated, time: .shortened)) · \(StorageUsage.format(file.bytes))")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: 0)
            ShareLink(item: file.url) { Image(systemName: "square.and.arrow.up") }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

/// Opens a .sitescan file: shows what's in it, then restores it as a new site or merges it into the same site.
struct RestoreSheet: View {
    @EnvironmentObject var store: ProjectStore
    @EnvironmentObject var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    let url: URL

    @State private var preview: BackupService.Preview?
    @State private var error: String?
    @State private var mode: BackupService.RestoreMode = .merge
    @State private var result: BackupService.RestoreResult?
    @State private var working = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error {
                        Label(error, systemImage: "xmark.octagon.fill").font(Theme.body).foregroundStyle(Theme.bad).softSurface()
                    } else if let result {
                        Label(result.summary, systemImage: "checkmark.circle.fill").font(Theme.body).foregroundStyle(Theme.good).softSurface()
                        Button {
                            dismiss()
                            router.openSite(result.projectId)
                        } label: { Label("Open site", systemImage: "building.2") }
                            .buttonStyle(PrimaryButtonStyle())
                    } else if let preview {
                        VStack(alignment: .leading, spacing: 10) {
                            Eyebrow("Backup", color: Theme.accent)
                            Text(preview.manifest.siteName).font(Theme.serif(26)).foregroundStyle(Theme.text)
                            ValueRow(label: "Made", value: preview.manifest.createdAt.formatted(date: .abbreviated, time: .shortened))
                            ValueRow(label: "By", value: preview.manifest.createdBy)
                            ValueRow(label: "Floors", value: "\(preview.manifest.floors)")
                            ValueRow(label: "Versions", value: "\(preview.manifest.versions)")
                            ValueRow(label: "Size", value: StorageUsage.format(preview.bytes))
                            ValueRow(label: "App version", value: preview.manifest.appVersion)
                        }
                        .softSurface()
                        .padding(.top, 8)

                        if preview.existsLocally {
                            SectionTitle(title: "This site is already on this phone")
                            Picker("Restore as", selection: $mode) {
                                Text("Add to my site").tag(BackupService.RestoreMode.merge)
                                Text("Separate copy").tag(BackupService.RestoreMode.newCopy)
                            }
                            .pickerStyle(.segmented)
                            Text(mode == .merge
                                 ? "Floors you don't have are added. On floors you both have, the backup's versions are added to the history as new versions. Your current plans don't change; restore any version from a floor's timeline."
                                 : "Restores the backup as a second site named “\(preview.manifest.siteName) (restored)”.")
                                .font(Theme.caption).foregroundStyle(Theme.textDim)
                        } else {
                            Text("Restores the site with all its floors, versions, photos and meshes.")
                                .font(Theme.caption).foregroundStyle(Theme.textDim)
                        }

                        Button {
                            working = true
                            do {
                                result = try BackupService.restore(url, mode: preview.existsLocally ? mode : .newCopy, store: store)
                                Haptics.success()
                            } catch {
                                self.error = error.localizedDescription
                            }
                            working = false
                        } label: {
                            Label(working ? "Restoring…" : "Restore", systemImage: "tray.and.arrow.down")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(working)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(40)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 30)
            }
            .themedBackground()
            .navigationTitle("Restore backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(result == nil ? "Cancel" : "Done") { dismiss() } } }
            .task {
                do { preview = try BackupService.inspect(url, store: store) }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}

/// Every backup in the Backups folder.
struct BackupsView: View {
    @EnvironmentObject var store: ProjectStore
    @EnvironmentObject var router: AppRouter
    @State private var files: [BackupService.BackupFile] = []
    @State private var confirmDelete: BackupService.BackupFile?
    @State private var backingUpAll = false
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Button {
                    backingUpAll = true
                    var n = 0
                    for p in store.projects where (try? BackupService.makeBackup(projectId: p.id, store: store)) != nil { n += 1 }
                    message = "Backed up \(FloorVersioning.plural(n, "site"))."
                    files = BackupService.backups()
                    backingUpAll = false
                } label: { Label("Back up every site now", systemImage: "externaldrive.badge.timemachine") }
                    .disabled(store.projects.isEmpty || backingUpAll)
                Button { router.showRestorePicker = true } label: { Label("Restore from a file…", systemImage: "tray.and.arrow.down") }
                if let message { Text(message).font(Theme.caption).foregroundStyle(Theme.good) }
            }
            .listRowBackground(Theme.surface)

            Section("On this phone") {
                if files.isEmpty { Text("No backups yet.").foregroundStyle(Theme.textDim) }
                ForEach(files) { f in
                    BackupFileRow(file: f)
                        .listRowInsets(EdgeInsets())
                        .contentShape(Rectangle())
                        .onTapGesture { router.restoreURL = f.url }
                        .swipeActions {
                            Button(role: .destructive) { confirmDelete = f } label: { Label("Delete", systemImage: "trash") }
                        }
                }
            }
            .listRowBackground(Theme.surface)
        }
        .themedForm()
        .navigationTitle("Backups")
        .onAppear { files = BackupService.backups() }
        .confirmationDialog("Delete this backup file?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let f = confirmDelete { BackupService.delete(f); files = BackupService.backups() }
                confirmDelete = nil
            }
        }
    }
}

/// Space by site and kind, with clean-up actions.
struct StorageManagerView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var usage: [StorageUsage.SiteUsage] = []
    @State private var confirm: CleanUp?
    @State private var message: String?
    private var keep: Int { AppSettingsStore.shared.settings.keepMediaVersions }

    struct CleanUp: Identifiable {
        enum Action { case rawScans, meshes, oldMedia }
        var action: Action
        var projectId: String
        var name: String
        var id: String { "\(action)-\(projectId)" }
    }

    var body: some View {
        List {
            Section {
                let total = usage.reduce(0) { $0 + $1.total }
                LabeledContent("SiteScan uses", value: StorageUsage.format(total))
                if let free = StorageUsage.freeBytes { LabeledContent("Free on this phone", value: StorageUsage.format(free)) }
                if let message { Text(message).font(Theme.caption).foregroundStyle(Theme.good) }
            }
            .listRowBackground(Theme.surface)

            ForEach(usage) { u in
                Section(u.name) {
                    ForEach(StorageUsage.Kind.allCases.filter { (u.byKind[$0] ?? 0) > 0 }) { k in
                        LabeledContent {
                            Text(StorageUsage.format(u.byKind[k] ?? 0)).monospacedDigit()
                        } label: {
                            Label(k.label, systemImage: k.symbol)
                        }
                    }
                    if (u.byKind[.rawScans] ?? 0) > 0 {
                        Button("Remove raw RoomPlan files…") { confirm = CleanUp(action: .rawScans, projectId: u.projectId, name: u.name) }
                    }
                    if (u.byKind[.meshes] ?? 0) > 0 {
                        Button("Remove LiDAR meshes…") { confirm = CleanUp(action: .meshes, projectId: u.projectId, name: u.name) }
                    }
                    if keep > 0 {
                        Button("Free photos and meshes of versions before the last \(keep)…") {
                            confirm = CleanUp(action: .oldMedia, projectId: u.projectId, name: u.name)
                        }
                    }
                }
                .listRowBackground(Theme.surface)
            }
        }
        .themedForm()
        .navigationTitle("Storage")
        .onAppear { usage = StorageUsage.usage(store: store) }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard let c = confirm else { return }
                let freed: Int
                switch c.action {
                case .rawScans: freed = StorageUsage.removeRawScans(projectId: c.projectId, store: store)
                case .meshes: freed = StorageUsage.removeMeshes(projectId: c.projectId, store: store)
                case .oldMedia: freed = StorageUsage.pruneOldVersionMedia(projectId: c.projectId, store: store, keep: keep)
                }
                message = "Freed \(StorageUsage.format(freed))."
                usage = StorageUsage.usage(store: store)
                confirm = nil
            }
        }
    }

    private var confirmTitle: String {
        guard let c = confirm else { return "" }
        switch c.action {
        case .rawScans: return "Remove the raw RoomPlan files of \(c.name)? Plans, measurements and photos stay. Exports will no longer include the raw scans."
        case .meshes: return "Remove the LiDAR meshes of \(c.name)? Thickness and ceiling measurements already taken from them stay. Backups made earlier still have them."
        case .oldMedia: return "Remove photos and meshes that only versions older than the last \(keep) of each floor of \(c.name) use? Those versions keep their plan. The current plan keeps everything."
        }
    }
}
