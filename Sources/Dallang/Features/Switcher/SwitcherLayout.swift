import CoreGraphics

/// The order of the windows and where each one goes.
enum SwitcherLayout {
    static let gap: CGFloat = 28
    /// Icon and title under a picture.
    static let label: CGFloat = 34

    /// The one in use, then the ones used before it. `recent` remembers across
    /// desktops; on this one macOS' own order, front to back, is exact.
    static func order(_ all: [Int], recent: [Int], onScreen: [Int], current: Int?) -> [Int] {
        let known = Set(all)
        var result = recent.filter(known.contains)
        result += onScreen.filter { known.contains($0) && !result.contains($0) }
        var front = onScreen.filter(known.contains).makeIterator()
        let here = Set(onScreen)
        result = result.map { here.contains($0) ? front.next() ?? $0 : $0 }
        result += all.filter { !result.contains($0) }
        if let current, let index = result.firstIndex(of: current) { result.insert(result.remove(at: index), at: 0) }
        return result
    }

    /// Pictures side by side in as many rows as make them largest, each keeping
    /// its window's shape, smaller windows a little smaller.
    static func spread(_ windows: [CGSize], in area: CGRect) -> [CGRect] {
        guard !windows.isEmpty else { return [] }
        let tallest = max(windows.map(\.height).max() ?? 1, 1)
        let shapes = windows.map { window -> CGSize in
            let ratio = min(max(window.width / max(window.height, 1), 0.55), 2.1)
            let part = min(max((window.height / tallest).squareRoot(), 0.72), 1)
            return CGSize(width: ratio * part, height: part)
        }
        var best: (rows: [Range<Int>], height: CGFloat) = ([], 0)
        for count in 1...min(windows.count, 6) {
            let rows = split(shapes.map(\.width), into: count)
            let wide = rows.map { row -> CGFloat in
                let shape = shapes[row].reduce(CGFloat(0)) { $0 + $1.width }
                let room = area.width - gap * CGFloat(row.count - 1)
                return room / shape
            }.min() ?? 0
            let room = area.height - gap * CGFloat(rows.count - 1)
            let high = room / CGFloat(rows.count) - label
            let height = min(wide, high, area.height * 0.46)
            if height > best.height { best = (rows, height) }
        }
        let line = best.height + label + gap
        let total = CGFloat(best.rows.count) * line - gap
        var y = area.midY - total / 2
        var result: [CGRect] = []
        for row in best.rows {
            let widths = shapes[row].map { $0.width * best.height }
            let whole = widths.reduce(0, +) + gap * CGFloat(row.count - 1)
            var x = area.midX - whole / 2
            for (index, width) in zip(row, widths) {
                let height = shapes[index].height * best.height
                result.append(CGRect(x: x, y: y + best.height - height, width: width, height: height))
                x += width + gap
            }
            y += line
        }
        return result
    }

    /// Neighbours stay neighbours, and the rows come out about as wide.
    private static func split(_ widths: [CGFloat], into count: Int) -> [Range<Int>] {
        let share = widths.reduce(0, +) / CGFloat(count)
        var rows: [Range<Int>] = [], start = 0, used: CGFloat = 0
        for index in widths.indices {
            used += widths[index]
            let left = widths.count - index - 1, wanted = count - rows.count - 1
            let full = share * CGFloat(rows.count + 1) - widths[index] / 2
            if wanted > 0, left >= wanted, used >= full || left == wanted {
                rows.append(start..<index + 1)
                start = index + 1
            }
        }
        rows.append(start..<widths.count)
        return rows.filter { !$0.isEmpty }
    }

    /// The nearest picture in the row below or above; the same one at the edge.
    static func neighbour(of index: Int, in frames: [CGRect], down: Bool) -> Int {
        guard frames.indices.contains(index) else { return index }
        let me = frames[index]
        let beyond = frames.indices.filter { down ? frames[$0].maxY > me.maxY + 1 : frames[$0].maxY < me.maxY - 1 }
        guard let row = beyond.map({ frames[$0].maxY }).min(by: { abs($0 - me.maxY) < abs($1 - me.maxY) }) else { return index }
        return beyond.filter { abs(frames[$0].maxY - row) < 1 }.min { abs(frames[$0].midX - me.midX) < abs(frames[$1].midX - me.midX) } ?? index
    }
}
