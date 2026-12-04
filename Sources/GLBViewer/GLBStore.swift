import AppKit
import Foundation

@MainActor
final class GLBStore: NSObject, ObservableObject {
    enum Source: Hashable {
        case spotlight
        case folder(String)
    }

    @Published var files: [GLBFile] = []
    @Published var isSearching = false
    @Published var source: Source = .spotlight {
        didSet { if source != oldValue { reload() } }
    }
    @Published var folders: [String] = UserDefaults.standard.stringArray(forKey: "folders") ?? [] {
        didSet { UserDefaults.standard.set(folders, forKey: "folders") }
    }

    // priebeh tvorby náhľadov
    @Published var workDone = 0
    @Published var workTotal = 0
    @Published var paused = false

    /// Spotlight tieto miesta ignoruje (systém, cache, knižnice, balíčky appiek)
    static let excludedFragments = [
        "/Library/", "/System/", "/private/", "/Applications/", ".app/",
        "/node_modules/", "/.Trash/", "/.build/", "/opt/homebrew/", "/DerivedData/",
    ]

    static func isExcluded(_ path: String) -> Bool {
        if path.contains("/Library/Mobile Documents/") {      // iCloud Drive nechaj
            return path.contains("/.") || path.contains("/node_modules/")
        }
        return path.contains("/.") || excludedFragments.contains { path.contains($0) }
    }

    /// obraz modelov z minulého behu (cesta → záznam)
    private var index: [String: GLBFile] = [:]
    private var query: NSMetadataQuery?
    private var scanTask: Task<Void, Never>?
    private var workTask: Task<Void, Never>?
    private var saveScheduled = false

    override init() {
        super.init()
        index = ThumbnailCache.loadIndex()
        // okamžitý štart z uloženého obrazu, Spotlight beží na pozadí
        files = index.values.filter { !Self.isExcluded($0.path) }
        reload()
    }

    // MARK: - Zdroje

    func reload() {
        stopSearch()
        isSearching = true
        switch source {
        case .spotlight:
            startSpotlight()
        case .folder(let path):
            files = index.values.filter { $0.path.hasPrefix(path) }
            startScan(folder: path)
        }
    }

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Pridať"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if !folders.contains(url.path) { folders.append(url.path) }
        source = .folder(url.path)
    }

    func removeFolder(_ path: String) {
        folders.removeAll { $0 == path }
        if source == .folder(path) { source = .spotlight }
    }

    /// zmaže všetky náhľady a vyrobí ich znova
    func rebuildThumbnails() {
        workTask?.cancel()
        ThumbnailCache.removeAllThumbs()
        ThumbLoader.memory.removeAllObjects()
        for k in index.keys {
            index[k]?.thumb = nil
            index[k]?.thumbFailed = nil
        }
        files = files.map { f in
            var f = f
            f.thumb = nil
            f.thumbFailed = nil
            return f
        }
        scheduleSave()
        startWork()
    }

    func revealCache() {
        NSWorkspace.shared.activateFileViewerSelecting([ThumbnailCache.indexURL])
    }

    private func stopSearch() {
        if let q = query {
            q.stop()
            NotificationCenter.default.removeObserver(self, name: nil, object: q)
        }
        query = nil
        scanTask?.cancel()
    }

    // MARK: - Spotlight

    private func startSpotlight() {
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "%K LIKE[c] %@", NSMetadataItemFSNameKey, "*.glb")
        q.searchScopes = [NSMetadataQueryLocalComputerScope]
        q.notificationBatchingInterval = 3
        NotificationCenter.default.addObserver(self, selector: #selector(queryChanged(_:)),
                                               name: .NSMetadataQueryDidFinishGathering, object: q)
        NotificationCenter.default.addObserver(self, selector: #selector(queryChanged(_:)),
                                               name: .NSMetadataQueryDidUpdate, object: q)
        query = q
        q.start()
    }

    @objc private func queryChanged(_ note: Notification) {
        guard let q = query, note.object as? NSMetadataQuery === q else { return }
        q.disableUpdates()
        var list: [GLBFile] = []
        for case let item as NSMetadataItem in q.results {
            guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                  !Self.isExcluded(path) else { continue }
            let size = (item.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value ?? 0
            let mod = item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date ?? .distantPast
            list.append(GLBFile(path: path, size: size, modified: mod))
        }
        q.enableUpdates()
        merge(found: list, scope: nil)
        isSearching = false
    }

    // MARK: - Ručný sken priečinka (externé disky, NAS, neindexované miesta)

    private func startScan(folder: String) {
        scanTask = Task { [weak self] in
            let list = await Task.detached(priority: .userInitiated) { GLBStore.scan(folder: folder) }.value
            guard let self, !Task.isCancelled else { return }
            self.merge(found: list, scope: folder)
            self.isSearching = false
        }
    }

    nonisolated static func scan(folder: String) -> [GLBFile] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: folder),
                                                     includingPropertiesForKeys: keys,
                                                     options: [.skipsPackageDescendants]) else { return [] }
        var out: [GLBFile] = []
        for case let u as URL in e {
            if Task.isCancelled { break }
            guard u.pathExtension.lowercased() == "glb" else { continue }
            let v = try? u.resourceValues(forKeys: Set(keys))
            guard v?.isRegularFile == true else { continue }
            out.append(GLBFile(path: u.path,
                               size: Int64(v?.fileSize ?? 0),
                               modified: v?.contentModificationDate ?? .distantPast))
        }
        return out
    }

    // MARK: - Porovnanie s obrazom z minulého behu

    /// scope: nil = celý Mac, inak priečinok (mazanie zmiznutých záznamov len v ňom)
    private func merge(found: [GLBFile], scope: String?) {
        var result: [GLBFile] = []
        result.reserveCapacity(found.count)
        for f in found {
            if let cached = index[f.path], cached.isSameFile(as: f) {
                result.append(cached)                              // nezmenený → uložený náhľad
            } else {
                ThumbnailCache.removeThumb(index[f.path]?.thumb)   // nový alebo zmenený
                index[f.path] = f
                result.append(f)
            }
        }

        // modely, ktoré už neexistujú → preč z indexu aj s náhľadom
        let foundSet = Set(found.map(\.path))
        for path in Array(index.keys) where !foundSet.contains(path) {
            if let scope, !path.hasPrefix(scope) { continue }
            if !FileManager.default.fileExists(atPath: path) {
                ThumbnailCache.removeThumb(index[path]?.thumb)
                index[path] = nil
            }
        }

        files = result
        scheduleSave()
        startWork()
    }

    // MARK: - Štatistiky + náhľady na pozadí (po jednom)

    func isPaused() -> Bool { paused }

    private func startWork() {
        workTask?.cancel()
        let todo = files.filter(\.needsWork)
        workDone = 0
        workTotal = todo.count
        guard !todo.isEmpty else { return }

        workTask = Task.detached(priority: .utility) { [weak self] in
            var buffer: [GLBFile] = []
            var last = Date()
            for item in todo {
                if Task.isCancelled { return }
                while await self?.isPaused() == true {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    if Task.isCancelled { return }
                }
                buffer.append(ThumbnailCache.process(item))
                if buffer.count >= 20 || Date().timeIntervalSince(last) > 0.7 {
                    let b = buffer
                    buffer.removeAll()
                    last = Date()
                    await self?.apply(b, finished: false)
                }
            }
            let b = buffer
            await self?.apply(b, finished: true)
        }
    }

    private func apply(_ results: [GLBFile], finished: Bool) {
        if !results.isEmpty {
            var updated = files
            let pos = Dictionary(updated.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { a, _ in a })
            for r in results {
                index[r.path] = r
                if let i = pos[r.path] { updated[i] = r }
            }
            files = updated
            workDone += results.count
            scheduleSave()
        }
        if finished {
            workDone = 0
            workTotal = 0
        }
    }

    // MARK: - Uloženie indexu (max. raz za 2 s)

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.saveScheduled = false
            let entries = Array(self.index.values)
            DispatchQueue.global(qos: .utility).async { ThumbnailCache.saveIndex(entries) }
        }
    }
}
