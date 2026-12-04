import AppKit
import GLTFKit2
import SceneKit
import SwiftUI

struct ModelPreview: NSViewRepresentable {
    let url: URL
    let wireframe: Bool
    /// false = veľký model, náhľad sa nenačíta automaticky
    let enabled: Bool
    @Binding var status: String?
    /// 0…1 = priebeh načítania, nil = nenačítava sa
    @Binding var progress: Double?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let v = SCNView()
        v.allowsCameraControl = true
        v.autoenablesDefaultLighting = true
        v.antialiasingMode = .multisampling2X
        v.rendersContinuously = false          // kreslí iba pri zmene/otáčaní
        v.preferredFramesPerSecond = 60
        v.backgroundColor = .underPageBackgroundColor
        return v
    }

    func updateNSView(_ v: SCNView, context: Context) {
        v.debugOptions = wireframe ? [.renderAsWireframe] : []
        let report: Report = { msg, value in
            DispatchQueue.main.async {
                status = msg
                progress = value
            }
        }
        if enabled {
            context.coordinator.load(url: url, into: v, report: report)
        } else {
            context.coordinator.clear(v)
            report(nil, nil)
        }
    }

    /// (správa, priebeh 0…1 alebo nil)
    typealias Report = (String?, Double?) -> Void

    static func dismantleNSView(_ v: SCNView, coordinator: Coordinator) {
        coordinator.clear(v)
    }

    final class Coordinator {
        private var currentURL: URL?
        private var token = UUID()
        private var pending: DispatchWorkItem?

        func clear(_ view: SCNView) {
            pending?.cancel()
            token = UUID()
            currentURL = nil
            view.scene = nil
        }

        func load(url: URL, into view: SCNView, report: @escaping Report) {
            guard url != currentURL else { return }
            currentURL = url
            let t = UUID()
            token = t
            pending?.cancel()
            view.scene = nil   // uvoľní predošlý model z pamäte

            // hlásenia iba z aktuálneho načítania (staré sa ignorujú)
            let gated: Report = { [weak self] msg, value in
                DispatchQueue.main.async {
                    guard let self, self.token == t else { return }
                    report(msg, value)
                }
            }
            report("Pripravujem…", 0.02)

            // debounce – pri rýchlom preklikávaní sa nenačítava každý model
            let work = DispatchWorkItem { [weak self, weak view] in
                guard let self, let view, self.token == t else { return }
                self.startLoad(url: url, token: t, view: view, report: gated)
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }

        private func startLoad(url: URL, token t: UUID, view: SCNView, report: @escaping Report) {
            report("Čítam súbor…", 0.05)
            GLTFAsset.load(with: url, options: [:]) { [weak self] loadProgress, assetStatus, maybeAsset, maybeError, _ in
                let p = Double(min(max(loadProgress, 0), 1))
                switch assetStatus {
                case .parsing:    report("Čítam súbor…", 0.05 + 0.35 * p); return
                case .validating: report("Overujem glTF…", 0.45); return
                case .processing: report("Spracúvam dáta…", 0.5 + 0.1 * p); return
                default: break
                }
                guard assetStatus == .complete || maybeError != nil else { return }

                // stavba SceneKit scény mimo hlavného vlákna
                DispatchQueue.global(qos: .userInitiated).async {
                    guard let self, self.isCurrent(t) else { return }
                    guard let asset = maybeAsset else {
                        report("Náhľad zlyhal: \(maybeError?.localizedDescription ?? "neznáma chyba")", nil)
                        return
                    }
                    report("Staviam 3D scénu…", 0.65)
                    let source = GLTFSCNSceneSource(asset: asset)
                    let maybeScene: SCNScene? = source.defaultScene
                    guard let scene = maybeScene else {
                        report("Model neobsahuje scénu", nil)
                        return
                    }
                    scene.lightingEnvironment.contents = NSColor(white: 0.55, alpha: 1)
                    scene.lightingEnvironment.intensity = 1.2
                    let cam = Self.makeCamera(for: scene)

                    DispatchQueue.main.async {
                        guard self.isCurrent(t) else { return }
                        report("Nahrávam textúry do GPU…", 0.85)
                        // nahratie textúr/geometrie do GPU na pozadí
                        view.prepare([scene]) { _ in
                            DispatchQueue.main.async {
                                guard self.isCurrent(t) else { return }
                                view.scene = scene
                                view.pointOfView = cam.node
                                view.defaultCameraController.target = cam.target
                                report(nil, nil)
                            }
                        }
                    }
                }
            }
        }

        private func isCurrent(_ t: UUID) -> Bool {
            if Thread.isMainThread { return token == t }
            return DispatchQueue.main.sync { token == t }
        }

        static func makeCamera(for scene: SCNScene) -> (node: SCNNode, target: SCNVector3) {
            CameraFit.make(for: scene)
        }
    }
}

/// Kamera mimo modelu podľa bounding boxu (autofit) – použité v náhľade aj pri tvorbe miniatúr.
enum CameraFit {
        static func make(for scene: SCNScene) -> (node: SCNNode, target: SCNVector3) {
            let (minV, maxV) = scene.rootNode.boundingBox
            let center = SCNVector3((minV.x + maxV.x) / 2, (minV.y + maxV.y) / 2, (minV.z + maxV.z) / 2)
            var r = max(maxV.x - minV.x, maxV.y - minV.y, maxV.z - minV.z)
            if !(r > 0) || !r.isFinite { r = 1 }

            let cam = SCNCamera()
            cam.automaticallyAdjustsZRange = true
            let node = SCNNode()
            node.camera = cam
            node.position = SCNVector3(center.x + r * 0.9, center.y + r * 0.6, center.z + r * 1.3)
            node.look(at: center)
            scene.rootNode.addChildNode(node)
            return (node, center)
        }
}
