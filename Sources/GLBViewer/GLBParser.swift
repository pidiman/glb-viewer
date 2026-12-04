import Foundation

enum GLBParseError: LocalizedError {
    case notGLB, truncated, badJSON

    var errorDescription: String? {
        switch self {
        case .notGLB: return "Nie je platný GLB súbor"
        case .truncated: return "Súbor je skrátený alebo poškodený"
        case .badJSON: return "Neplatný glTF JSON chunk"
        }
    }
}

/// Číta iba hlavičku + JSON chunk (pár KB), binárne dáta sa nenačítavajú.
enum GLBParser {
    static func readJSON(url: URL) throws -> [String: Any] {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }

        guard let header = try fh.read(upToCount: 20), header.count == 20 else { throw GLBParseError.truncated }
        let magic = header.u32(0)       // "glTF"
        let chunkLen = header.u32(12)
        let chunkType = header.u32(16)  // "JSON"
        guard magic == 0x4654_6C67 else { throw GLBParseError.notGLB }
        guard chunkType == 0x4E4F_534A, chunkLen > 0, chunkLen < 256 * 1024 * 1024 else { throw GLBParseError.badJSON }

        guard let data = try fh.read(upToCount: Int(chunkLen)), data.count == Int(chunkLen) else { throw GLBParseError.truncated }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw GLBParseError.badJSON }
        return obj
    }

    static func stats(url: URL) throws -> GLBStats {
        let j = try readJSON(url: url)
        let accessors = j["accessors"] as? [[String: Any]] ?? []
        let meshes = j["meshes"] as? [[String: Any]] ?? []
        let nodes = j["nodes"] as? [[String: Any]] ?? []
        let images = j["images"] as? [[String: Any]] ?? []
        let bufferViews = j["bufferViews"] as? [[String: Any]] ?? []

        func count(_ idx: Int) -> Int? {
            guard idx >= 0, idx < accessors.count else { return nil }
            return accessors[idx]["count"] as? Int
        }

        // instancing: ten istý mesh môže byť použitý vo viacerých uzloch
        var meshUses = [Int](repeating: 0, count: meshes.count)
        for n in nodes {
            if let m = n["mesh"] as? Int, m >= 0, m < meshUses.count { meshUses[m] += 1 }
        }

        var tris = 0, verts = 0
        for (i, mesh) in meshes.enumerated() {
            let uses = max(meshUses[i], 1)
            for p in mesh["primitives"] as? [[String: Any]] ?? [] {
                let mode = p["mode"] as? Int ?? 4
                let attrs = p["attributes"] as? [String: Any] ?? [:]
                let posCount = (attrs["POSITION"] as? Int).flatMap(count) ?? 0
                let idxCount = (p["indices"] as? Int).flatMap(count) ?? posCount
                let t: Int
                switch mode {
                case 4: t = idxCount / 3                 // TRIANGLES
                case 5, 6: t = max(idxCount - 2, 0)      // STRIP / FAN
                default: t = 0                           // body, čiary
                }
                tris += t * uses
                verts += posCount * uses
            }
        }

        var texBytes = 0
        for img in images {
            if let bv = img["bufferView"] as? Int, bv >= 0, bv < bufferViews.count,
               let len = bufferViews[bv]["byteLength"] as? Int {
                texBytes += len
            }
        }

        return GLBStats(
            triangles: tris,
            vertices: verts,
            meshes: meshes.count,
            materials: (j["materials"] as? [Any])?.count ?? 0,
            textures: (j["textures"] as? [Any])?.count ?? 0,
            images: images.count,
            textureBytes: texBytes,
            animations: (j["animations"] as? [Any])?.count ?? 0,
            nodes: nodes.count,
            extensions: j["extensionsUsed"] as? [String] ?? [],
            generator: (j["asset"] as? [String: Any])?["generator"] as? String
        )
    }
}

private extension Data {
    func u32(_ offset: Int) -> UInt32 {
        withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }
}
