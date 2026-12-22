// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Imagen",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/VincentGourbin/flux-2-swift-mlx", exact: "3.2.0"),
    ],
    targets: [
        .target(name: "ImagenCore", resources: [.process("Resources")]),
        .target(
            name: "ImagenEngineMLX",
            dependencies: [
                "ImagenCore",
                .product(name: "Flux2Core", package: "flux-2-swift-mlx"),
                .product(name: "Flux2Chains", package: "flux-2-swift-mlx"),
                .product(name: "FluxTextEncoders", package: "flux-2-swift-mlx"),
            ]
        ),
        // The only code that imports Core ML: the upscaler.
        .target(name: "ImagenEngineCoreML", dependencies: ["ImagenCore"]),
        .executableTarget(name: "Imagen", dependencies: ["ImagenCore", "ImagenEngineMLX", "ImagenEngineCoreML"]),
        .testTarget(name: "ImagenCoreTests", dependencies: ["ImagenCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "ImagenEngineMLXTests", dependencies: ["ImagenEngineMLX", "ImagenEngineCoreML", "ImagenCore"]),
        .testTarget(name: "ImagenEngineCoreMLTests", dependencies: ["ImagenEngineCoreML", "ImagenCore"]),
    ],
    swiftLanguageModes: [.v5]
)
