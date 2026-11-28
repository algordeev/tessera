import SwiftUI

/// A multi-track timeline with a fixed centre playhead. Scroll to scrub, pinch to zoom,
/// tap a clip to select it, drag its white handles to trim or its body to move it.
struct TimelinePanel: View {
    @Bindable var model: EditorModel
    var onAddMusic: () -> Void

    @State private var pps: CGFloat = 50          // points per second
    @State private var pinchBase: CGFloat?
    @State private var position = ScrollPosition(edge: .leading)
    @State private var userScrolling = false

    static let rowHeight: CGFloat = 46

    private var engine: PlaybackEngine { model.engine }

    private struct VideoRow: Identifiable {
        let index: Int
        let cell: CellState
        var id: UUID { cell.id }
    }

    private var videoRows: [VideoRow] {
        model.doc.activeCells.enumerated()
            .filter { $0.element.isVideo }
            .map { VideoRow(index: $0.offset, cell: $0.element) }
    }

    var body: some View {
        VStack(spacing: 8) {
            header
            if model.doc.hasTimedMedia {
                timeline
            } else {
                emptyState
            }
            toolsRow
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
        .onChange(of: engine.currentTime) { _, t in
            guard !userScrolling else { return }
            position.scrollTo(x: CGFloat(t) * pps)
        }
        .onChange(of: pps) { _, p in position.scrollTo(x: CGFloat(engine.currentTime) * p) }
        .onAppear {
            position.scrollTo(x: CGFloat(engine.currentTime) * pps)
            if let music = model.doc.music { model.thumbnails.requestWaveform(music) }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 16) {
            Button { engine.togglePlay() } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.raised))
            }
            Text("\(formatTime(engine.currentTime)) / \(formatTime(engine.duration))")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            iconButton("scissors", "Split", enabled: model.canSplit) { model.splitAtPlayhead() }
            iconButton("trash", "Delete", enabled: model.selectedClip != nil) { model.deleteSelectedClip() }
            iconButton(model.doc.music == nil ? "music.note" : "music.note.list", "Music", enabled: true, action: onAddMusic)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
    }

    private func iconButton(_ icon: String, _ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(title).font(.system(size: 9, weight: .semibold))
            }
            .frame(minWidth: 40)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    // MARK: Tracks

    private var timeline: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2
            ZStack(alignment: .topLeading) {
                ScrollView(.vertical) {
                    ScrollView(.horizontal) {
                        tracks.padding(.horizontal, half)
                    }
                    .scrollIndicators(.hidden)
                    .scrollPosition($position)
                    .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { _, x in
                        guard userScrolling else { return }
                        engine.scrub(to: Double(max(0, x) / pps))
                    }
                    .onScrollPhaseChange { _, phase in
                        let active = phase == .tracking || phase == .interacting || phase == .decelerating
                        if active, !userScrolling, engine.isPlaying { engine.pause() }
                        if !active, userScrolling { engine.seek(to: engine.currentTime) }
                        userScrolling = active
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)

                // Playhead
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2, height: geo.size.height)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .offset(x: half - 1)
                    .allowsHitTesting(false)
                Circle()
                    .fill(Color.white)
                    .frame(width: 10, height: 10)
                    .offset(x: half - 5, y: -3)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxHeight: .infinity)
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if pinchBase == nil { pinchBase = pps }
                    pps = min(max((pinchBase ?? pps) * value.magnification, 8), 400)
                }
                .onEnded { _ in pinchBase = nil }
        )
    }

    private var tracks: some View {
        let duration = max(model.doc.duration, 1)
        let width = CGFloat(duration) * pps
        return VStack(alignment: .leading, spacing: 6) {
            RulerView(duration: duration, pps: pps)
                .frame(width: width, height: 16)
            ForEach(videoRows) { row in
                TrackRow(model: model, owner: .cell(row.cell.id), clips: row.cell.clips, tint: Theme.videoTint,
                         media: row.cell.media, waveform: nil, badge: "\(row.index + 1)", pps: pps)
                    .frame(width: width, height: Self.rowHeight, alignment: .leading)
            }
            if let music = model.doc.music {
                TrackRow(model: model, owner: .music, clips: music.clips, tint: Theme.musicTint,
                         media: nil, waveform: model.thumbnails.waveforms[music.id], badge: "♪ " + music.title, pps: pps)
                    .frame(width: width, height: Self.rowHeight, alignment: .leading)
            } else {
                Button(action: onAddMusic) {
                    Label("Add music", systemImage: "plus")
                        .font(.caption.bold())
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.musicTint, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
                        .foregroundStyle(Theme.musicTint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture { model.selectedClip = nil }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack").font(.title).foregroundStyle(.secondary)
            Text("Add a video to a cell, or add music, to edit timing.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: onAddMusic) { Label("Add music", systemImage: "music.note") }
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
    }

    // MARK: Selected clip tools

    @ViewBuilder
    private var toolsRow: some View {
        if let ref = model.selectedClip, let clip = model.clip(ref) {
            VStack(spacing: 10) {
                Picker("Clip tool", selection: $model.timelineShowsSpeed) {
                    Text("Volume").tag(false)
                    Text("Speed").tag(true)
                }
                .pickerStyle(.segmented)

                if model.timelineShowsSpeed {
                    SpeedControls(speed: clip.speed,
                                  sourceLength: clip.sourceDuration,
                                  keepPitch: Binding(get: { model.doc.keepPitch },
                                                     set: { model.checkpoint(); model.doc.keepPitch = $0 }),
                                  onBegin: { model.checkpoint() },
                                  onChange: { model.setSpeed($0, for: ref) })
                } else {
                    volumeRow(ref)
                        .frame(height: 30)
                }
            }
            .padding(.horizontal, 16)
            .foregroundStyle(.white)
        } else {
            Text(model.doc.hasTimedMedia ? "Tap a clip to trim, split, move or change its speed · Pinch to zoom" : " ")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(height: 30)
                .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func volumeRow(_ ref: ClipRef) -> some View {
        switch ref.owner {
        case .cell(let id):
            if let i = model.doc.cells.firstIndex(where: { $0.id == id }) {
                HStack(spacing: 10) {
                    Button { model.toggleMute(i) } label: {
                        Image(systemName: model.doc.cells[i].muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: 28)
                    }
                    Slider(value: Binding(get: { model.doc.cells[i].volume },
                                          set: { model.doc.cells[i].volume = $0 }),
                           in: 0...1) { editing in if editing { model.checkpoint() } }
                        .disabled(model.doc.cells[i].muted)
                    Text("\(Int(model.doc.cells[i].volume * 100))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 38)
                }
            }
        case .music:
            if let music = model.doc.music {
                HStack(spacing: 10) {
                    Image(systemName: "music.note").frame(width: 20)
                    Slider(value: Binding(get: { model.doc.music?.volume ?? 1 },
                                          set: { model.doc.music?.volume = $0 }),
                           in: 0...1) { editing in if editing { model.checkpoint() } }
                    fadeMenu("In", value: music.fadeIn) { v in model.checkpoint(); model.doc.music?.fadeIn = v }
                    fadeMenu("Out", value: music.fadeOut) { v in model.checkpoint(); model.doc.music?.fadeOut = v }
                }
            }
        }
    }

    private func fadeMenu(_ title: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        Menu {
            ForEach([0.0, 0.5, 1, 2, 3, 5], id: \.self) { v in
                Button(v == 0 ? "Off" : "\(v.formatted())s") { set(v) }
            }
        } label: {
            Text("Fade \(title) \(value == 0 ? "off" : "\(value.formatted())s")")
                .font(.caption.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Capsule().fill(Theme.raised))
        }
    }
}

struct TrackRow: View {
    @Bindable var model: EditorModel
    let owner: ClipOwner
    let clips: [Clip]
    let tint: Color
    let media: MediaItem?
    let waveform: [Float]?
    let badge: String
    let pps: CGFloat

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04))
            ForEach(clips) { clip in
                ClipBlock(model: model, ref: ClipRef(owner: owner, clipID: clip.id), clip: clip, tint: tint,
                          media: media, waveform: waveform, badge: badge, pps: pps, height: TimelinePanel.rowHeight)
                    .offset(x: CGFloat(clip.timelineStart) * pps)
            }
        }
    }
}

struct ClipBlock: View {
    @Bindable var model: EditorModel
    let ref: ClipRef
    let clip: Clip
    let tint: Color
    let media: MediaItem?
    let waveform: [Float]?
    let badge: String
    let pps: CGFloat
    let height: CGFloat

    @State private var base: Clip?

    private var selected: Bool { model.selectedClip == ref }

    var body: some View {
        let w = max(CGFloat(clip.duration) * pps, 4)
        ZStack(alignment: .leading) {
            fill(width: w)
                .frame(width: w, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Text(abs(clip.speed - 1) > 0.001 ? badge + " · " + formatSpeed(clip.speed) : badge)
                        .font(.system(size: 9, weight: .bold))
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.black.opacity(0.6)))
                        .padding(3)
                        .frame(maxWidth: w, alignment: .leading)
                        .clipped()
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(selected ? Color.white : tint.opacity(0.8), lineWidth: selected ? 2.5 : 1)
                }
                .contentShape(Rectangle())
                .onTapGesture { model.selectedClip = selected ? nil : ref }
                .highPriorityGesture(moveGesture, including: selected ? .all : .subviews)

            if selected {
                handle(leading: true).offset(x: -13)
                handle(leading: false).offset(x: w - 1)
            }
        }
        .frame(width: w, height: height, alignment: .leading)
    }

    @ViewBuilder
    private func fill(width w: CGFloat) -> some View {
        if let media, media.kind == .video {
            let thumbWidth = height * 0.8
            let count = min(max(Int((w / thumbWidth).rounded(.up)), 1), 300)
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { k in
                    let t = clip.sourceStart + Double((CGFloat(k) + 0.5) * thumbWidth / pps) * clip.speed
                    Image(uiImage: model.thumbnails.image(for: media, at: t) ?? media.preview)
                        .resizable()
                        .scaledToFill()
                        .frame(width: thumbWidth, height: height)
                        .clipped()
                }
            }
            .frame(width: w, alignment: .leading)
            .clipped()
        } else {
            Canvas { ctx, size in
                guard let waveform, !waveform.isEmpty else { return }
                var x: CGFloat = 1
                while x < size.width {
                    let t = clip.sourceStart + Double(x / pps) * clip.speed
                    let i = min(max(Int(t * ThumbnailStore.waveRate), 0), waveform.count - 1)
                    let h = max(2, CGFloat(waveform[i]) * (size.height - 10))
                    ctx.fill(Path(roundedRect: CGRect(x: x, y: (size.height - h) / 2 + 3, width: 2, height: h), cornerRadius: 1),
                             with: .color(.white.opacity(0.85)))
                    x += 3
                }
            }
            .background(tint.opacity(0.45))
        }
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                if base == nil {
                    base = clip
                    model.checkpoint()
                }
                if let base { model.move(ref, base: base, by: Double(value.translation.width / pps)) }
            }
            .onEnded { _ in base = nil }
    }

    private func handle(leading: Bool) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(Color.white)
            .frame(width: 14, height: height)
            .overlay(
                Image(systemName: leading ? "chevron.compact.left" : "chevron.compact.right")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(.black)
            )
            .contentShape(Rectangle().inset(by: -8))
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        if base == nil {
                            base = clip
                            model.checkpoint()
                        }
                        guard let base else { return }
                        let dt = Double(value.translation.width / pps)
                        if leading {
                            model.trimStart(ref, base: base, by: dt)
                        } else {
                            model.trimEnd(ref, base: base, by: dt)
                        }
                    }
                    .onEnded { _ in base = nil }
            )
    }
}

struct RulerView: View {
    let duration: Double
    let pps: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let steps: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120]
            let major = steps.first { $0 * Double(pps) >= 64 } ?? 120
            let minor = major / 4
            var i = 0
            while Double(i) * minor <= duration + 0.0001 {
                let t = Double(i) * minor
                let x = CGFloat(t) * pps
                let isMajor = i % 4 == 0
                ctx.fill(Path(CGRect(x: x, y: isMajor ? 8 : 11, width: 1, height: isMajor ? 8 : 5)),
                         with: .color(.white.opacity(isMajor ? 0.6 : 0.3)))
                if isMajor {
                    ctx.draw(Text(formatTime(t, tenths: major < 1)).font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.6)),
                             at: CGPoint(x: x + 3, y: 4), anchor: .leading)
                }
                i += 1
            }
        }
    }
}
