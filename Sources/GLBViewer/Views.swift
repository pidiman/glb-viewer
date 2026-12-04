import Combine
import SwiftUI

// MARK: - Stav UI (ObservableObject namiesto @State – funguje aj s Command Line Tools)

@MainActor
final class ContentState: ObservableObject {
    @Published var selection: GLBFile.ID?
    @Published var sortOrder = [KeyPathComparator(\GLBFile.name)]
    @Published var search = ""
    @Published var onlyHeavy = false
    @Published var onlyTextured = false
    @Published var gridMode = UserDefaults.standard.bool(forKey: "gridMode") {
        didSet { UserDefaults.standard.set(gridMode, forKey: "gridMode") }
    }
    /// predpočítané riadky – filtrovanie/triedenie iba pri zmene dát alebo filtra, nie pri kliknutí
    @Published var rows: [GLBFile] = []

    init(store: GLBStore) {
        let filters = Publishers.CombineLatest4($search.removeDuplicates(), $onlyHeavy, $onlyTextured, $sortOrder)
        Publishers.CombineLatest(store.$files, filters)
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .receive(on: DispatchQueue.global(qos: .userInitiated))
            .map(ContentState.filterRows)
            .receive(on: DispatchQueue.main)
            .assign(to: &$rows)
    }

    /// beží na pozadí – preto nonisolated
    nonisolated static func filterRows(
        _ input: ([GLBFile], (String, Bool, Bool, [KeyPathComparator<GLBFile>]))
    ) -> [GLBFile] {
        let (files, (search, heavy, textured, sort)) = input
        return files.filter { file in
            (search.isEmpty || file.path.localizedCaseInsensitiveContains(search))
                && (!heavy || (file.stats?.triangles ?? 0) > 100_000)
                && (!textured || (file.stats?.textures ?? 0) > 0)
        }
        .sorted(using: sort)
    }
}

final class DetailState: ObservableObject {
    @Published var show3D = false
    @Published var wireframe = false
    @Published var previewStatus: String?
    @Published var progress: Double?

    func reset() {
        show3D = false
        wireframe = false
        previewStatus = nil
        progress = nil
    }
}

enum PreviewLimits {
    static let heavyBytes: Int64 = 150 * 1024 * 1024
    static let heavyTriangles = 3_000_000

    static func isHeavy(_ f: GLBFile) -> Bool {
        f.size > heavyBytes || (f.stats?.triangles ?? 0) > heavyTriangles
    }
}

// MARK: - Hlavné okno

struct ContentView: View {
    @ObservedObject var store: GLBStore
    @StateObject private var ui: ContentState

    init(store: GLBStore) {
        _store = ObservedObject(wrappedValue: store)
        _ui = StateObject(wrappedValue: ContentState(store: store))
    }

    private var selected: GLBFile? {
        guard let id = ui.selection else { return nil }
        return store.files.first { $0.id == id }
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store, onlyHeavy: $ui.onlyHeavy, onlyTextured: $ui.onlyTextured)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } content: {
            Group {
                if ui.gridMode {
                    FileGridView(files: ui.rows, selection: $ui.selection)
                } else {
                    FileTableView(files: ui.rows, selection: $ui.selection, sortOrder: $ui.sortOrder)
                }
            }
            .navigationSplitViewColumnWidth(min: 460, ideal: 600)
        } detail: {
            if let f = selected {
                DetailView(file: f)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "cube.transparent").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text("Vyber model v zozname").foregroundStyle(.secondary)
                }
            }
        }
        .searchable(text: $ui.search, placement: .toolbar, prompt: "Hľadať názov alebo cestu")
        .navigationTitle("GLB Viewer")
        .navigationSubtitle("\(ui.rows.count) súborov")
        .toolbar {
            ToolbarItemGroup {
                if store.workTotal > 0 {
                    ThumbProgressView(store: store)
                } else if store.isSearching {
                    ProgressView().controlSize(.small)
                }

                Button { store.reload() } label: {
                    Label("Obnoviť", systemImage: "arrow.clockwise")
                }
                .labelStyle(.titleAndIcon)
                .keyboardShortcut("r", modifiers: .command)
                .help("Znova vyhľadať modely (⌘R) – nové dostanú náhľad, zmazané zmiznú")
                .disabled(store.isSearching)

                Picker("Zobrazenie", selection: $ui.gridMode) {
                    Image(systemName: "list.bullet").tag(false)
                    Image(systemName: "square.grid.2x2").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Zoznam / mriežka")

                Menu {
                    Button("Znova vytvoriť všetky náhľady") { store.rebuildThumbnails() }
                    Divider()
                    Button("Zobraziť priečinok s náhľadmi") { store.revealCache() }
                } label: {
                    Label("Viac", systemImage: "ellipsis.circle")
                }
            }
        }
    }
}

/// „Náhľady 124 / 860“ + pauza
struct ThumbProgressView: View {
    @ObservedObject var store: GLBStore

    var body: some View {
        HStack(spacing: 6) {
            ProgressView(value: Double(store.workDone), total: Double(max(store.workTotal, 1)))
                .frame(width: 110)
            Text("Náhľady \(store.workDone) / \(store.workTotal)")
                .font(.caption).monospacedDigit()
                .foregroundStyle(.secondary)
            Button { store.paused.toggle() } label: {
                Image(systemName: store.paused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(.borderless)
            .help(store.paused ? "Pokračovať v tvorbe náhľadov" : "Pozastaviť tvorbu náhľadov")
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @ObservedObject var store: GLBStore
    @Binding var onlyHeavy: Bool
    @Binding var onlyTextured: Bool

    var body: some View {
        List {
            Section("Zdroje") {
                sourceRow(.spotlight, title: "Celý Mac", icon: "desktopcomputer")
                ForEach(store.folders, id: \.self) { p in
                    sourceRow(.folder(p), title: URL(fileURLWithPath: p).lastPathComponent, icon: "folder")
                        .help(p)
                        .contextMenu { Button("Odobrať") { store.removeFolder(p) } }
                }
                Button { store.addFolder() } label: {
                    Label("Pridať priečinok…", systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            Section("Filtre") {
                Toggle("Viac ako 100k trojuholníkov", isOn: $onlyHeavy)
                Toggle("Iba s textúrami", isOn: $onlyTextured)
            }
        }
        .listStyle(.sidebar)
    }

    private func sourceRow(_ src: GLBStore.Source, title: String, icon: String) -> some View {
        Button { store.source = src } label: {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .background(store.source == src ? Color.accentColor.opacity(0.2) : .clear,
                    in: RoundedRectangle(cornerRadius: 5))
    }
}

// MARK: - Tabuľka súborov

struct FileTableView: View {
    let files: [GLBFile]
    @Binding var selection: GLBFile.ID?
    @Binding var sortOrder: [KeyPathComparator<GLBFile>]

    var body: some View {
        Table(of: GLBFile.self, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("", value: \.name) { f in
                ThumbView(name: f.thumb, small: true, size: 112)
            }
            .width(120)
            TableColumn("Názov", value: \.name) { f in
                Text(f.name).help(f.path)
            }
            TableColumn("Trojuholníky", value: \.triSort) { f in
                Text(f.stats.map { $0.triangles.formatted() } ?? "–").monospacedDigit()
            }
            .width(min: 80, ideal: 95)
            TableColumn("Tex", value: \.texSort) { f in
                Text(f.stats.map { "\($0.textures)" } ?? "–").monospacedDigit()
            }
            .width(40)
            TableColumn("Veľkosť", value: \.size) { f in
                Text(ByteCountFormatter.string(fromByteCount: f.size, countStyle: .file)).monospacedDigit()
            }
            .width(min: 60, ideal: 75)
            TableColumn("Zmenené", value: \.modified) { f in
                Text(f.modified, format: .dateTime.day().month().year())
            }
            .width(min: 70, ideal: 85)
            TableColumn("Priečinok", value: \.folder) { f in
                Text(f.folder).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
        } rows: {
            ForEach(files) { f in TableRow(f) }
        }
        .contextMenu(forSelectionType: GLBFile.ID.self) { ids in
            if let id = ids.first, let f = files.first(where: { $0.id == id }) {
                FileActions.menu(f)
            }
        }
        .onCopyCommand {
            guard let f = files.first(where: { $0.id == selection }) else { return [] }
            return [NSItemProvider(object: f.url as NSURL)]
        }
    }
}

// MARK: - Mriežka náhľadov

struct FileGridView: View {
    let files: [GLBFile]
    @Binding var selection: GLBFile.ID?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 12)], spacing: 12) {
                ForEach(files) { f in
                    VStack(spacing: 4) {
                        ThumbView(name: f.thumb, small: false, size: 128)
                        Text(f.name)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(f.stats.map { "\($0.triangles.formatted()) tri" } ?? " ")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity)
                    .background(selection == f.id ? Color.accentColor.opacity(0.25) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                    .onTapGesture { selection = f.id }
                    .contextMenu { FileActions.menu(f) }
                    .help(f.path)
                }
            }
            .padding(12)
        }
        .onCopyCommand {
            guard let f = files.first(where: { $0.id == selection }) else { return [] }
            return [NSItemProvider(object: f.url as NSURL)]
        }
    }
}

// MARK: - Detail

struct DetailView: View {
    let file: GLBFile
    @StateObject private var ui = DetailState()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                previewArea
                    .frame(height: 320)
                    .frame(maxWidth: .infinity)
                    .background(Color(nsColor: .underPageBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 8) {
                    Text(file.name).font(.title3.weight(.semibold))
                    if let p = ui.progress {
                        ProgressView(value: p).progressViewStyle(.circular).controlSize(.small)
                        Text("\(Int(p * 100)) %").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }

                if let s = file.stats {
                    StatsGrid(s: s)
                } else if let e = file.error {
                    Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else {
                    ProgressView().controlSize(.small)
                }

                Text(file.path)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                HStack {
                    Button { FileActions.copyFile(file) } label: {
                        Label("Kopírovať model", systemImage: "doc.on.doc")
                    }
                    .keyboardShortcut("c", modifiers: [.command, .shift])

                    Button { FileActions.copyPath(file) } label: { Image(systemName: "link") }
                        .help("Kopírovať cestu")
                    Button { FileActions.reveal(file) } label: { Image(systemName: "folder") }
                        .help("Zobraziť vo Finderi")
                    if FileActions.blenderURL != nil {
                        Button { FileActions.openInBlender(file) } label: { Image(systemName: "cube.box") }
                            .help("Otvoriť v Blenderi")
                    }
                }
            }
            .padding()
        }
        .onChange(of: file.id) { _ in ui.reset() }
    }

    @ViewBuilder
    private var previewArea: some View {
        if ui.show3D {
            // reálny 3D model – načíta sa až po stlačení tlačidla
            ModelPreview(url: file.url, wireframe: ui.wireframe, enabled: true,
                         status: $ui.previewStatus, progress: $ui.progress)
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 6) {
                        Toggle(isOn: $ui.wireframe) { Image(systemName: "square.grid.3x3") }
                            .toggleStyle(.button)
                            .help("Wireframe")
                        Button { ui.reset() } label: { Image(systemName: "xmark") }
                            .help("Zavrieť 3D a vrátiť náhľad")
                    }
                    .padding(8)
                }
                .overlay {
                    if let p = ui.progress {
                        LoadingOverlay(message: ui.previewStatus ?? "Načítavam…", progress: p)
                    } else if let msg = ui.previewStatus {
                        VStack {
                            Spacer()
                            Text(msg).font(.caption).padding(6)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                                .padding(8)
                        }
                    }
                }
        } else {
            // statický náhľad z cache – okamžite, bez záťaže
            ZStack {
                if file.thumb != nil {
                    ThumbView(name: file.thumb, small: false, size: 260)
                } else if let why = file.thumbFailed {
                    VStack(spacing: 6) {
                        Image(systemName: "photo.badge.exclamationmark").font(.title)
                        Text(why).font(.caption).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.secondary)
                    .padding()
                } else {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Náhľad sa pripravuje…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                VStack(spacing: 4) {
                    Button { ui.show3D = true } label: {
                        Label("Načítať 3D model", systemImage: "rotate.3d")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    if PreviewLimits.isHeavy(file) {
                        Text("Veľký model (\(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))) – načítanie môže chvíľu trvať")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
            }
        }
    }
}

struct StatsGrid: View {
    let s: GLBStats

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                cell("Trojuholníky", s.triangles.formatted())
                cell("Vrcholy", s.vertices.formatted())
                cell("Textúry", "\(s.textures) · \(ByteCountFormatter.string(fromByteCount: Int64(s.textureBytes), countStyle: .file))")
                cell("Materiály", "\(s.materials)")
                cell("Meshe / uzly", "\(s.meshes) / \(s.nodes)")
                cell("Animácie", "\(s.animations)")
            }
            if !s.extensions.isEmpty {
                Text("Rozšírenia: " + s.extensions.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let g = s.generator {
                Text("Generátor: \(g)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func cell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.body.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - Progress overlay 3D náhľadu

struct LoadingOverlay: View {
    let message: String
    let progress: Double

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 10) {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                Text(message).font(.callout)
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(width: 220)
                    .animation(.easeOut(duration: 0.25), value: progress)
                Text("\(Int(progress * 100)) %")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .transition(.opacity)
    }
}
