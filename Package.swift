// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GLBViewer",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/warrenm/GLTFKit2.git", from: "0.5.0")
    ],
    targets: [
        .executableTarget(
            name: "GLBViewer",
            dependencies: [.product(name: "GLTFKit2", package: "GLTFKit2")],
            path: "Sources/GLBViewer"
        )
    ]
)
