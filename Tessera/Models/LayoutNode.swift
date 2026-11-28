import CoreGraphics
import Foundation

/// `.horizontal` places children side by side (the divider is vertical),
/// `.vertical` stacks children top to bottom (the divider is horizontal).
enum SplitAxis: String, Hashable, Codable {
    case horizontal
    case vertical
}

/// A collage layout is a binary tree of splits. Every split owns a draggable divider,
/// which makes all borders between cells adjustable.
indirect enum LayoutNode: Hashable, Codable {
    case leaf(Int)
    case split(SplitAxis, CGFloat, LayoutNode, LayoutNode)

    static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    var leafCount: Int {
        switch self {
        case .leaf: return 1
        case let .split(_, _, a, b): return a.leafCount + b.leafCount
        }
    }

    static func divide(_ rect: CGRect, _ axis: SplitAxis, _ ratio: CGFloat) -> (CGRect, CGRect) {
        switch axis {
        case .horizontal:
            let w = rect.width * ratio
            return (CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height),
                    CGRect(x: rect.minX + w, y: rect.minY, width: rect.width - w, height: rect.height))
        case .vertical:
            let h = rect.height * ratio
            return (CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h),
                    CGRect(x: rect.minX, y: rect.minY + h, width: rect.width, height: rect.height - h))
        }
    }

    private func collect(in rect: CGRect, into out: inout [Int: CGRect]) {
        switch self {
        case let .leaf(i):
            out[i] = rect
        case let .split(axis, ratio, a, b):
            let (ra, rb) = LayoutNode.divide(rect, axis, ratio)
            a.collect(in: ra, into: &out)
            b.collect(in: rb, into: &out)
        }
    }

    /// Unit-space rects (0...1, top-left origin), ordered by leaf index.
    func cellRects() -> [CGRect] {
        var dict: [Int: CGRect] = [:]
        collect(in: Self.unit, into: &dict)
        return (0..<leafCount).map { dict[$0] ?? .zero }
    }

    struct Divider: Identifiable {
        let path: [Int]
        let axis: SplitAxis
        let area: CGRect   // unit-space rect of the split that owns this divider
        let ratio: CGFloat
        var id: String { "d" + path.map(String.init).joined() }
    }

    func dividers(in rect: CGRect = LayoutNode.unit, path: [Int] = []) -> [Divider] {
        guard case let .split(axis, ratio, a, b) = self else { return [] }
        let (ra, rb) = Self.divide(rect, axis, ratio)
        return [Divider(path: path, axis: axis, area: rect, ratio: ratio)]
            + a.dividers(in: ra, path: path + [0])
            + b.dividers(in: rb, path: path + [1])
    }

    func settingRatio(_ newRatio: CGFloat, at path: [Int]) -> LayoutNode {
        guard case let .split(axis, ratio, a, b) = self else { return self }
        guard let head = path.first else { return .split(axis, newRatio, a, b) }
        let rest = Array(path.dropFirst())
        return head == 0
            ? .split(axis, ratio, a.settingRatio(newRatio, at: rest), b)
            : .split(axis, ratio, a, b.settingRatio(newRatio, at: rest))
    }

    func renumbered() -> LayoutNode {
        var n = 0
        return renumber(&n)
    }

    private func renumber(_ n: inout Int) -> LayoutNode {
        switch self {
        case .leaf:
            defer { n += 1 }
            return .leaf(n)
        case let .split(axis, r, a, b):
            let na = a.renumber(&n)
            let nb = b.renumber(&n)
            return .split(axis, r, na, nb)
        }
    }
}

struct LayoutTemplate: Identifiable, Hashable {
    let id: String
    let root: LayoutNode
    var count: Int { root.leafCount }
}

enum LayoutCatalog {
    static let maxCells = 12
    static let all: [LayoutTemplate] = build()

    static func templates(for count: Int) -> [LayoutTemplate] {
        all.filter { $0.count == count }
    }

    static func best(for count: Int) -> LayoutTemplate {
        let n = min(max(count, 1), maxCells)
        return templates(for: n).first ?? all[0]
    }

    static func signature(_ node: LayoutNode) -> String {
        node.cellRects()
            .map { String(format: "%.3f,%.3f,%.3f,%.3f", $0.minX, $0.minY, $0.width, $0.height) }
            .sorted()
            .joined(separator: "|")
    }

    // MARK: Builders

    private static let L = LayoutNode.leaf(0)

    static func stack(_ nodes: [LayoutNode], _ axis: SplitAxis) -> LayoutNode {
        guard let first = nodes.first else { return L }
        if nodes.count == 1 { return first }
        return .split(axis, 1 / CGFloat(nodes.count), first, stack(Array(nodes.dropFirst()), axis))
    }

    /// Rows stacked vertically, each row holding `counts[i]` equal cells.
    static func rows(_ counts: [Int]) -> LayoutNode {
        stack(counts.map { stack(Array(repeating: L, count: $0), .horizontal) }, .vertical)
    }

    /// Columns side by side, each column holding `counts[i]` equal cells.
    static func cols(_ counts: [Int]) -> LayoutNode {
        stack(counts.map { stack(Array(repeating: L, count: $0), .vertical) }, .horizontal)
    }

    static func compositions(_ n: Int, maxPart: Int, maxLen: Int) -> [[Int]] {
        if n == 0 { return [[]] }
        guard maxLen > 0 else { return [] }
        var out: [[Int]] = []
        for p in 1...min(n, maxPart) {
            for rest in compositions(n - p, maxPart: maxPart, maxLen: maxLen - 1) {
                out.append([p] + rest)
            }
        }
        return out
    }

    static func even(_ k: Int, parts: Int) -> [Int] {
        let base = k / parts, extra = k % parts
        return (0..<parts).map { base + ($0 >= parts - extra ? 1 : 0) }
    }

    private static func score(_ c: [Int], _ n: Int) -> Double {
        let mean = Double(n) / Double(c.count)
        let variance = c.map { pow(Double($0) - mean, 2) }.reduce(0, +) / Double(c.count)
        return variance + abs(Double(c.count) - Double(n).squareRoot()) * 0.6
    }

    private static func build() -> [LayoutTemplate] {
        var out: [LayoutTemplate] = []
        var seen = Set<String>()

        for n in 1...maxCells {
            var candidates: [LayoutNode] = []
            let comps = compositions(n, maxPart: 4, maxLen: 4).sorted { score($0, n) < score($1, n) }

            for c in comps.prefix(6) {
                candidates.append(rows(c))
                candidates.append(cols(c))
            }

            if n == 2 {
                candidates += [
                    .split(.horizontal, 0.62, L, L), .split(.vertical, 0.62, L, L),
                    .split(.horizontal, 0.38, L, L), .split(.vertical, 0.38, L, L),
                ]
            }

            if n >= 3 {
                let k = n - 1
                let strips = k <= 3 ? 1 : (k <= 8 ? 2 : 3)
                let parts = even(k, parts: strips)
                candidates += [
                    .split(.vertical, 0.62, L, rows(parts)),
                    .split(.horizontal, 0.62, L, cols(parts)),
                    .split(.vertical, 0.38, rows(parts), L),
                    .split(.horizontal, 0.38, cols(parts), L),
                ]
            }

            if n >= 4 {
                // Feature cell in the middle, with strips above and below.
                let k = n - 1
                let top = k / 2, bottom = k - top
                candidates.append(.split(.vertical, 0.25,
                                         stack(Array(repeating: L, count: top), .horizontal),
                                         .split(.vertical, 0.66, L, stack(Array(repeating: L, count: bottom), .horizontal))))
                candidates.append(.split(.horizontal, 0.25,
                                         stack(Array(repeating: L, count: top), .vertical),
                                         .split(.horizontal, 0.66, L, stack(Array(repeating: L, count: bottom), .vertical))))
            }

            for c in comps.dropFirst(6) {
                candidates.append(rows(c))
                candidates.append(cols(c))
            }

            var added = 0
            for node in candidates where added < 20 {
                let numbered = node.renumbered()
                let key = signature(numbered)
                if seen.insert(key).inserted {
                    out.append(LayoutTemplate(id: key, root: numbered))
                    added += 1
                }
            }
        }
        return out
    }
}
