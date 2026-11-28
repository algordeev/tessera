import SwiftUI

struct LayoutPanel: View {
    @Bindable var model: EditorModel
    @State private var count = 0

    var body: some View {
        let current = count == 0 ? model.doc.cellCount : count
        let signature = LayoutCatalog.signature(model.doc.layout)
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(1...LayoutCatalog.maxCells, id: \.self) { n in
                        Chip(title: "\(n)", selected: n == current) { count = n }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)

            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(LayoutCatalog.templates(for: current)) { t in
                        TemplateThumb(layout: t.root, ratio: model.doc.format.ratio, selected: t.id == signature)
                            .frame(width: 66, height: 66)
                            .onTapGesture { withAnimation(.spring(duration: 0.35)) { model.applyLayout(t) } }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .frame(height: 68)

            Text("Drag the white handles on the canvas to resize cells")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
        }
        .padding(.top, 12)
    }
}

struct RatioPanel: View {
    @Bindable var model: EditorModel

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(AspectFormat.all) { f in
                    let selected = f == model.doc.format
                    Button { model.setFormat(f) } label: {
                        VStack(spacing: 6) {
                            let box = fitSize(ratio: f.ratio, in: CGSize(width: 36, height: 36))
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(selected ? Theme.accent : Color.white.opacity(0.65), lineWidth: 2)
                                .frame(width: box.width, height: box.height)
                                .frame(width: 40, height: 40)
                            Text(f.id).font(.caption.bold())
                            Text(f.name).font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(width: 72, height: 100)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(selected ? Theme.accent.opacity(0.18) : Theme.raised))
                        .foregroundStyle(selected ? Theme.accent : Color.white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity)
        }
        .scrollIndicators(.hidden)
    }
}

struct BorderPanel: View {
    @Bindable var model: EditorModel

    var body: some View {
        VStack(spacing: 14) {
            LabeledSlider(title: "Spacing", value: $model.doc.innerSpacing, range: 0...0.06) { model.checkpoint() }
            LabeledSlider(title: "Padding", value: $model.doc.outerPadding, range: 0...0.08) { model.checkpoint() }
            LabeledSlider(title: "Corners", value: $model.doc.cornerRadius, range: 0...0.12) { model.checkpoint() }
        }
        .padding(.horizontal, 20)
        .frame(maxHeight: .infinity)
    }
}

struct ColorPanel: View {
    @Bindable var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Background & border color").font(.subheadline.weight(.semibold)).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ColorPicker("", selection: Binding(get: { model.doc.background.color },
                                                       set: { model.doc.background = RGBAColor($0) }),
                                supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 40, height: 40)
                    ForEach(RGBAColor.presets, id: \.self) { c in
                        Circle()
                            .fill(c.color)
                            .frame(width: 40, height: 40)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                            .overlay(Circle().strokeBorder(Theme.accent, lineWidth: model.doc.background == c ? 3 : 0).padding(-4))
                            .onTapGesture {
                                model.checkpoint()
                                model.doc.background = c
                            }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxHeight: .infinity)
    }
}

struct CellToolbar: View {
    @Bindable var model: EditorModel
    let index: Int
    var onReplace: () -> Void
    var onTimeline: () -> Void

    var body: some View {
        let cell = model.doc.cells[index]
        VStack(spacing: 14) {
            HStack {
                Label(cell.isVideo ? "Video \(index + 1)" : "Photo \(index + 1)",
                      systemImage: cell.isVideo ? "video.fill" : "photo.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Done") { model.selectedCell = nil }
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    ToolButton(title: "Replace", icon: "photo.badge.plus", action: onReplace)
                    ToolButton(title: cell.fit ? "Fill" : "Fit",
                               icon: cell.fit ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") {
                        model.toggleFit(index)
                    }
                    ToolButton(title: "Rotate", icon: "rotate.right") { model.cellTool = .rotate }
                    if cell.isVideo {
                        ToolButton(title: "Speed", icon: "gauge.with.dots.needle.67percent") { model.cellTool = .speed }
                    }
                    ToolButton(title: "Mirror", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                               active: cell.mirrored) { model.mirror(index) }
                    ToolButton(title: "Swap", icon: "arrow.triangle.swap") {
                        model.swapSource = index
                        model.selectedCell = nil
                    }
                    if cell.isVideo {
                        ToolButton(title: cell.muted ? "Unmute" : "Mute",
                                   icon: cell.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                   active: cell.muted) { model.toggleMute(index) }
                        ToolButton(title: "Loop", icon: "repeat") { model.repeatToFill(index) }
                        ToolButton(title: "Trim", icon: "timeline.selection", action: onTimeline)
                    }
                    ToolButton(title: "Reset", icon: "arrow.counterclockwise") { model.resetTransform(index) }
                    ToolButton(title: "Remove", icon: "trash", role: .destructive) { model.clear(index) }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)

            if cell.isVideo {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { model.doc.cells[index].volume },
                                          set: { model.doc.cells[index].volume = $0 }),
                           in: 0...1) { editing in if editing { model.checkpoint() } }
                    Text("\(Int(cell.volume * 100))%").font(.caption.monospacedDigit()).frame(width: 40)
                }
                .padding(.horizontal, 16)
                .disabled(cell.muted)
                .opacity(cell.muted ? 0.4 : 1)
            } else {
                Text("Drag to move · Pinch to zoom")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 12)
    }
}
