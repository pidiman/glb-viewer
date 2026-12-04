import Foundation

struct GLBStats: Hashable, Codable {
    var triangles: Int
    var vertices: Int
    var meshes: Int
    var materials: Int
    var textures: Int
    var images: Int
    var textureBytes: Int
    var animations: Int
    var nodes: Int
    var extensions: [String]
    var generator: String?
}

struct GLBFile: Identifiable, Hashable, Codable {
    var id: String { path }
    let path: String
    let size: Int64
    let modified: Date
    var stats: GLBStats?
    var error: String?
    /// názov náhľadu v cache (bez prípony), nil = ešte nevytvorený
    var thumb: String?
    /// dôvod, prečo sa náhľad nevytvoril (príliš veľký, chyba…)
    var thumbFailed: String?

    init(path: String, size: Int64, modified: Date) {
        self.path = path
        self.size = size
        self.modified = modified
    }

    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
    var folder: String { url.deletingLastPathComponent().path }

    /// treba ešte spočítať štatistiky alebo vyrobiť náhľad
    var needsWork: Bool {
        (stats == nil && error == nil) || (thumb == nil && thumbFailed == nil)
    }

    /// rovnaký súbor ako v indexe (veľkosť + čas zmeny)
    func isSameFile(as other: GLBFile) -> Bool {
        size == other.size && abs(modified.timeIntervalSince(other.modified)) < 1
    }

    // kľúče na triedenie v tabuľke
    var triSort: Int { stats?.triangles ?? -1 }
    var texSort: Int { stats?.textures ?? -1 }
}
