import AppKit
import CryptoKit
import GLTFKit2
import Metal
import SceneKit
import SwiftUI

/// Obraz GLB modelov na disku:
/// ~/Library/Application Support/GLBViewer/index.json + thumbs/<kľúč>.png (512 px) a <kľúč>_s.png (256 px)
enum ThumbnailCache {
    static let maxThumbBytes: Int64 = 300 * 1024 * 1024
    static let maxThumbTriangles = 5_000_000

    static let baseDir: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GLBViewer", isDirectory: true)
        try? FileManager.default.createDirectory(at: u.appendingPathComponent("thumbs", isDirectory: true),
                                                 withIntermediateDirectories: true)
        return u
    }()

    static var thumbsDir: URL { baseDir.appendingPathComponent("thumbs", isDirectory: true) }
    static var indexURL: URL { baseDir.appendingPathComponent("index.json") }
    static func bigURL(_ name: String) -> URL { thumbsDir.appendingPathComponent(name + ".png") }
    static func smallURL(_ name: String) -> URL { thumbsDir.appendingPathComponent(name + "_s.png") }

    /// kľúč = hash cesty + čas zmeny → zmenený súbor dostane nový náhľad
    static func key(for f: GLBFile) -> String {
        let h = SHA256.hash(data: Data(f.path.utf8)).map { String(format: "%02x", $0) }.joined().prefix(20)
        return "\(h)-\(Int(f.modified.timeIntervalSince1970))"
    }

    static func removeThumb(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: bigURL(name))
        try? FileManager.default.removeItem(at: smallURL(name))
    }

    static func removeAllThumbs() {
        try? FileManager.default.removeItem(at: thumbsDir)
        try? FileManager.default.createDirectory(at: thumbsDir, withIntermediateDirectories: true)
    }

    // MARK: - Index

    private struct IndexFile: Codable {
        var version = 1
        var entries: [GLBFile]
    }

    static func loadIndex() -> [String: GLBFile] {
        guard let data = try? Data(contentsOf: indexURL),
              let idx = try? JSONDecoder().decode(IndexFile.self, from: data) else { return [:] }
        var out: [String: GLBFile] = [:]
        for var e in idx.entries {
            // náhľad zmazaný z disku → vyrobiť znova
            if let t = e.thumb, !FileManager.default.fileExists(atPath: bigURL(t).path) { e.thumb = nil }
            out[e.path] = e
        }
        return out
    }

    static func saveIndex(_ entries: [GLBFile]) {
        let enc = JSONEncoder()
        guard let data = try? enc.encode(IndexFile(entries: entries)) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    // MARK: - Spracovanie jedného modelu (beží na pozadí)

    static func process(_ item: GLBFile) -> GLBFile {
        var f = item
        if f.stats == nil && f.error == nil {
            do { f.stats = try GLBParser.stats(url: f.url) } catch { f.error = error.localizedDescription }
        }
        if f.thumb == nil && f.thumbFailed == nil {
            if f.error != nil {
                f.thumbFailed = "Neplatný GLB súbor"
            } else if f.size > maxThumbBytes || (f.stats?.triangles ?? 0) > maxThumbTriangles {
                f.thumbFailed = "Príliš veľký model na automatický náhľad"
            } else {
                let name = key(for: f)
                do {
                    try ThumbnailRenderer.render(url: f.url, name: name)
                    f.thumb = name
                } catch {
                    f.thumbFailed = "Náhľad sa nepodarilo vytvoriť: \(error.localizedDescription)"
                }
            }
        }
        return f
    }
}

// MARK: - Offscreen render náhľadu

enum ThumbnailRenderer {
    enum RenderError: LocalizedError {
        case noScene, noDevice, encode
        var errorDescription: String? {
            switch self {
            case .noScene: return "model neobsahuje scénu"
            case .noDevice: return "Metal nie je dostupný"
            case .encode: return "nepodarilo sa uložiť PNG"
            }
        }
    }

    static let device = MTLCreateSystemDefaultDevice()

    static func render(url: URL, name: String) throws {
        try autoreleasepool {
            guard let device else { throw RenderError.noDevice }
            let asset = try GLTFAsset(url: url, options: [:])
            let source = GLTFSCNSceneSource(asset: asset)
            let maybeScene: SCNScene? = source.defaultScene
            guard let scene = maybeScene else { throw RenderError.noScene }

            scene.background.contents = NSColor.clear
            scene.lightingEnvironment.contents = NSColor(white: 0.55, alpha: 1)
            scene.lightingEnvironment.intensity = 1.2
            let cam = CameraFit.make(for: scene)

            let r = SCNRenderer(device: device, options: nil)
            r.scene = scene
            r.pointOfView = cam.node
            r.autoenablesDefaultLighting = true
            let img = r.snapshot(atTime: 0, with: CGSize(width: 512, height: 512), antialiasingMode: .multisampling4X)

            try writePNG(img, to: ThumbnailCache.bigURL(name), size: 512)
            try writePNG(img, to: ThumbnailCache.smallURL(name), size: 256)   // 112 pt v tabuľke na Retina
        }
    }

    static func writePNG(_ img: NSImage, to url: URL, size: Int) throws {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { throw RenderError.encode }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1)
        ctx.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { throw RenderError.encode }
        try data.write(to: url, options: .atomic)
    }
}

// MARK: - Zobrazenie náhľadu v UI (cache v pamäti, načítanie mimo hlavného vlákna)

final class ThumbLoader: ObservableObject {
    static let memory: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 3000
        return c
    }()

    @Published var image: NSImage?
    private var path: String?

    func load(_ p: String?) {
        guard p != path else { return }
        path = p
        image = nil
        guard let p else { return }
        if let img = Self.memory.object(forKey: p as NSString) {
            image = img
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let img = NSImage(contentsOfFile: p)
            DispatchQueue.main.async {
                if let img { Self.memory.setObject(img, forKey: p as NSString) }
                guard let self, self.path == p else { return }
                self.image = img
            }
        }
    }
}

struct ThumbView: View {
    let name: String?
    let small: Bool
    let size: CGFloat
    @StateObject private var loader = ThumbLoader()

    private var path: String? {
        name.map { (small ? ThumbnailCache.smallURL($0) : ThumbnailCache.bigURL($0)).path }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: small ? 4 : 8)
                .fill(Color.secondary.opacity(0.10))
            if let img = loader.image {
                Image(nsImage: img).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: "cube")
                    .font(.system(size: size * 0.35))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .onAppear { loader.load(path) }
        .onChange(of: path) { loader.load($0) }
    }
}
