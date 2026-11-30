import SwiftUI
import UIKit

/// Everything the scan captured as evidence for a floor: photos (tied to a wall or object, with
/// where the camera stood), the LiDAR mesh file, and measurement records.
struct EvidenceListView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String

    @State private var kind: EvidenceItem.Kind?
    @State private var viewing: EvidenceItem?

    private var floor: Floor? { store.project(projectId)?.floors.first { $0.id == floorId } }
    private var items: [EvidenceItem] {
        (floor?.evidence ?? []).filter { kind == nil || $0.kind == kind }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let f = floor { summary(f) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            FilterChip(text: "All", selected: kind == nil) { kind = nil }
                            ForEach(EvidenceItem.Kind.allCases, id: \.self) { k in
                                FilterChip(text: k.title, symbol: k.symbol, selected: kind == k) { kind = k }
                            }
                        }
                    }
                    if items.isEmpty {
                        Text(floor?.evidence == nil ? "No evidence yet. Scans record photos of each wall and object, the LiDAR mesh and measurements."
                                                    : "Nothing of this kind.")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                            .softSurface()
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                Button { viewing = item } label: { row(item) }.buttonStyle(TactileStyle(scale: 0.98))
                            }
                        }
                        .softSurface(padding: 6)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 30)
            }
            .themedBackground()
            .navigationTitle("Scan evidence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $viewing) { item in EvidenceDetailView(item: item, url: url(item)) }
        }
        .preferredColorScheme(.dark)
    }

    private func summary(_ f: Floor) -> some View {
        let ev = f.evidence ?? []
        return HStack {
            StatTile(value: "\(ev.filter { $0.kind == .photo }.count)", label: "Photos")
            StatTile(value: "\(ev.filter { $0.kind == .measurement }.count)", label: "Measurements", tint: Theme.accent)
            StatTile(value: f.scanStats?.coverage.map { "\(Int(($0 * 100).rounded()))%" } ?? "–", label: "Coverage", tint: Theme.good)
        }
    }

    private func url(_ item: EvidenceItem) -> URL? {
        item.file.map { store.assetURL(projectId: projectId, file: $0) }
    }

    private func row(_ item: EvidenceItem) -> some View {
        HStack(spacing: 12) {
            if item.kind == .photo, let u = url(item), let img = UIImage(contentsOfFile: u.path) {
                Image(uiImage: img).resizable().scaledToFill().frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                Image(systemName: item.kind.symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 54, height: 54).background(RoundedRectangle(cornerRadius: 10).fill(Theme.surfaceHigh))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.detail).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                Text(subtitle(item)).font(.system(size: 11)).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .contentShape(Rectangle())
    }

    private func subtitle(_ item: EvidenceItem) -> String {
        var parts = [item.objectType.capitalized + (item.objectId.map { " \($0)" } ?? "")]
        parts.append(item.at.formatted(date: .omitted, time: .shortened))
        if item.source != "auto" { parts.append(item.source) }
        if item.file == nil && item.kind != .measurement { parts.append("no file") }
        return parts.joined(separator: " · ")
    }
}

struct EvidenceDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let item: EvidenceItem
    let url: URL?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if item.kind == .photo, let url, let img = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ValueRow(label: "Kind", value: item.kind.title)
                        ValueRow(label: "About", value: item.objectType + (item.objectId.map { " \($0)" } ?? ""))
                        ValueRow(label: "Captured", value: item.at.formatted(date: .abbreviated, time: .shortened))
                        if let p = item.cameraPosition {
                            ValueRow(label: "Camera on plan", value: String(format: "x %.2f m, y %.2f m", p.x, p.y))
                        }
                        if let h = item.cameraHeadingRad {
                            ValueRow(label: "Heading", value: String(format: "%.0f°", h * 180 / Double.pi))
                        }
                        ValueRow(label: "Source", value: item.source)
                        if let f = item.file { ValueRow(label: "File", value: f) }
                    }
                    .softSurface()
                    Text(item.detail).font(Theme.body).foregroundStyle(Theme.text)
                    if let url, item.kind != .measurement, FileManager.default.fileExists(atPath: url.path) {
                        ShareLink(item: url) { Label("Share file", systemImage: "square.and.arrow.up") }
                            .buttonStyle(GhostButtonStyle())
                    }
                }
                .padding(Theme.gutter)
            }
            .themedBackground()
            .navigationTitle(item.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
