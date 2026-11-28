import SwiftUI
import PhotosUI

struct HomeView: View {
    @State private var editor: EditorModel?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPicker = false
    @State private var filter: PHPickerFilter = .any(of: [.images, .videos])
    @State private var format = AspectFormat.all[0]
    @State private var countFilter = 0

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                startCards
                formatStrip
                templates
            }
            .padding(.vertical, 16)
        }
        .scrollIndicators(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .photosPicker(isPresented: $showPicker, selection: $pickerItems, maxSelectionCount: LayoutCatalog.maxCells,
                      selectionBehavior: .ordered, matching: filter, preferredItemEncoding: .current)
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            let model = EditorModel(template: LayoutCatalog.best(for: items.count), format: format)
            model.pendingItems = items
            pickerItems = []
            editor = model
        }
        .fullScreenCover(item: $editor) { model in
            EditorView(model: model)
        }
        #if DEBUG
        .task {
            guard DemoContent.isDemo, editor == nil, let model = await DemoContent.makeModel() else { return }
            editor = model
            if DemoContent.isSelfTest { await DemoContent.runSelfTest(doc: model.doc) }
        }
        #endif
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tessera")
                .font(.system(size: 40, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.gradient)
            Text("Photo & video collages")
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
    }

    private var startCards: some View {
        VStack(spacing: 12) {
            Button {
                filter = .any(of: [.images, .videos])
                showPicker = true
            } label: {
                HStack(spacing: 16) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 30, weight: .semibold))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("New Collage").font(.title3.bold())
                        Text("Mix photos and videos, up to 12").font(.subheadline).opacity(0.85)
                    }
                    Spacer()
                    Image(systemName: "arrow.right.circle.fill").font(.title)
                }
                .foregroundStyle(.white)
                .padding(20)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.gradient))
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                smallCard(title: "Photos", subtitle: "Still collage", icon: "photo.on.rectangle.angled") {
                    filter = .images
                    showPicker = true
                }
                smallCard(title: "Videos", subtitle: "Playing grid", icon: "play.rectangle.on.rectangle.fill") {
                    filter = .videos
                    showPicker = true
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func smallCard(title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Theme.gradient)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.raised))
        }
        .buttonStyle(.plain)
    }

    private var formatStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Format").font(.title3.bold()).padding(.horizontal, 20)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(AspectFormat.all) { f in
                        let selected = f == format
                        Button { format = f } label: {
                            VStack(spacing: 6) {
                                let box = fitSize(ratio: f.ratio, in: CGSize(width: 34, height: 34))
                                RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(selected ? Theme.accent : Color.white.opacity(0.6), lineWidth: 2)
                                    .frame(width: box.width, height: box.height)
                                    .frame(width: 38, height: 38)
                                Text(f.id).font(.caption.bold())
                                Text(f.name).font(.caption2).foregroundStyle(.secondary)
                            }
                            .frame(width: 68, height: 92)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(selected ? Theme.accent.opacity(0.18) : Theme.raised))
                            .foregroundStyle(selected ? Theme.accent : Color.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var templates: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Templates").font(.title3.bold()).padding(.horizontal, 20)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    Chip(title: "All", selected: countFilter == 0) { countFilter = 0 }
                    ForEach(1...LayoutCatalog.maxCells, id: \.self) { n in
                        Chip(title: "\(n)", selected: countFilter == n) { countFilter = n }
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)

            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(countFilter == 0 ? Array(1...LayoutCatalog.maxCells) : [countFilter], id: \.self) { n in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(n == 1 ? "1 cell" : "\(n) cells")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(LayoutCatalog.templates(for: n)) { t in
                                TemplateThumb(layout: t.root, ratio: format.ratio)
                                    .aspectRatio(1, contentMode: .fit)
                                    .onTapGesture { editor = EditorModel(template: t, format: format) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }
}
