#if DEBUG
import SwiftUI

/// Debug-only App Store screenshot mode. Copy stock media into the app's Documents/Stock folder, then launch with
/// `-shots <home|editor|rotate|speed|ratio|export>` (and `-appearance light`). It replaces all saved projects
/// with sample collages built from that media and opens the requested screen.
enum ScreenshotScene: String {
    case home, editor, rotate, speed, ratio, export
}

@MainActor
enum Screenshots {
    static var scene: ScreenshotScene? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-shots"), i + 1 < args.count else { return nil }
        return ScreenshotScene(rawValue: args[i + 1])
    }

    /// Set by HomeView before opening the editor; consumed by EditorView.
    static var pending: ScreenshotScene?

    /// Written once a scene has fully settled, so the capture script knows when to take the screenshot.
    static func markReady(after delay: Duration = .seconds(2)) async {
        try? await Task.sleep(for: delay)
        try? "ready".write(to: DemoContent.documents.appendingPathComponent("shot_ready.txt"), atomically: true, encoding: .utf8)
    }

    private static var stock: URL { DemoContent.documents.appendingPathComponent("Stock") }

    private static func load(_ name: String) async throws -> MediaItem {
        let source = stock.appendingPathComponent(name)
        let dest = MediaStore.newURL(ext: source.pathExtension)
        try FileManager.default.copyItem(at: source, to: dest)
        return source.pathExtension.lowercased() == "mp4"
            ? try await MediaImporter.makeVideo(url: dest)
            : try MediaImporter.makePhoto(url: dest)
    }

    private static func project(_ name: String, format: String, layout: LayoutNode, media: [MediaItem]) -> EditorModel {
        let f = AspectFormat.all.first { $0.id == format } ?? AspectFormat.all[0]
        let model = EditorModel(template: LayoutTemplate(id: name, root: layout), format: f)
        model.name = name
        for (i, m) in media.enumerated() where i < model.doc.cells.count {
            model.doc.cells[i].assign(m)
            model.thumbnails.request(m)
        }
        model.doc.cornerRadius = 0.03
        return model
    }

    /// Builds the sample projects and returns the ones the editor scenes open: (hero, story).
    static func prepare() async -> (hero: UUID, story: UUID)? {
        let store = ProjectStore.shared
        for p in store.projects { store.delete(p.id) }
        do {
            let waves = try await load("v1_waves.mp4")
            let breakfast = try await load("v2_breakfast.mp4")
            let dogs = try await load("v3_dogs.mp4")
            let driftwood = try await load("p01_driftwood.jpg")
            let hill = try await load("p02_ocean_hill.jpg")
            let lake = try await load("p03_mountain_lake.jpg")
            let green = try await load("p04_green_mountains.jpg")
            let calm = try await load("p05_calm_water.jpg")
            let snow = try await load("p06_snow_mountain.jpg")
            let sunset = try await load("p07_waves_sunset.jpg")
            let meals = try await load("p09_meals.jpg")

            let L = LayoutNode.leaf(0)
            let brunch = project("Brunch", format: "1:1", layout: .split(.horizontal, 0.5, L, L).renumbered(),
                                 media: [meals, breakfast])
            await brunch.saveNow()

            let hike = project("Weekend hike", format: "4:5",
                               layout: .split(.horizontal, 0.58, L, .split(.vertical, 0.5, L, L)).renumbered(),
                               media: [dogs, green, calm])
            await hike.saveNow()

            let story = project("Mountain lakes", format: "9:16",
                                layout: .split(.vertical, 0.55, L, .split(.horizontal, 0.5, L, L)).renumbered(),
                                media: [lake, snow, calm])
            await story.saveNow()

            let hero = project("Coast trip", format: "4:5",
                               layout: .split(.vertical, 0.56, L,
                                              .split(.horizontal, 1.0 / 3.0, L, .split(.horizontal, 0.5, L, L))).renumbered(),
                               media: [waves, sunset, hill, driftwood])
            await hero.saveNow()
            return (hero.id, story.id)
        } catch {
            print("Screenshot setup failed: \(error)")
            return nil
        }
    }

    /// Puts the open editor into the state for the pending scene.
    static func apply(to model: EditorModel, setTab: (EditorTab) -> Void, showExport: () -> Void) async {
        guard let scene = pending else { return }
        pending = nil
        try? await Task.sleep(for: .milliseconds(600))
        switch scene {
        case .home:
            break
        case .editor:
            setTab(.layout)
            model.engine.seek(to: 2.0)
        case .rotate:
            model.doc.cells[1].rotation = -9
            model.reclampOffset(1)
            model.selectedCell = 1
            try? await Task.sleep(for: .milliseconds(100))
            model.cellTool = .rotate
            model.engine.seek(to: 2.0)
        case .speed:
            setTab(.timeline)
            await model.importMusic(from: stock.appendingPathComponent("Summer Breeze.m4a"))
            model.setSpeed(2, forCell: 0)
            if let clip = model.doc.cells[0].clips.first {
                model.selectedClip = ClipRef(owner: .cell(model.doc.cells[0].id), clipID: clip.id)
            }
            model.timelineShowsSpeed = true
            try? await Task.sleep(for: .milliseconds(500))
            model.engine.seek(to: 1.2)
        case .ratio:
            setTab(.ratio)
            model.engine.seek(to: 2.0)
        case .export:
            model.engine.seek(to: 2.0)
            try? await Task.sleep(for: .milliseconds(300))
            showExport()
        }
        await markReady()
    }
}
#endif
