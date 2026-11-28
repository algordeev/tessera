import CoreGraphics

struct AspectFormat: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let width: CGFloat
    let height: CGFloat

    var ratio: CGFloat { width / height }

    static let all: [AspectFormat] = [
        AspectFormat(id: "1:1", name: "Square", width: 1, height: 1),
        AspectFormat(id: "4:5", name: "Portrait", width: 4, height: 5),
        AspectFormat(id: "9:16", name: "Story", width: 9, height: 16),
        AspectFormat(id: "3:4", name: "Classic", width: 3, height: 4),
        AspectFormat(id: "2:3", name: "Poster", width: 2, height: 3),
        AspectFormat(id: "16:9", name: "Wide", width: 16, height: 9),
        AspectFormat(id: "4:3", name: "Landscape", width: 4, height: 3),
        AspectFormat(id: "3:2", name: "Photo", width: 3, height: 2),
        AspectFormat(id: "1.91:1", name: "Banner", width: 1.91, height: 1),
    ]
}
