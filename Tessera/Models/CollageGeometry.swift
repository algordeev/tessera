import CoreGraphics
import Foundation

/// Where a cell's media sits: its centre, its UNROTATED size, and its clockwise rotation.
struct ContentPlacement {
    var center: CGPoint
    var size: CGSize
    var angle: Double   // degrees, clockwise

    /// Axis-aligned bounding box of the rotated content.
    var boundingSize: CGSize {
        let r = angle * .pi / 180
        let c = abs(cos(r)), s = abs(sin(r))
        return CGSize(width: size.width * c + size.height * s, height: size.width * s + size.height * c)
    }
}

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

    // MARK: Angles

    /// Wraps any angle into -180...180 (180 rather than -180).
    static func normalizedAngle(_ a: Double) -> Double {
        let x = (a + 180).truncatingRemainder(dividingBy: 360)
        let wrapped = (x < 0 ? x + 360 : x) - 180
        return wrapped <= -180 ? 180 : wrapped
    }

    static let snapAngles: [Double] = [-180, -90, 0, 90, 180]

    /// Pulls angles within 2° of 0, ±90 or 180 onto them.
    static func snappedAngle(_ a: Double) -> Double {
        for k in snapAngles where abs(a - k) <= 2 { return k == -180 ? 180 : k }
        return a
    }

    static func isSnapAngle(_ a: Double) -> Bool {
        snapAngles.contains { abs(a - $0) < 0.001 }
    }

    // MARK: Placement

    /// Unrotated content size before the user's zoom: aspect-fill (covering the cell even when rotated,
    /// if `autoFill`) or aspect-fit (the rotated content fits inside the cell).
    private static func baseSize(cell: CGSize, media: CGSize, state: CellState) -> CGSize {
        let r = state.rotation * .pi / 180
        let c = abs(cos(r)), s = abs(sin(r))
        let mw = media.width, mh = media.height
        if state.fit {
            let scale = min(cell.width / (mw * c + mh * s), cell.height / (mw * s + mh * c))
            return CGSize(width: mw * scale, height: mh * scale)
        }
        var scale = max(cell.width / mw, cell.height / mh)
        if state.autoFill {
            let w = mw * scale, h = mh * scale
            scale *= max(1, (cell.width * c + cell.height * s) / w, (cell.width * s + cell.height * c) / h)
        }
        return CGSize(width: mw * scale, height: mh * scale)
    }

    static func placement(cell: CGRect, mediaSize: CGSize, state: CellState) -> ContentPlacement {
        guard mediaSize.width > 0, mediaSize.height > 0 else {
            return ContentPlacement(center: CGPoint(x: cell.midX, y: cell.midY), size: cell.size, angle: 0)
        }
        let base = baseSize(cell: cell.size, media: mediaSize, state: state)
        let size = CGSize(width: base.width * state.zoom, height: base.height * state.zoom)
        let center = CGPoint(x: cell.midX + state.offset.width * cell.width,
                             y: cell.midY + state.offset.height * cell.height)
        return ContentPlacement(center: center, size: size, angle: state.rotation)
    }

    /// True when the rotated content fully covers the cell (no background corners).
    private static func covers(cellSize: CGSize, placement p: ContentPlacement) -> Bool {
        let r = -p.angle * .pi / 180
        let cs = cos(r), sn = sin(r)
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: cellSize.width, y: 0),
                       CGPoint(x: 0, y: cellSize.height), CGPoint(x: cellSize.width, y: cellSize.height)]
        for corner in corners {
            let dx = corner.x - p.center.x, dy = corner.y - p.center.y
            let lx = dx * cs - dy * sn, ly = dx * sn + dy * cs
            if abs(lx) > p.size.width / 2 + 0.5 || abs(ly) > p.size.height / 2 + 0.5 { return false }
        }
        return true
    }

    /// Limits the offset so filled content never reveals background corners. In fit mode, or with
    /// auto-fill off, the content may move until its bounding box meets the cell edge.
    static func clampedOffset(cellSize: CGSize, mediaSize: CGSize, state: CellState) -> CGSize {
        let cell = CGRect(origin: .zero, size: cellSize)
        if state.fit || !state.autoFill {
            var centred = state
            centred.offset = .zero
            let b = placement(cell: cell, mediaSize: mediaSize, state: centred).boundingSize
            let mx = abs(b.width - cellSize.width) / 2 / cellSize.width
            let my = abs(b.height - cellSize.height) / 2 / cellSize.height
            return CGSize(width: min(max(state.offset.width, -mx), mx),
                          height: min(max(state.offset.height, -my), my))
        }
        if covers(cellSize: cellSize, placement: placement(cell: cell, mediaSize: mediaSize, state: state)) {
            return state.offset
        }
        // Pull the offset back toward the centre until the corners are covered again.
        var lo: CGFloat = 0, hi: CGFloat = 1
        var probe = state
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            probe.offset = CGSize(width: state.offset.width * mid, height: state.offset.height * mid)
            if covers(cellSize: cellSize, placement: placement(cell: cell, mediaSize: mediaSize, state: probe)) {
                lo = mid
            } else {
                hi = mid
            }
        }
        return CGSize(width: state.offset.width * lo, height: state.offset.height * lo)
    }
}
