import CoreGraphics

/// Where the preview goes and how its windows are laid out.
enum DockPreviewLayout {
    enum Edge { case bottom, left, right }

    static let gap: CGFloat = 8
    static let mostWindows = 12

    /// `dock` and `screen` in the same coordinates.
    static func edge(dock: CGRect, screen: CGRect) -> Edge {
        if dock.width >= dock.height { return .bottom }
        return dock.midX < screen.midX ? .left : .right
    }

    /// A window's picture: its own shape, within reason.
    static func tile(_ window: CGSize, height: CGFloat) -> CGSize {
        let shape = window.width / max(window.height, 1)
        return CGSize(width: (height * min(max(shape, 0.95), 1.75)).rounded(), height: height)
    }

    /// Which window goes on which line.
    static func rows(_ widths: [CGFloat], spacing: CGFloat, limit: CGFloat) -> [[Int]] {
        var rows: [[Int]] = [], used: CGFloat = 0
        for (index, width) in widths.enumerated() {
            if rows.isEmpty || used + spacing + width > limit {
                rows.append([index])
                used = width
            } else {
                rows[rows.count - 1].append(index)
                used += spacing + width
            }
        }
        return rows
    }

    /// Accessibility counts from the top of the first screen, AppKit from its bottom.
    static func flipped(_ rect: CGRect, screenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: screenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func frame(_ size: CGSize, icon: CGRect, edge: Edge, screen: CGRect) -> CGRect {
        var origin: CGPoint
        switch edge {
        case .bottom: origin = CGPoint(x: icon.midX - size.width / 2, y: icon.maxY + gap)
        case .left: origin = CGPoint(x: icon.maxX + gap, y: icon.midY - size.height / 2)
        case .right: origin = CGPoint(x: icon.minX - gap - size.width, y: icon.midY - size.height / 2)
        }
        let room = screen.insetBy(dx: gap, dy: gap)
        origin.x = max(min(origin.x, room.maxX - size.width), room.minX)
        origin.y = max(min(origin.y, room.maxY - size.height), room.minY)
        return CGRect(x: origin.x.rounded(), y: origin.y.rounded(), width: size.width, height: size.height)
    }

    /// On the icon, on the preview, or on the way from one to the other.
    static func keeps(_ point: CGPoint, panel: CGRect, icon: CGRect, edge: Edge) -> Bool {
        if panel.insetBy(dx: -8, dy: -8).contains(point) || icon.insetBy(dx: -4, dy: -4).contains(point) { return true }
        let both = panel.union(icon)
        let way = edge == .bottom
            ? CGRect(x: icon.minX - 20, y: both.minY, width: icon.width + 40, height: both.height)
            : CGRect(x: both.minX, y: icon.minY - 20, width: both.width, height: icon.height + 40)
        return way.contains(point)
    }
}
