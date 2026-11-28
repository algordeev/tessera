import CoreGraphics

/// Shared geometry. The on-screen canvas and the exporter both use these functions,
/// so the saved file matches the preview exactly.
enum CollageGeometry {
    /// Cell frames in canvas space (top-left origin).
    static func cellFrames(layout: LayoutNode, size: CGSize, inner: CGFloat, outer: CGFloat) -> [CGRect] {
        let m = min(size.width, size.height)
        let o = outer * m, s = inner * m
        let avail = CGRect(origin: .zero, size: size).insetBy(dx: o, dy: o)
        let eps: CGFloat = 0.0001
        return layout.cellRects().map { u in
            var r = CGRect(x: avail.minX + u.minX * avail.width,
                           y: avail.minY + u.minY * avail.height,
                           width: u.width * avail.width,
                           height: u.height * avail.height)
            if u.minX > eps { r.origin.x += s / 2; r.size.width -= s / 2 }
            if u.maxX < 1 - eps { r.size.width -= s / 2 }
            if u.minY > eps { r.origin.y += s / 2; r.size.height -= s / 2 }
            if u.maxY < 1 - eps { r.size.height -= s / 2 }
            r.size.width = max(r.size.width, 1)
            r.size.height = max(r.size.height, 1)
            return r
        }
    }

    static func cornerRadius(_ fraction: CGFloat, canvas: CGSize, cell: CGRect) -> CGFloat {
        min(fraction * min(canvas.width, canvas.height), min(cell.width, cell.height) / 2)
    }

    static func orientedSize(_ size: CGSize, turns: Int) -> CGSize {
        turns % 2 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    /// Bounding rect of the (rotated) content, in the same space as `cell`.
    static func contentRect(cell: CGRect, mediaSize: CGSize, state: CellState) -> CGRect {
        let ms = orientedSize(mediaSize, turns: state.quarterTurns)
        guard ms.width > 0, ms.height > 0 else { return cell }
        let sx = cell.width / ms.width, sy = cell.height / ms.height
        let scale = (state.fit ? min(sx, sy) : max(sx, sy)) * state.zoom
        let w = ms.width * scale, h = ms.height * scale
        let cx = cell.midX + state.offset.width * cell.width
        let cy = cell.midY + state.offset.height * cell.height
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    /// Keeps content covering the cell (fill mode) or inside it (when smaller than the cell).
    static func clampedOffset(cellSize: CGSize, mediaSize: CGSize, state: CellState) -> CGSize {
        var centred = state
        centred.offset = .zero
        let r = contentRect(cell: CGRect(origin: .zero, size: cellSize), mediaSize: mediaSize, state: centred)
        let mx = abs(r.width - cellSize.width) / 2 / cellSize.width
        let my = abs(r.height - cellSize.height) / 2 / cellSize.height
        return CGSize(width: min(max(state.offset.width, -mx), mx),
                      height: min(max(state.offset.height, -my), my))
    }
}
