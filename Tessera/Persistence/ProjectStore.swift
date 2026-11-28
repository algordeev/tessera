import UIKit
import Observation

/// On-disk format of a saved project: `Application Support/Projects/<id>/project.json`
/// plus a `thumb.jpg` preview next to it. Media files live in the shared `MediaStore` library.
struct ProjectFile: Codable {
    var version = 1
    var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var document: CollageDocument
}

struct ProjectSummary: Identifiable {
    let id: UUID
    var name: String
    var updatedAt: Date
    var ratio: CGFloat
    var duration: Double
    var thumbnail: UIImage?
}

@MainActor
@Observable
final class ProjectStore {
    static let shared = ProjectStore()

    private(set) var projects: [ProjectSummary] = []
    @ObservationIgnored let directory: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("Projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        reload()
        collectGarbage()
    }

    // MARK: Paths

    private func folder(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func jsonURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("project.json") }
    private func thumbURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("thumb.jpg") }

    private func projectFolders() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    }

    private func read(_ url: URL) -> ProjectFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ProjectFile.self, from: data)
    }

    private func write(_ file: ProjectFile) {
        do {
            try FileManager.default.createDirectory(at: folder(file.id), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(file).write(to: jsonURL(file.id), options: .atomic)
        } catch {
            print("Project save failed: \(error)")
        }
    }

    private func summary(_ file: ProjectFile, thumbnail: UIImage?) -> ProjectSummary {
        ProjectSummary(id: file.id, name: file.name, updatedAt: file.updatedAt,
                       ratio: file.document.format.ratio, duration: file.document.duration, thumbnail: thumbnail)
    }

    // MARK: Listing

    func reload() {
        var list: [ProjectSummary] = []
        for dir in projectFolders() {
            guard let file = read(dir.appendingPathComponent("project.json")) else { continue }
            list.append(summary(file, thumbnail: UIImage(contentsOfFile: dir.appendingPathComponent("thumb.jpg").path)))
        }
        projects = list.sorted { $0.updatedAt > $1.updatedAt }
    }

    // MARK: Load & save

    /// Loads a project, dropping any media whose file has gone missing (for example after
    /// restoring a device backup, which doesn't include the media library).
    func load(_ id: UUID) -> ProjectFile? {
        guard var file = read(jsonURL(id)) else { return nil }
        let fm = FileManager.default
        for i in file.document.cells.indices {
            if let media = file.document.cells[i].media, !fm.fileExists(atPath: media.url.path) {
                file.document.cells[i].clear()
            }
        }
        if let music = file.document.music, !fm.fileExists(atPath: music.url.path) {
            file.document.music = nil
        }
        file.document.ensureCellCount()
        return file
    }

    func save(_ file: ProjectFile, thumbnail: Data?) {
        write(file)
        var thumb = projects.first { $0.id == file.id }?.thumbnail
        if let thumbnail {
            try? thumbnail.write(to: thumbURL(file.id), options: .atomic)
            thumb = UIImage(data: thumbnail)
        }
        projects.removeAll { $0.id == file.id }
        projects.insert(summary(file, thumbnail: thumb), at: 0)
    }

    // MARK: Management

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var file = read(jsonURL(id)) else { return }
        file.name = trimmed
        write(file)
        if let i = projects.firstIndex(where: { $0.id == id }) { projects[i].name = trimmed }
    }

    func duplicate(_ id: UUID) {
        guard var file = read(jsonURL(id)) else { return }
        let sourceThumb = try? Data(contentsOf: thumbURL(id))
        file.id = UUID()
        file.name += " copy"
        file.createdAt = .now
        file.updatedAt = .now
        save(file, thumbnail: sourceThumb)
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder(id))
        projects.removeAll { $0.id == id }
        collectGarbage()
    }

    /// Removes media files that no saved project references. Only call this while no editor is open.
    func collectGarbage() {
        var keep = Set<String>()
        for dir in projectFolders() {
            guard let file = read(dir.appendingPathComponent("project.json")) else { continue }
            for cell in file.document.cells {
                if let media = cell.media { keep.insert(media.fileName) }
            }
            if let music = file.document.music { keep.insert(music.fileName) }
        }
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: MediaStore.directory.path)) ?? []
        for name in names {
            let base = name.hasSuffix(MediaStore.previewSuffix) ? String(name.dropLast(MediaStore.previewSuffix.count)) : name
            if !keep.contains(base) {
                try? fm.removeItem(at: MediaStore.directory.appendingPathComponent(name))
            }
        }
    }
}
