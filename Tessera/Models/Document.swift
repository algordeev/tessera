import SwiftUI
import CoreImage

struct RGBAColor: Hashable, Codable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(_ color: Color) {
        var rr: CGFloat = 0, gg: CGFloat = 0, bb: CGFloat = 0, aa: CGFloat = 0
        UIColor(color).getRed(&rr, green: &gg, blue: &bb, alpha: &aa)
        func c(_ v: CGFloat) -> Double { Double(min(max(v, 0), 1)) }
        self.init(r: c(rr), g: c(gg), b: c(bb), a: c(aa))
    }

    static let white = RGBAColor(r: 1, g: 1, b: 1)

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    var ciColor: CIColor {
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let c = CIColor(red: r, green: g, blue: b, alpha: a, colorSpace: space) {
            return c
        }
        return CIColor(red: r, green: g, blue: b, alpha: a)
    }

    static let presets: [RGBAColor] = [
        RGBAColor(r: 1, g: 1, b: 1),
        RGBAColor(r: 0, g: 0, b: 0),
        RGBAColor(r: 0.96, g: 0.94, b: 0.90),
        RGBAColor(r: 0.16, g: 0.16, b: 0.18),
        RGBAColor(r: 0.98, g: 0.80, b: 0.82),
        RGBAColor(r: 1.00, g: 0.74, b: 0.56),
        RGBAColor(r: 0.99, g: 0.91, b: 0.55),
        RGBAColor(r: 0.70, g: 0.89, b: 0.76),
        RGBAColor(r: 0.67, g: 0.82, b: 0.98),
        RGBAColor(r: 0.80, g: 0.74, b: 0.96),
        RGBAColor(r: 0.93, g: 0.33, b: 0.38),
        RGBAColor(r: 0.13, g: 0.22, b: 0.42),
    ]
}

enum MediaKind: String, Hashable, Codable {
    case photo
    case video
}

/// An imported photo or video. The original file is kept untouched in the app's media library
/// so exports read full-resolution pixels; `preview` is a downsampled image for the UI.
/// Only the file name is stored, because the app container path changes between installs.
struct MediaItem: Identifiable, Hashable, Codable {
    let id: UUID
    let kind: MediaKind
    let fileName: String
    let pixelSize: CGSize      // display-oriented pixel size
    let duration: Double       // 0 for photos
    let frameRate: Float

    init(id: UUID, kind: MediaKind, url: URL, pixelSize: CGSize, duration: Double, frameRate: Float) {
        self.id = id
        self.kind = kind
        self.fileName = url.lastPathComponent
        self.pixelSize = pixelSize
        self.duration = duration
        self.frameRate = frameRate
    }

    var url: URL { MediaStore.directory.appendingPathComponent(fileName) }
    var preview: UIImage { PreviewCache.shared.image(for: self) }

    static func == (a: MediaItem, b: MediaItem) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A piece of source media placed on the timeline, optionally sped up or slowed down.
struct Clip: Identifiable, Hashable, Codable {
    var id = UUID()
    var sourceStart: Double
    var sourceEnd: Double
    var timelineStart: Double
    var speed: Double = 1          // 0.25...4

    init(sourceStart: Double, sourceEnd: Double, timelineStart: Double, speed: Double = 1) {
        self.sourceStart = sourceStart
        self.sourceEnd = sourceEnd
        self.timelineStart = timelineStart
        self.speed = speed
    }

    /// Length of source media used.
    var sourceDuration: Double { sourceEnd - sourceStart }
    /// Length on the timeline (after speed).
    var duration: Double { sourceDuration / speed }
    var timelineEnd: Double { timelineStart + duration }

    // Older saves have no `speed`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        sourceStart = try c.decode(Double.self, forKey: .sourceStart)
        sourceEnd = try c.decode(Double.self, forKey: .sourceEnd)
        timelineStart = try c.decode(Double.self, forKey: .timelineStart)
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
    }
}

struct CellState: Identifiable, Hashable, Codable {
    var id = UUID()
    var media: MediaItem?
    var zoom: CGFloat = 1
    var offset: CGSize = .zero     // content centre offset, as a fraction of the cell size
    var rotation: Double = 0       // degrees clockwise, -180...180
    var autoFill = true            // zoom in so rotation never shows empty corners
    var mirrored = false
    var fit = false                // aspect-fit instead of aspect-fill
    var clips: [Clip] = []
    var volume: Float = 1
    var muted = false

    init() {}

    var isVideo: Bool { media?.kind == .video }

    /// The speed shared by all clips, or nil when they differ.
    var uniformSpeed: Double? {
        guard let first = clips.first?.speed else { return nil }
        return clips.allSatisfy { abs($0.speed - first) < 0.001 } ? first : nil
    }

    mutating func assign(_ m: MediaItem) {
        media = m
        resetTransform()
        fit = false
        clips = m.kind == .video ? [Clip(sourceStart: 0, sourceEnd: m.duration, timelineStart: 0)] : []
    }

    mutating func resetTransform() {
        zoom = 1
        offset = .zero
        rotation = 0
        autoFill = true
        mirrored = false
    }

    mutating func clear() {
        media = nil
        clips = []
        resetTransform()
        fit = false
        volume = 1
        muted = false
    }

    private enum LegacyKeys: String, CodingKey { case quarterTurns }

    // Older saves stored 90° steps as `quarterTurns` and have no `rotation`/`autoFill`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        media = try c.decodeIfPresent(MediaItem.self, forKey: .media)
        zoom = try c.decodeIfPresent(CGFloat.self, forKey: .zoom) ?? 1
        offset = try c.decodeIfPresent(CGSize.self, forKey: .offset) ?? .zero
        if let r = try c.decodeIfPresent(Double.self, forKey: .rotation) {
            rotation = r
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            let turns = try legacy.decodeIfPresent(Int.self, forKey: .quarterTurns) ?? 0
            rotation = CollageGeometry.normalizedAngle(Double(turns) * 90)
        }
        autoFill = try c.decodeIfPresent(Bool.self, forKey: .autoFill) ?? true
        mirrored = try c.decodeIfPresent(Bool.self, forKey: .mirrored) ?? false
        fit = try c.decodeIfPresent(Bool.self, forKey: .fit) ?? false
        clips = try c.decodeIfPresent([Clip].self, forKey: .clips) ?? []
        volume = try c.decodeIfPresent(Float.self, forKey: .volume) ?? 1
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
    }
}

struct MusicTrack: Identifiable, Hashable, Codable {
    var id = UUID()
    var fileName: String
    var title: String
    var duration: Double
    var clips: [Clip] = []
    var volume: Float = 1
    var fadeIn: Double = 0
    var fadeOut: Double = 0

    init(url: URL, title: String, duration: Double) {
        self.fileName = url.lastPathComponent
        self.title = title
        self.duration = duration
    }

    var url: URL { MediaStore.directory.appendingPathComponent(fileName) }
}

struct CollageDocument: Hashable, Codable {
    var format: AspectFormat
    var layout: LayoutNode
    var cells: [CellState]
    var innerSpacing: CGFloat = 0.012   // fraction of the canvas' shorter side
    var outerPadding: CGFloat = 0.012
    var cornerRadius: CGFloat = 0
    var background: RGBAColor = .white
    var music: MusicTrack?
    var keepPitch = true                // keep voices natural when clips are sped up or slowed down

    init(format: AspectFormat, layout: LayoutNode) {
        self.format = format
        self.layout = layout
        self.cells = (0..<layout.leafCount).map { _ in CellState() }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(AspectFormat.self, forKey: .format)
        layout = try c.decode(LayoutNode.self, forKey: .layout)
        cells = try c.decode([CellState].self, forKey: .cells)
        innerSpacing = try c.decodeIfPresent(CGFloat.self, forKey: .innerSpacing) ?? 0.012
        outerPadding = try c.decodeIfPresent(CGFloat.self, forKey: .outerPadding) ?? 0.012
        cornerRadius = try c.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? 0
        background = try c.decodeIfPresent(RGBAColor.self, forKey: .background) ?? .white
        music = try c.decodeIfPresent(MusicTrack.self, forKey: .music)
        keepPitch = try c.decodeIfPresent(Bool.self, forKey: .keepPitch) ?? true
    }

    var cellCount: Int { layout.leafCount }
    var activeCells: [CellState] { Array(cells.prefix(cellCount)) }

    mutating func ensureCellCount() {
        while cells.count < cellCount { cells.append(CellState()) }
    }

    var videoDuration: Double {
        activeCells.filter(\.isVideo).flatMap(\.clips).map(\.timelineEnd).max() ?? 0
    }

    var duration: Double {
        max(videoDuration, music?.clips.map(\.timelineEnd).max() ?? 0)
    }

    var hasVideo: Bool { activeCells.contains { $0.isVideo && !$0.clips.isEmpty } }
    var hasTimedMedia: Bool { duration > 0.01 }
    var isEmpty: Bool { activeCells.allSatisfy { $0.media == nil } && music == nil }

    // Keys used to decide when playback must be rebuilt, or only re-mixed.
    struct CellKey: Hashable {
        var id: UUID
        var media: UUID?
        var clips: [Clip]
    }

    struct PlaybackKey: Hashable {
        var cells: [CellKey]
        var music: MusicTrack?
        var keepPitch: Bool
    }

    struct VolumeKey: Hashable {
        var id: UUID
        var volume: Float
        var muted: Bool
    }

    var playbackKey: PlaybackKey {
        PlaybackKey(cells: activeCells.map { CellKey(id: $0.id, media: $0.media?.id, clips: $0.clips) }, music: music, keepPitch: keepPitch)
    }

    var volumeKey: [VolumeKey] {
        activeCells.map { VolumeKey(id: $0.id, volume: $0.volume, muted: $0.muted) }
    }
}
