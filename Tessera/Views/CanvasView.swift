import SwiftUI

/// Fits the collage canvas into the available space in the editor.
struct CanvasContainer: View {
    @Bindable var model: EditorModel
    var showDividers: Bool
    var onEmptyTap: (Int) -> Void

    var body: some View {
        GeometryReader { geo in
            let size = fitSize(ratio: model.doc.format.ratio,
                               in: CGSize(width: geo.size.width - 32, height: geo.size.height - 24))
            CollageCanvas(model: model, size: size, interactive: true, showDividers: showDividers, onEmptyTap: onEmptyTap)
                .overlay(Rectangle().stroke(Theme.canvasOutline, lineWidth: 1))
                .shadow(color: Theme.canvasShadow, radius: 18, y: 8)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                .animation(.spring(duration: 0.35), value: model.doc.format)
        }
    }
}

struct CollageCanvas: View {
    @Bindable var model: EditorModel
    let size: CGSize
    let interactive: Bool
    let showDividers: Bool
    var onEmptyTap: (Int) -> Void = { _ in }

    var body: some View {
        let doc = model.doc
        let frames = CollageGeometry.cellFrames(layout: doc.layout, size: size, inner: doc.innerSpacing, outer: doc.outerPadding)
        ZStack(alignment: .topLeading) {
            doc.background.color
            ForEach(Array(frames.enumerated()), id: \.offset) { i, frame in
                CellView(model: model, index: i, frame: frame, canvasSize: size, interactive: interactive, onEmptyTap: onEmptyTap)
                    .position(x: frame.midX, y: frame.midY)
            }
            if interactive && showDividers {
                DividerHandles(model: model, size: size)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .coordinateSpace(.named("canvas"))
        .allowsHitTesting(interactive)
    }
}

struct CellView: View {
    @Bindable var model: EditorModel
    let index: Int
    let frame: CGRect
    let canvasSize: CGSize
    let interactive: Bool
    let onEmptyTap: (Int) -> Void

    @State private var dragBase: CGSize?
    @State private var zoomBase: CGFloat?
    @State private var angleBase: Double?
    @State private var editing = false

    var body: some View {
        let cell = model.doc.cells[index]
        let radius = CollageGeometry.cornerRadius(model.doc.cornerRadius, canvas: canvasSize, cell: frame)
        let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
        let selected = interactive && model.selectedCell == index
        let swapping = interactive && model.swapSource != nil

        ZStack {
            if let media = cell.media {
                content(media: media, cell: cell)
            } else if interactive {
                placeholder
            }
        }
        .frame(width: frame.width, height: frame.height)
        .clipShape(shape)
        .contentShape(shape)
        .overlay {
            if selected && (model.cellTool == .rotate || model.isTwisting) {
                rotationGuides(angle: cell.rotation)
            }
        }
        .overlay(alignment: .topTrailing) {
            if interactive, cell.isVideo, let speed = cell.uniformSpeed, abs(speed - 1) > 0.001 {
                Text(formatSpeed(speed))
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.black.opacity(0.6)))
                    .foregroundStyle(.white)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if selected {
                shape.strokeBorder(Theme.accent, lineWidth: 3)
            } else if swapping {
                shape.strokeBorder(Color.white.opacity(model.swapSource == index ? 1 : 0.7),
                                   style: StrokeStyle(lineWidth: 2, dash: model.swapSource == index ? [] : [6, 4]))
            }
        }
        .onTapGesture { handleTap(cell) }
        .gesture(manipulation, including: interactive && cell.media != nil ? .all : .subviews)
    }

    @ViewBuilder
    private func content(media: MediaItem, cell: CellState) -> some View {
        let place = CollageGeometry.placement(cell: CGRect(origin: .zero, size: frame.size),
                                              mediaSize: media.pixelSize, state: cell)
        ZStack {
            Image(uiImage: media.preview).resizable()
            if media.kind == .video, let player = model.engine.player(for: cell.id) {
                PlayerLayerView(player: player)
            }
        }
        .frame(width: place.size.width, height: place.size.height)
        .scaleEffect(x: cell.mirrored ? -1 : 1, y: 1)
        .rotationEffect(.degrees(place.angle))
        .position(place.center)
    }

    /// Rule-of-thirds grid and the current angle, shown while rotating.
    private func rotationGuides(angle: Double) -> some View {
        ZStack(alignment: .top) {
            Canvas { ctx, size in
                var path = Path()
                for k in 1...2 {
                    let x = size.width * CGFloat(k) / 3, y = size.height * CGFloat(k) / 3
                    path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
                    path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.stroke(path, with: .color(.white.opacity(0.55)), lineWidth: 1)
            }
            Text(formatAngle(angle))
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.black.opacity(0.65)))
                .foregroundStyle(.white)
                .padding(.top, 8)
        }
        .allowsHitTesting(false)
    }

    private var placeholder: some View {
        ZStack {
            Theme.placeholderFill
            Image(systemName: "plus")
                .font(.system(size: max(14, min(frame.width, frame.height) * 0.16), weight: .semibold))
                .foregroundStyle(Theme.ink)
                .padding(10)
                .background(Circle().fill(Theme.placeholderCircle))
        }
    }

    private func handleTap(_ cell: CellState) {
        guard interactive else { return }
        if let source = model.swapSource {
            model.swap(source, index)
        } else if cell.media == nil {
            onEmptyTap(index)
        } else {
            model.selectedCell = model.selectedCell == index ? nil : index
        }
    }

    private var manipulation: some Gesture {
        let drag = DragGesture(minimumDistance: 2)
            .onChanged { value in
                begin()
                if dragBase == nil { dragBase = model.doc.cells[index].offset }
                guard let base = dragBase else { return }
                model.doc.cells[index].offset = CGSize(width: base.width + value.translation.width / frame.width,
                                                       height: base.height + value.translation.height / frame.height)
            }
            .onEnded { _ in
                dragBase = nil
                settle()
            }
        let pinch = MagnifyGesture()
            .onChanged { value in
                begin()
                if zoomBase == nil { zoomBase = model.doc.cells[index].zoom }
                model.doc.cells[index].zoom = min(max((zoomBase ?? 1) * value.magnification, 1), 8)
            }
            .onEnded { _ in
                zoomBase = nil
                settle()
            }
        let twist = RotateGesture(minimumAngleDelta: .degrees(2))
            .onChanged { value in
                begin()
                if angleBase == nil {
                    angleBase = model.doc.cells[index].rotation
                    model.isTwisting = true
                }
                if model.setRotation(index, (angleBase ?? 0) + value.rotation.degrees) { Haptics.snap() }
            }
            .onEnded { _ in
                angleBase = nil
                model.isTwisting = false
                settle()
            }
        return drag.simultaneously(with: pinch).simultaneously(with: twist)
    }

    private func begin() {
        guard !editing else { return }
        editing = true
        model.checkpoint()
    }

    private func settle() {
        guard dragBase == nil, zoomBase == nil, angleBase == nil else { return }
        editing = false
        let cell = model.doc.cells[index]
        guard let media = cell.media else { return }
        let clamped = CollageGeometry.clampedOffset(cellSize: frame.size, mediaSize: media.pixelSize, state: cell)
        withAnimation(.spring(duration: 0.3)) { model.doc.cells[index].offset = clamped }
    }
}

/// Draggable handles on every border between cells.
struct DividerHandles: View {
    @Bindable var model: EditorModel
    let size: CGSize
    @State private var active: String?

    var body: some View {
        let doc = model.doc
        let pad = doc.outerPadding * min(size.width, size.height)
        let avail = CGRect(origin: .zero, size: size).insetBy(dx: pad, dy: pad)
        ZStack {
            ForEach(doc.layout.dividers()) { d in
                let area = CGRect(x: avail.minX + d.area.minX * avail.width,
                                  y: avail.minY + d.area.minY * avail.height,
                                  width: d.area.width * avail.width,
                                  height: d.area.height * avail.height)
                let horizontal = d.axis == .horizontal
                let pos = horizontal
                    ? CGPoint(x: area.minX + d.ratio * area.width, y: area.midY)
                    : CGPoint(x: area.midX, y: area.minY + d.ratio * area.height)
                Capsule()
                    .fill(Color.white)
                    .overlay(Capsule().strokeBorder(Theme.handleOutline, lineWidth: 1))
                    .frame(width: horizontal ? 7 : 34, height: horizontal ? 34 : 7)
                    .overlay(Capsule().strokeBorder(Theme.accent, lineWidth: active == d.id ? 2 : 0))
                    .shadow(color: .black.opacity(0.45), radius: 3)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .position(pos)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                            .onChanged { value in
                                if active != d.id {
                                    active = d.id
                                    model.checkpoint()
                                }
                                let r = horizontal
                                    ? (value.location.x - area.minX) / area.width
                                    : (value.location.y - area.minY) / area.height
                                model.doc.layout = model.doc.layout.settingRatio(min(max(r, 0.12), 0.88), at: d.path)
                            }
                            .onEnded { _ in active = nil }
                    )
            }
        }
        .frame(width: size.width, height: size.height)
    }
}
