import SwiftUI

/// Pick the room to re-scan on its own. The rest of the floor is kept as it is.
struct PatchRoomPicker: View {
    @Environment(\.dismiss) private var dismiss
    let floor: Floor
    let hasFloorMap: Bool
    let onPick: (String) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Re-scan one room after a change, such as a new partition or moved furniture. Its walls, doors, windows, objects and devices are replaced; the rest of the floor, the APs and the room's name and use stay.")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                    Label(hasFloorMap ? "The scan lines up with this floor's saved map first, so the room lands exactly in place."
                                      : "This floor has no saved map, so the room is lined up by matching the walls around it. Scan a little past the doorway.",
                          systemImage: hasFloorMap ? "scope" : "exclamationmark.triangle")
                        .font(Theme.caption).foregroundStyle(hasFloorMap ? Theme.textDim : Theme.warn)
                    VStack(spacing: 0) {
                        ForEach(Array(floor.rooms.enumerated()), id: \.element.id) { i, room in
                            if i > 0 { Divider().overlay(Theme.hairline) }
                            Button {
                                Haptics.select()
                                onPick(room.id)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "square.dashed").foregroundStyle(Theme.accent).frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(room.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                                        Text(String(format: "%.0f m²", abs(polygonArea(room.polygon))) + " · "
                                             + FloorVersioning.plural(wallCount(room), "wall"))
                                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
                                }
                                .padding(12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TactileStyle(scale: 0.98))
                        }
                    }
                    .softSurface(padding: 4)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 30)
            }
            .themedBackground()
            .navigationTitle("Patch a room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func wallCount(_ room: Room) -> Int {
        floor.walls.filter { RoomPatch.inRegion($0.segment.midpoint, room.polygon) }.count
    }
}
