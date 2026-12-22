// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Imagen",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/VincentGourbin/flux-2-swift-mlx", exact: "3.2.0"),
        // The Z-Image core (adult styles), vendored with its platform lowered to macOS 15: Vendor/ZImage/README.md.
        .package(path: "Vendor/ZImage"),
        // Already resolved through the Z-Image core; named here for the engine's tokenizer and MLX memory calls.
        .package(url: "https://github.com/ml-explore/mlx-swift", from: "0.30.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.1.6"),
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
        // The only code that imports the Z-Image core.
        .target(name: "ImagenEngineZImage", dependencies: [
            "ImagenCore",
            .product(name: "ZImage", package: "ZImage"),
            .product(name: "MLX", package: "mlx-swift"),
            .product(name: "Tokenizers", package: "swift-transformers"),
        ]),
        // The only code that imports Core ML: the upscaler.
        .target(name: "ImagenEngineCoreML", dependencies: ["ImagenCore"]),
        .executableTarget(name: "Imagen", dependencies: ["ImagenCore", "ImagenEngineMLX", "ImagenEngineCoreML",
                                                                "ImagenEngineZImage"]),
        .testTarget(name: "ImagenCoreTests", dependencies: ["ImagenCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "ImagenEngineMLXTests", dependencies: ["ImagenEngineMLX", "ImagenEngineCoreML", "ImagenCore"]),
        .testTarget(name: "ImagenEngineZImageTests", dependencies: ["ImagenEngineZImage", "ImagenCore"]),
        .testTarget(name: "ImagenEngineCoreMLTests", dependencies: ["ImagenEngineCoreML", "ImagenCore"]),
    ],
    swiftLanguageModes: [.v5]
)
