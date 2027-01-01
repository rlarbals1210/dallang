import SwiftUI

struct DockPreviewContent {
    struct Tile: Identifiable {
        let window: AppWindow
        let size: CGSize
        let title: String
        var id: Int { window.id }
    }

    let name: String
    let icon: NSImage?
    let rows: [[Tile]]
    /// Windows there was no room for.
    let more: Int
    /// Without screen recording there are only names.
    let needsAccess: Bool
}

/// The windows of the app under the pointer, above its Dock icon.
struct DockPreviewView: View {
    let content: DockPreviewContent
    let choose: (AppWindow) -> Void
    let allow: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                if let icon = content.icon {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                }
                Text(content.name).font(.system(size: 13, weight: .semibold))
                if content.more > 0 {
                    Text("외 \(content.more)개").font(.system(size: 12)).foregroundStyle(.ink.opacity(0.55))
                }
            }
            .padding(.leading, 5)
            VStack(spacing: 4) {
                ForEach(content.rows.indices, id: \.self) { row in
                    HStack(spacing: 4) {
                        ForEach(content.rows[row]) { tile in
                            DockPreviewTile(tile: tile, icon: content.icon) { choose(tile.window) }
                        }
                    }
                }
            }
            if content.needsAccess {
                Button(action: allow) {
                    Label("창 모습을 보려면 화면 기록 권한이 필요해요", systemImage: "hand.raised.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.ink.opacity(0.75))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 5)
            }
        }
        .padding(11)
        .foregroundStyle(.ink)
        .background {
            ZStack {
                LightBlurBackground(radius: 24)
                (scheme == .light ? Color.white.opacity(0.5) : Color.black.opacity(0.42))
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(scheme == .light ? 0.6 : 0.18), lineWidth: 0.8).allowsHitTesting(false))
        .fixedSize()
    }
}

private struct DockPreviewTile: View {
    let tile: DockPreviewContent.Tile
    let icon: NSImage?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.ink.opacity(0.08))
                    WindowPictureView(picture: WindowPictures.shared[tile.id], radius: 7) {
                        if let icon {
                            Image(nsImage: icon).resizable().frame(width: 38, height: 38).opacity(tile.window.isMinimized ? 0.6 : 1)
                        }
                    }
                    if let note = tile.window.note {
                        Text(note)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.black.opacity(0.6)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 6)
                    }
                }
                .frame(width: tile.size.width, height: tile.size.height)
                Text(tile.title)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.ink.opacity(hovering ? 1 : 0.75))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: tile.size.width)
            }
            .padding(5)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(hovering ? 0.14 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel([tile.title, tile.window.note].compactMap { $0 }.joined(separator: ", "))
    }
}
