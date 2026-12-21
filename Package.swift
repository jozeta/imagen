// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Imagen",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ImagenCore", resources: [.process("Resources")]),
        .executableTarget(name: "Imagen", dependencies: ["ImagenCore"]),
        .testTarget(name: "ImagenCoreTests", dependencies: ["ImagenCore"]),
    ]
)
