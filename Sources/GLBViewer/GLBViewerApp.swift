import AppKit
import ServiceManagement
import SwiftUI

@main
struct GLBViewerApp: App {
    @StateObject private var store = GLBStore()

    init() {
        // aby okno dostalo fokus aj pri `swift run` (bez .app bundlu)
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        // WindowGroup: okno sa otvorí pri štarte aj po kliknutí na ikonu v Docku
        WindowGroup("GLB Viewer", id: "main") {
            ContentView(store: store)
                .frame(minWidth: 1050, minHeight: 620)
        }
        .commands { CommandGroup(replacing: .newItem) {} }   // bez ⌘N (iba jedno okno)

        // ikona v pravom hornom menu (menu bar)
        MenuBarExtra("GLB Viewer", systemImage: "cube.transparent") {
            MenuBarContent(store: store)
        }
    }
}

struct MenuBarContent: View {
    @ObservedObject var store: GLBStore
    @Environment(\.openWindow) private var openWindow

    private var recent: [GLBFile] {
        Array(store.files.sorted { $0.modified > $1.modified }.prefix(8))
    }

    var body: some View {
        Button("Otvoriť GLB Viewer") {
            NSApp.activate(ignoringOtherApps: true)
            // existujúce okno dopredu, inak otvor nové
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true }) {
                if w.isMiniaturized { w.deminiaturize(nil) }
                w.makeKeyAndOrderFront(nil)
            } else {
                openWindow(id: "main")
            }
        }
        .keyboardShortcut("o")

        Divider()

        Section("Naposledy zmenené (klik = kopírovať model)") {
            if recent.isEmpty {
                Text(store.isSearching ? "Hľadám…" : "Žiadne .glb súbory")
            }
            ForEach(recent) { f in
                Button {
                    FileActions.copyFile(f)
                } label: {
                    if let s = f.stats {
                        Text("\(f.name)  ·  \(s.triangles.formatted()) tri")
                    } else {
                        Text(f.name)
                    }
                }
            }
        }

        Divider()

        Text(store.isSearching ? "Hľadám…" : "\(store.files.count) súborov")
        Button("Obnoviť index") { store.reload() }
            .keyboardShortcut("r")
        Toggle("Spúšťať pri prihlásení", isOn: Binding(
            get: { SMAppService.mainApp.status == .enabled },
            set: { on in
                if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            }
        ))

        Divider()

        Button("Ukončiť") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
