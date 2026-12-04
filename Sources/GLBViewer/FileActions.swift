import AppKit
import SwiftUI

enum FileActions {
    /// Skopíruje súbor do schránky – vo Finderi / Blenderi / Slacku funguje Cmd+V.
    static func copyFile(_ f: GLBFile) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([f.url as NSURL])
    }

    static func copyPath(_ f: GLBFile) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(f.path, forType: .string)
    }

    static func reveal(_ f: GLBFile) {
        NSWorkspace.shared.activateFileViewerSelecting([f.url])
    }

    static var blenderURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.blenderfoundation.blender")
    }

    /// Spustí Blender s prázdnou scénou a naimportuje GLB.
    static func openInBlender(_ f: GLBFile) {
        guard let app = blenderURL else { return }
        let pathLiteral = (try? String(data: JSONEncoder().encode(f.path), encoding: .utf8)) ?? "\"\""
        let py = "import bpy; bpy.ops.wm.read_factory_settings(use_empty=True); bpy.ops.import_scene.gltf(filepath=\(pathLiteral))"
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        cfg.arguments = ["--python-expr", py]
        NSWorkspace.shared.openApplication(at: app, configuration: cfg)
    }

    @ViewBuilder
    static func menu(_ f: GLBFile) -> some View {
        Button("Kopírovať model") { copyFile(f) }
        Button("Kopírovať cestu") { copyPath(f) }
        Divider()
        Button("Zobraziť vo Finderi") { reveal(f) }
        if blenderURL != nil {
            Button("Otvoriť v Blenderi") { openInBlender(f) }
        }
    }
}
