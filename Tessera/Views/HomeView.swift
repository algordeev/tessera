import SwiftUI
import PhotosUI

struct HomeView: View {
    @State private var editor: EditorModel?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPicker = false
    @State private var filter: PHPickerFilter = .any(of: [.images, .videos])
    @State private var format = AspectFormat.all[0]
    @State private var showMoreLayouts = false
    @State private var expandedCounts: Set<Int> = []
    @State private var renaming: ProjectSummary?
    @State private var renameText = ""
    @State private var deleting: ProjectSummary?
    /// "" follows the iPhone setting; "light" or "dark" once the user taps the toggle.
    @AppStorage(AppAppearance.storageKey) private var appearance = ""
    @Environment(\.colorScheme) private var colorScheme

    private var store: ProjectStore { ProjectStore.shared }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    @State private var scroll = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                startCards
                if !store.projects.isEmpty { projectsSection }
                formatStrip
                templates
            }
            .padding(.vertical, 16)
        }
        .scrollIndicators(.hidden)
        .scrollPosition($scroll)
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
        .alert("Rename Project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let p = renaming { store.rename(p.id, to: renameText) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Project", role: .destructive) {
                if let p = deleting { store.delete(p.id) }
            }
        } message: {
            Text("This can't be undone. Your originals in Photos aren't affected.")
        }
        #if DEBUG
        .task {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-morelayouts") { showMoreLayouts = true; expandedCounts = [3] }
            if args.contains("-scrolltemplates") {
                try? await Task.sleep(for: .milliseconds(300))
                scroll.scrollTo(edge: .bottom)
            }
        }
        .task {
            if let scene = Screenshots.scene, editor == nil {
                guard let ids = await Screenshots.prepare() else { return }
                guard scene != .home else { await Screenshots.markReady(); return }
                Screenshots.pending = scene
                if let file = ProjectStore.shared.load(scene == .ratio ? ids.story : ids.hero) {
                    editor = EditorModel(project: file)
                }
                return
            }
            if DemoContent.isPersistTest { await DemoContent.runPersistenceTest(); return }
            if DemoContent.isFeatureTest { await DemoContent.runFeatureTest(); return }
            guard DemoContent.isDemo, editor == nil, let model = await DemoContent.makeModel() else { return }
            editor = model
            if DemoContent.isSelfTest { await DemoContent.runSelfTest(doc: model.doc) }
        }
        #endif
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tessera")
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.gradient)
                Text("Photo & video collages")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            // Switches straight between light and dark; the choice is remembered.
            Button {
                appearance = colorScheme == .dark ? "light" : "dark"
            } label: {
                Image(systemName: colorScheme == .dark ? "sun.max" : "moon")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Theme.card))
                    .shadow(color: Theme.cardShadow, radius: 8, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(colorScheme == .dark ? "Switch to light mode" : "Switch to dark mode")
            .padding(.top, 4)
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
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
            .shadow(color: Theme.cardShadow, radius: 10, y: 3)
        }
        .buttonStyle(.plain)
    }

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("My Projects").font(.title3.bold())
                Spacer()
                Text("\(store.projects.count)").font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(store.projects) { project in
                        Button { open(project) } label: { ProjectCard(project: project) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    renameText = project.name
                                    renaming = project
                                } label: { Label("Rename", systemImage: "pencil") }
                                Button { store.duplicate(project.id) } label: {
                                    Label("Duplicate", systemImage: "plus.square.on.square")
                                }
                                Button(role: .destructive) { deleting = project } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func open(_ project: ProjectSummary) {
        guard let file = store.load(project.id) else { return }
        editor = EditorModel(project: file)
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
                                    .strokeBorder(selected ? Theme.accent : Theme.inkFaint, lineWidth: 2)
                                    .frame(width: box.width, height: box.height)
                                    .frame(width: 38, height: 38)
                                Text(f.id).font(.caption.bold())
                                Text(f.name).font(.caption2).foregroundStyle(.secondary)
                            }
                            .frame(width: 68, height: 92)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(selected ? Theme.accent.opacity(0.14) : Theme.card))
                            .shadow(color: Theme.cardShadow, radius: 4, y: 1)
                            .foregroundStyle(selected ? Theme.accent : Theme.ink)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
        }
    }

    /// Counts shown as rows straight away; the rest sit behind "More layouts".
    /// A single-photo layout isn't listed here, but the editor and New Collage still support it.
    private static let mainCounts = Array(2...6)
    private static let moreCounts = Array(7...LayoutCatalog.maxCells)

    private var templates: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Templates").font(.title3.bold()).padding(.horizontal, 20)

            ForEach(Self.mainCounts, id: \.self) { n in templateSection(n) }

            if showMoreLayouts {
                ForEach(Self.moreCounts, id: \.self) { n in templateSection(n) }
            }

            Button {
                withAnimation(.spring(duration: 0.35)) { showMoreLayouts.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(showMoreLayouts ? "Fewer layouts" : "More layouts · 7–12 photos")
                    Image(systemName: showMoreLayouts ? "chevron.up" : "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                .shadow(color: Theme.cardShadow, radius: 4, y: 1)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }
    }

    /// One row per photo count; "See all" expands it into a grid in place.
    private func templateSection(_ n: Int) -> some View {
        let expanded = expandedCounts.contains(n)
        let list = LayoutCatalog.templates(for: n)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(n) photos").font(.subheadline.weight(.semibold))
                Spacer()
                Button(expanded ? "Show less" : "See all") {
                    withAnimation(.spring(duration: 0.35)) {
                        if expanded { expandedCounts.remove(n) } else { expandedCounts.insert(n) }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 20)

            if expanded {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(list) { t in templateTile(t) }
                }
                .padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(list) { t in templateTile(t).frame(width: 76, height: 76) }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func templateTile(_ t: LayoutTemplate) -> some View {
        TemplateThumb(layout: t.root, ratio: format.ratio, background: Theme.card)
            .shadow(color: Theme.cardShadow, radius: 4, y: 1)
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
            .onTapGesture { editor = EditorModel(template: t, format: format) }
            .accessibilityLabel("\(t.count)-photo layout")
            .accessibilityAddTraits(.isButton)
    }
}

struct ProjectCard: View {
    let project: ProjectSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card)
                    .shadow(color: Theme.cardShadow, radius: 10, y: 3)
                if let thumb = project.thumbnail {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(10)
                } else {
                    Image(systemName: "square.grid.2x2").font(.title).foregroundStyle(.secondary)
                }
            }
            .frame(width: 140, height: 140)
            .overlay(alignment: .bottomTrailing) {
                if project.duration > 0 {
                    Label(formatTime(project.duration, tenths: false), systemImage: "play.fill")
                        .font(.caption2.bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.65)))
                        .foregroundStyle(.white)
                        .padding(8)
                }
            }
            Text(project.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(project.updatedAt.formatted(.relative(presentation: .named)))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(width: 140, alignment: .leading)
    }
}
