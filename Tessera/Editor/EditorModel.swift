import SwiftUI
import PhotosUI
import CoreImage
import Observation

enum CellTool: Hashable {
    case rotate
    case speed
}

enum Haptics {
    static func snap() { UISelectionFeedbackGenerator().selectionChanged() }
}

enum ClipOwner: Hashable {
    case cell(UUID)
    case music
}

struct ClipRef: Hashable {
    var owner: ClipOwner
    var clipID: UUID
}

@MainActor
@Observable
final class EditorModel: Identifiable {
    let id: UUID              // also the saved project's id
    var name: String
    let createdAt: Date
    var doc: CollageDocument
    var selectedCell: Int?
    var selectedClip: ClipRef?
    var swapSource: Int?
    /// A focused tool panel open for the selected cell (rotation dial or speed).
    var cellTool: CellTool?
    /// Timeline clip tools show speed instead of volume.
    var timelineShowsSpeed = false
    /// True while two fingers are twisting a cell on the canvas.
    var isTwisting = false
    var isImporting = false
    var errorMessage: String?

    @ObservationIgnored var pendingItems: [PhotosPickerItem] = []
    private var undoStack: [CollageDocument] = []
    private var redoStack: [CollageDocument] = []

    let engine = PlaybackEngine()
    let thumbnails = ThumbnailStore()

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var isSaved = false

    init(template: LayoutTemplate, format: AspectFormat) {
        id = UUID()
        name = Date.now.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        createdAt = .now
        doc = CollageDocument(format: format, layout: template.root)
    }

    init(project: ProjectFile) {
        id = project.id
        name = project.name
        createdAt = project.createdAt
        doc = project.document
        isSaved = true
        for cell in doc.cells {
            if let media = cell.media { thumbnails.request(media) }
        }
        if let music = doc.music { thumbnails.requestWaveform(music) }
    }

    // MARK: Saving

    /// Autosave, debounced so rapid edits (drags, sliders) write once they settle.
    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await self?.saveNow()
        }
    }

    func saveNow() async {
        saveTask?.cancel()
        // A project with nothing in it isn't worth keeping until the user adds media.
        guard !doc.isEmpty || isSaved else { return }
        let file = ProjectFile(id: id, name: name, createdAt: createdAt, updatedAt: .now, document: doc)
        let thumbnail = await Self.renderThumbnail(doc)
        ProjectStore.shared.save(file, thumbnail: thumbnail)
        isSaved = true
    }

    nonisolated static func renderThumbnail(_ doc: CollageDocument) async -> Data? {
        await Task.detached(priority: .utility) {
            let long: CGFloat = 480
            let r = doc.format.ratio
            let size = r >= 1
                ? CGSize(width: long, height: (long / r).rounded())
                : CGSize(width: (long * r).rounded(), height: long)
            var images: [Int: CIImage] = [:]
            for (i, cell) in doc.activeCells.enumerated() {
                if let cg = cell.media?.preview.cgImage { images[i] = CIImage(cgImage: cg) }
            }
            let image = CollageRenderer.compose(scene: RenderScene(doc: doc, sources: []), size: size) { images[$0] }
            guard let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
            return UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)
        }.value
    }

    // MARK: Undo

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func checkpoint() {
        undoStack.append(doc)
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(doc)
        doc = previous
        sanitizeSelection()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(doc)
        doc = next
        sanitizeSelection()
    }

    private func sanitizeSelection() {
        if selectedCell == nil { cellTool = nil }
        if let s = selectedCell, s >= doc.cellCount || doc.cells[s].media == nil { selectedCell = nil }
        if let s = swapSource, s >= doc.cellCount { swapSource = nil }
        if let ref = selectedClip, clip(ref) == nil { selectedClip = nil }
    }

    // MARK: Layout & style

    func applyLayout(_ template: LayoutTemplate) {
        guard LayoutCatalog.signature(doc.layout) != template.id || doc.layout.leafCount != template.count else { return }
        checkpoint()
        doc.layout = template.root
        doc.ensureCellCount()
        sanitizeSelection()
    }

    func setFormat(_ format: AspectFormat) {
        guard format != doc.format else { return }
        checkpoint()
        doc.format = format
    }

    // MARK: Import

    func importPending() async {
        let items = pendingItems
        pendingItems = []
        if !items.isEmpty { await importMedia(items, into: nil) }
    }

    func importMedia(_ items: [PhotosPickerItem], into target: Int?) async {
        guard !items.isEmpty else { return }
        isImporting = true
        defer { isImporting = false }

        var loaded = [MediaItem?](repeating: nil, count: items.count)
        await withTaskGroup(of: (Int, MediaItem?).self) { group in
            for (i, item) in items.enumerated() {
                group.addTask { (i, try? await MediaImporter.load(item)) }
            }
            for await (i, media) in group { loaded[i] = media }
        }
        var queue = loaded.compactMap { $0 }
        if queue.count < items.count {
            errorMessage = queue.isEmpty ? "These items couldn't be imported." : "Some items couldn't be imported."
        }
        guard !queue.isEmpty else { return }

        checkpoint()
        if let target, target < doc.cells.count {
            doc.cells[target].assign(queue.removeFirst())
        }
        if !queue.isEmpty {
            var empties = emptyIndices()
            if queue.count > empties.count {
                let filled = doc.activeCells.filter { $0.media != nil }.count
                let total = min(filled + queue.count, LayoutCatalog.maxCells)
                if total > doc.cellCount {
                    doc.layout = LayoutCatalog.best(for: total).root
                    doc.ensureCellCount()
                    empties = emptyIndices()
                }
            }
            for (index, media) in zip(empties, queue) {
                doc.cells[index].assign(media)
            }
        }
        for cell in doc.activeCells {
            if let m = cell.media { thumbnails.request(m) }
        }
    }

    private func emptyIndices() -> [Int] {
        (0..<doc.cellCount).filter { doc.cells[$0].media == nil }
    }

    func importMusic(from url: URL) async {
        isImporting = true
        defer { isImporting = false }
        do {
            var track = try await MediaImporter.loadMusic(from: url)
            let length = doc.hasVideo ? min(track.duration, max(doc.videoDuration, 1)) : track.duration
            track.clips = [Clip(sourceStart: 0, sourceEnd: length, timelineStart: 0)]
            checkpoint()
            doc.music = track
            thumbnails.requestWaveform(track)
            selectedClip = ClipRef(owner: .music, clipID: track.clips[0].id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Cell tools

    func toggleFit(_ i: Int) {
        checkpoint()
        withAnimation(.spring(duration: 0.3)) {
            doc.cells[i].fit.toggle()
            doc.cells[i].zoom = 1
            doc.cells[i].offset = .zero
        }
    }

    // MARK: Rotation

    /// Sets the angle live (dial or twist); call `checkpoint()` once when the gesture starts.
    /// Returns true when the angle landed on a snap point, for haptics.
    @discardableResult
    func setRotation(_ i: Int, _ degrees: Double) -> Bool {
        let snapped = CollageGeometry.snappedAngle(CollageGeometry.normalizedAngle(degrees))
        let wasSnap = CollageGeometry.isSnapAngle(doc.cells[i].rotation)
        doc.cells[i].rotation = snapped
        return CollageGeometry.isSnapAngle(snapped) && !wasSnap
    }

    func rotateBy(_ i: Int, _ delta: Double) {
        checkpoint()
        withAnimation(.spring(duration: 0.3)) {
            doc.cells[i].rotation = CollageGeometry.normalizedAngle(doc.cells[i].rotation + delta)
            reclampOffset(i)
        }
    }

    func centerContent(_ i: Int) {
        checkpoint()
        withAnimation(.spring(duration: 0.3)) { doc.cells[i].offset = .zero }
    }

    func toggleAutoFill(_ i: Int) {
        checkpoint()
        withAnimation(.spring(duration: 0.3)) {
            doc.cells[i].autoFill.toggle()
            reclampOffset(i)
        }
    }

    func resetRotation(_ i: Int) {
        checkpoint()
        withAnimation(.spring(duration: 0.3)) {
            doc.cells[i].rotation = 0
            doc.cells[i].autoFill = true
            doc.cells[i].offset = .zero
        }
    }

    /// Keeps the content inside its valid range after a rotation or fill change.
    /// Cell size only matters as an aspect ratio here, so the unit layout rect is used.
    func reclampOffset(_ i: Int) {
        guard let media = doc.cells[i].media, i < doc.cellCount else { return }
        let unit = doc.layout.cellRects()[i]
        let size = CGSize(width: unit.width * doc.format.ratio * 1000, height: unit.height * 1000)
        doc.cells[i].offset = CollageGeometry.clampedOffset(cellSize: size, mediaSize: media.pixelSize, state: doc.cells[i])
    }

    func mirror(_ i: Int) {
        checkpoint()
        withAnimation(.spring(duration: 0.3)) { doc.cells[i].mirrored.toggle() }
    }

    func resetTransform(_ i: Int) {
        checkpoint()
        withAnimation(.spring(duration: 0.3)) {
            doc.cells[i].resetTransform()
            doc.cells[i].fit = false
        }
    }

    func toggleMute(_ i: Int) {
        checkpoint()
        doc.cells[i].muted.toggle()
    }

    func clear(_ i: Int) {
        checkpoint()
        if case .cell(let id) = selectedClip?.owner, id == doc.cells[i].id { selectedClip = nil }
        doc.cells[i].clear()
        selectedCell = nil
    }

    func swap(_ a: Int, _ b: Int) {
        swapSource = nil
        guard a != b, a < doc.cells.count, b < doc.cells.count else { return }
        checkpoint()
        withAnimation(.spring(duration: 0.35)) { doc.cells.swapAt(a, b) }
        selectedCell = doc.cells[b].media != nil ? b : nil
    }

    /// Repeats a video until it reaches the end of the longest other track.
    func repeatToFill(_ i: Int) {
        let cell = doc.cells[i]
        guard let media = cell.media, media.kind == .video, media.duration > 0.2 else { return }
        var others = doc
        others.cells[i].clips = []
        let target = others.duration
        var end = cell.clips.map(\.timelineEnd).max() ?? 0
        guard target > end + 0.1 else { return }
        checkpoint()
        var clips = cell.clips
        let speed = cell.clips.max { $0.timelineEnd < $1.timelineEnd }?.speed ?? 1
        while end < target - 0.05 {
            let sourceLength = min(media.duration, (target - end) * speed)
            let clip = Clip(sourceStart: 0, sourceEnd: sourceLength, timelineStart: end, speed: speed)
            clips.append(clip)
            end += clip.duration
        }
        doc.cells[i].clips = clips
    }

    // MARK: Clips

    func clips(for owner: ClipOwner) -> [Clip] {
        switch owner {
        case .cell(let id): return doc.cells.first { $0.id == id }?.clips ?? []
        case .music: return doc.music?.clips ?? []
        }
    }

    private func setClips(_ clips: [Clip], for owner: ClipOwner) {
        let sorted = clips.sorted { $0.timelineStart < $1.timelineStart }
        switch owner {
        case .cell(let id):
            if let i = doc.cells.firstIndex(where: { $0.id == id }) { doc.cells[i].clips = sorted }
        case .music:
            doc.music?.clips = sorted
        }
    }

    private func sourceDuration(_ owner: ClipOwner) -> Double {
        switch owner {
        case .cell(let id): return doc.cells.first { $0.id == id }?.media?.duration ?? 0
        case .music: return doc.music?.duration ?? 0
        }
    }

    func clip(_ ref: ClipRef) -> Clip? {
        clips(for: ref.owner).first { $0.id == ref.clipID }
    }

    private func neighbors(of base: Clip, in owner: ClipOwner) -> (prevEnd: Double, nextStart: Double) {
        let others = clips(for: owner).filter { $0.id != base.id }
        let prev = others.filter { $0.timelineStart < base.timelineStart }.map(\.timelineEnd).max() ?? 0
        let next = others.filter { $0.timelineStart >= base.timelineStart }.map(\.timelineStart).min() ?? .infinity
        return (prev, next)
    }

    private func update(_ ref: ClipRef, _ change: (inout Clip) -> Void) {
        var all = clips(for: ref.owner)
        guard let i = all.firstIndex(where: { $0.id == ref.clipID }) else { return }
        change(&all[i])
        setClips(all, for: ref.owner)
    }

    func move(_ ref: ClipRef, base: Clip, by dt: Double) {
        let (prev, next) = neighbors(of: base, in: ref.owner)
        let start = min(max(base.timelineStart + dt, prev), next - base.duration)
        update(ref) { $0.timelineStart = max(0, start) }
    }

    func trimStart(_ ref: ClipRef, base: Clip, by dt: Double) {
        let (prev, _) = neighbors(of: base, in: ref.owner)
        var d = dt                                   // in timeline seconds
        d = max(d, -base.sourceStart / base.speed)
        d = max(d, prev - base.timelineStart)
        d = min(d, base.duration - 0.25)
        update(ref) {
            $0.sourceStart = base.sourceStart + d * base.speed
            $0.timelineStart = base.timelineStart + d
        }
    }

    func trimEnd(_ ref: ClipRef, base: Clip, by dt: Double) {
        let (_, next) = neighbors(of: base, in: ref.owner)
        var d = dt                                   // in timeline seconds
        d = min(d, (sourceDuration(ref.owner) - base.sourceEnd) / base.speed)
        d = min(d, next - base.timelineEnd)
        d = max(d, -(base.duration - 0.25))
        update(ref) { $0.sourceEnd = base.sourceEnd + d * base.speed }
    }

    var canSplit: Bool {
        guard let ref = selectedClip, let c = clip(ref) else { return false }
        let t = engine.currentTime
        return t > c.timelineStart + 0.1 && t < c.timelineEnd - 0.1
    }

    func splitAtPlayhead() {
        guard canSplit, let ref = selectedClip, let c = clip(ref) else { return }
        let t = engine.currentTime
        checkpoint()
        var all = clips(for: ref.owner)
        guard let i = all.firstIndex(where: { $0.id == c.id }) else { return }
        let cut = c.sourceStart + (t - c.timelineStart) * c.speed
        let second = Clip(sourceStart: cut, sourceEnd: c.sourceEnd, timelineStart: t, speed: c.speed)
        all[i].sourceEnd = cut
        all.append(second)
        setClips(all, for: ref.owner)
        selectedClip = ClipRef(owner: ref.owner, clipID: second.id)
    }

    // MARK: Speed

    static let speedRange: ClosedRange<Double> = 0.25...4

    /// Changes one clip's speed. Later clips on the same track shift by the change in length,
    /// so gaps between clips stay the same and nothing overlaps.
    func setSpeed(_ speed: Double, for ref: ClipRef) {
        let v = min(max(speed, Self.speedRange.lowerBound), Self.speedRange.upperBound)
        var all = clips(for: ref.owner).sorted { $0.timelineStart < $1.timelineStart }
        guard let i = all.firstIndex(where: { $0.id == ref.clipID }) else { return }
        let oldEnd = all[i].timelineEnd
        all[i].speed = v
        let shift = all[i].timelineEnd - oldEnd
        for j in all.indices where j > i { all[j].timelineStart += shift }
        setClips(all, for: ref.owner)
    }

    /// Sets the same speed on every clip of a video cell, keeping the gaps between clips.
    func setSpeed(_ speed: Double, forCell i: Int) {
        let v = min(max(speed, Self.speedRange.lowerBound), Self.speedRange.upperBound)
        var all = doc.cells[i].clips.sorted { $0.timelineStart < $1.timelineStart }
        var shift = 0.0
        for j in all.indices {
            let oldLength = all[j].duration
            all[j].timelineStart += shift
            all[j].speed = v
            shift += all[j].duration - oldLength
        }
        doc.cells[i].clips = all
    }

    func deleteSelectedClip() {
        guard let ref = selectedClip else { return }
        checkpoint()
        var all = clips(for: ref.owner)
        all.removeAll { $0.id == ref.clipID }
        switch ref.owner {
        case .cell(let id):
            if all.isEmpty, let i = doc.cells.firstIndex(where: { $0.id == id }) {
                doc.cells[i].clear()
            } else {
                setClips(all, for: ref.owner)
            }
        case .music:
            if all.isEmpty { doc.music = nil } else { setClips(all, for: .music) }
        }
        selectedClip = nil
    }
}
