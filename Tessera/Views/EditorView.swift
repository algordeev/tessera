import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

enum EditorTab: String, CaseIterable, Identifiable {
    case layout, ratio, border, color, timeline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .layout: return "Layout"
        case .ratio: return "Ratio"
        case .border: return "Border"
        case .color: return "Color"
        case .timeline: return "Timeline"
        }
    }

    var icon: String {
        switch self {
        case .layout: return "square.grid.2x2"
        case .ratio: return "aspectratio"
        case .border: return "square.dashed"
        case .color: return "paintpalette"
        case .timeline: return "timeline.selection"
        }
    }
}

struct EditorView: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: EditorTab = .layout
    @State private var showPreview = false
    @State private var showExport = false
    @State private var isClosing = false
    @State private var showPicker = false
    @State private var pickerTarget: Int?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showMusicImporter = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            CanvasContainer(model: model,
                            showDividers: model.selectedCell == nil && model.swapSource == nil && (tab == .layout || tab == .border)) { i in
                openPicker(for: i)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg.onTapGesture { model.selectedCell = nil })

            if model.doc.hasTimedMedia && tab != .timeline {
                TransportBar(engine: model.engine)
            }
            bottomArea
        }
        .background(Theme.bg.ignoresSafeArea())
        .overlay { if model.isImporting { importingOverlay } }
        .photosPicker(isPresented: $showPicker, selection: $pickerItems,
                      maxSelectionCount: pickerTarget == nil ? LayoutCatalog.maxCells : 1,
                      selectionBehavior: .ordered, matching: .any(of: [.images, .videos]),
                      preferredItemEncoding: .current)
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            let target = pickerTarget
            pickerItems = []
            Task { await model.importMedia(items, into: target) }
        }
        .fileImporter(isPresented: $showMusicImporter, allowedContentTypes: [.audio]) { result in
            if case let .success(url) = result {
                Task { await model.importMusic(from: url) }
            }
        }
        .onChange(of: model.doc) { _, _ in model.scheduleSave() }
        .onChange(of: model.selectedCell) { _, _ in model.cellTool = nil }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await model.saveNow() } }
        }
        .onChange(of: model.doc.playbackKey) { _, _ in model.engine.sync(with: model.doc) }
        .onChange(of: model.doc.volumeKey) { _, _ in model.engine.applyVolumes(model.doc) }
        .task {
            #if DEBUG
            if Screenshots.pending != nil {
                model.engine.sync(with: model.doc)
                await Screenshots.apply(to: model, setTab: { tab = $0 }, showExport: { showExport = true })
            }
            if ProcessInfo.processInfo.arguments.contains("-rotatepanel") {
                model.selectedCell = 1
                model.doc.cells[1].rotation = 12
                try? await Task.sleep(for: .milliseconds(100))
                model.cellTool = .rotate
            }
            if ProcessInfo.processInfo.arguments.contains("-speedpanel") {
                tab = .timeline
                model.setSpeed(2, forCell: 0)
                model.timelineShowsSpeed = true
            }
            if ProcessInfo.processInfo.arguments.contains("-timeline") || ProcessInfo.processInfo.arguments.contains("-speedpanel") {
                tab = .timeline
                if let first = model.doc.cells.first, let clip = first.clips.first {
                    model.selectedClip = ClipRef(owner: .cell(first.id), clipID: clip.id)
                }
            }
            #endif
            await model.importPending()
            model.engine.sync(with: model.doc)
        }
        .fullScreenCover(isPresented: $showPreview) { PreviewView(model: model) }
        .sheet(isPresented: $showExport) { ExportView(model: model) }
        .alert("Import", isPresented: Binding(get: { model.errorMessage != nil },
                                               set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 18) {
            Button { close() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
            }
            .disabled(isClosing)
            Spacer()
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!model.canUndo)
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!model.canRedo)
            Button { openPicker(for: nil) } label: { Image(systemName: "plus.rectangle.on.rectangle") }
            Button {
                model.selectedCell = nil
                showPreview = true
            } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
            Button {
                model.engine.pause()
                showExport = true
            } label: {
                Label("Save", systemImage: "square.and.arrow.down")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Theme.gradient))
                    .foregroundStyle(.white)
            }
            .disabled(model.doc.isEmpty)
            .opacity(model.doc.isEmpty ? 0.5 : 1)
        }
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    // MARK: Bottom

    private var bottomArea: some View {
        VStack(spacing: 0) {
            Group {
                if model.swapSource != nil {
                    swapBanner
                } else if let i = model.selectedCell, i < model.doc.cellCount, model.doc.cells[i].media != nil {
                    switch model.cellTool {
                    case .rotate:
                        RotatePanel(model: model, index: i)
                    case .speed where model.doc.cells[i].isVideo:
                        CellSpeedPanel(model: model, index: i)
                    default:
                        CellToolbar(model: model, index: i,
                                    onReplace: { openPicker(for: i) },
                                    onTimeline: { model.selectedCell = nil; tab = .timeline })
                    }
                } else {
                    panel
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: bottomPanelHeight)
            .animation(.spring(duration: 0.3), value: bottomPanelHeight)

            tabBar
        }
        .background(Theme.panel.ignoresSafeArea(edges: .bottom))
    }

    private var bottomPanelHeight: CGFloat {
        if model.swapSource == nil, let i = model.selectedCell, i < model.doc.cellCount, model.doc.cells[i].media != nil {
            switch model.cellTool {
            case .rotate: return 290
            case .speed: return 220
            default: break
            }
            return tab == .timeline ? 290 : 160
        }
        if tab == .timeline {
            return model.selectedClip != nil && model.timelineShowsSpeed ? 400 : 290
        }
        return 160
    }

    @ViewBuilder
    private var panel: some View {
        switch tab {
        case .layout: LayoutPanel(model: model)
        case .ratio: RatioPanel(model: model)
        case .border: BorderPanel(model: model)
        case .color: ColorPanel(model: model)
        case .timeline: TimelinePanel(model: model) { showMusicImporter = true }
        }
    }

    private var tabBar: some View {
        HStack {
            ForEach(EditorTab.allCases) { t in
                Button {
                    tab = t
                    model.selectedCell = nil
                    model.swapSource = nil
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.icon).font(.system(size: 19, weight: .medium))
                        Text(t.title).font(.caption2.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(tab == t ? Theme.accent : Theme.inkSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
        .overlay(alignment: .top) { Divider().opacity(0.4) }
    }

    private var swapBanner: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.triangle.swap").font(.title2).foregroundStyle(Theme.accent)
            Text("Tap another cell to swap").font(.headline)
            Button("Cancel") { model.swapSource = nil }
                .buttonStyle(.bordered)
        }
    }

    private var importingOverlay: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text("Importing in original quality…").font(.subheadline)
            }
            .padding(24)
            .background(RoundedRectangle(cornerRadius: 18).fill(Theme.raised))
        }
    }

    private func openPicker(for index: Int?) {
        pickerTarget = index
        showPicker = true
    }

    /// Saves (if there's anything to keep), then leaves the editor.
    private func close() {
        isClosing = true
        model.engine.pause()
        Task {
            await model.saveNow()
            model.engine.teardown()
            dismiss()
        }
    }
}

struct TransportBar: View {
    let engine: PlaybackEngine

    var body: some View {
        HStack(spacing: 12) {
            Button { engine.togglePlay() } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.card))
                    .shadow(color: Theme.cardShadow, radius: 6, y: 2)
            }
            .foregroundStyle(Theme.ink)
            Slider(value: Binding(get: { engine.currentTime }, set: { engine.scrub(to: $0) }),
                   in: 0...max(engine.duration, 0.01)) { editing in
                if !editing { engine.seek(to: engine.currentTime) }
            }
            Text("\(formatTime(engine.currentTime)) / \(formatTime(engine.duration))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}
