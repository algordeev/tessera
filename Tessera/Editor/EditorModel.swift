import SwiftUI
import PhotosUI
import CoreImage
import Observation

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

    func rotate(_ i: Int) {
        checkpoint()
        withAnimation(.spring(duration: 0.3)) {
            doc.cells[i].quarterTurns = (doc.cells[i].quarterTurns + 1) % 4
            doc.cells[i].offset = .zero
        }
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
        while end < target - 0.05 {
            let length = min(media.duration, target - end)
            clips.append(Clip(sourceStart: 0, sourceEnd: length, timelineStart: end))
            end += length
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
        var d = dt
        d = max(d, -base.sourceStart)
        d = max(d, prev - base.timelineStart)
        d = min(d, base.duration - 0.25)
        update(ref) {
            $0.sourceStart = base.sourceStart + d
            $0.timelineStart = base.timelineStart + d
        }
    }

    func trimEnd(_ ref: ClipRef, base: Clip, by dt: Double) {
        let (_, next) = neighbors(of: base, in: ref.owner)
        var d = dt
        d = min(d, sourceDuration(ref.owner) - base.sourceEnd)
        d = min(d, next - base.timelineEnd)
        d = max(d, -(base.duration - 0.25))
        update(ref) { $0.sourceEnd = base.sourceEnd + d }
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
        let cut = c.sourceStart + (t - c.timelineStart)
        let second = Clip(sourceStart: cut, sourceEnd: c.sourceEnd, timelineStart: t)
        all[i].sourceEnd = cut
        all.append(second)
        setClips(all, for: ref.owner)
        selectedClip = ClipRef(owner: ref.owner, clipID: second.id)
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
