import SwiftUI

struct ExportView: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss

    @State private var options: [ExportOption] = []
    @State private var selected = 0
    @State private var photoFormat: PhotoFormat = .heic
    @State private var fps = 30
    @State private var state: ExportState = .idle

    enum ExportState: Equatable {
        case idle
        case working(Double?)
        case done
        case failed(String)
    }

    private var isVideo: Bool { model.doc.hasTimedMedia }
    private var isWorking: Bool { if case .working = state { return true } else { return false } }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                summary

                VStack(alignment: .leading, spacing: 10) {
                    Text("RESOLUTION").font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(options.indices, id: \.self) { i in
                        Button { selected = i } label: {
                            HStack {
                                Image(systemName: selected == i ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(selected == i ? Theme.accent : Color.secondary)
                                Text(options[i].title).font(.body.weight(.semibold))
                                if i == 0 {
                                    Text("Best").font(.caption2.bold())
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Capsule().fill(Theme.accent.opacity(0.25)))
                                        .foregroundStyle(Theme.accent)
                                }
                                Spacer()
                                Text("\(Int(options[i].size.width)) × \(Int(options[i].size.height))")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.raised))
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(isVideo ? "FRAME RATE" : "FORMAT").font(.caption.bold()).foregroundStyle(.secondary)
                    if isVideo {
                        Picker("Frame rate", selection: $fps) {
                            ForEach([24, 30, 60], id: \.self) { Text("\($0) fps").tag($0) }
                        }
                        .pickerStyle(.segmented)
                    } else {
                        Picker("Format", selection: $photoFormat) {
                            ForEach(PhotoFormat.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Spacer()
                actionArea
            }
            .padding(20)
            .disabled(isWorking)
            .navigationTitle("Save to Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(isWorking)
                }
            }
        }
        .presentationBackground(Theme.panel)
        .interactiveDismissDisabled(isWorking)
        .onAppear {
            options = Exporter.options(for: model.doc)
            fps = Exporter.suggestedFPS(model.doc)
        }
    }

    private var summary: some View {
        HStack(spacing: 14) {
            Image(systemName: isVideo ? "film" : "photo")
                .font(.title2)
                .frame(width: 52, height: 52)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.gradient))
            VStack(alignment: .leading, spacing: 3) {
                Text(isVideo ? "Video collage" : "Photo collage").font(.headline)
                Text(isVideo
                     ? "\(formatTime(model.doc.duration)) · \(model.doc.format.id) · HEVC"
                     : "\(model.doc.format.id) · \(photoFormat.title)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var actionArea: some View {
        switch state {
        case .idle, .failed:
            VStack(spacing: 10) {
                if case let .failed(message) = state {
                    Text(message).font(.footnote).foregroundStyle(.red)
                }
                Button { Task { await run() } } label: {
                    Text("Save to Photos")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.gradient))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(options.isEmpty)
            }
        case let .working(progress):
            VStack(spacing: 10) {
                if let progress {
                    ProgressView(value: progress).tint(Theme.accent)
                    Text("Rendering… \(Int(progress * 100))%").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                    Text("Rendering…").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        case .done:
            VStack(spacing: 12) {
                Label("Saved to Photos", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.musicTint)
                Button("Done") { dismiss() }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Theme.raised))
                    .buttonStyle(.plain)
            }
        }
    }

    private func run() async {
        guard selected < options.count else { return }
        let size = options[selected].size
        let doc = model.doc
        model.engine.pause()
        state = .working(isVideo ? 0 : nil)
        do {
            guard await Exporter.requestAccess() else { throw ExportError.noPhotoAccess }
            if isVideo {
                let url = try await Exporter.exportVideo(doc: doc, size: size, fps: fps) { p in
                    Task { @MainActor in state = .working(p) }
                }
                try await Exporter.saveVideo(url)
            } else {
                let format = photoFormat
                let data = try await Task.detached(priority: .userInitiated) {
                    try await Exporter.renderPhoto(doc: doc, size: size, format: format)
                }.value
                try await Exporter.savePhoto(data)
            }
            state = .done
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
