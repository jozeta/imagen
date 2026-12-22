// swift-tools-version: 6.0
// The core of xocialize/z-image-swift (MIT) at f7c22ed92ac4e35dab0f9c110812f2dfa981150f, vendored for imagen:
// `Sources/ZImage` unchanged. The only change is this manifest: macOS 15 instead of 26 (the core uses no newer API),
// the one `ZImage` library, and only the dependencies the core imports. See README.md.
import PackageDescription

let package = Package(
    name: "ZImage",
    platforms: [.macOS(.v15)],
    products: [.library(name: "ZImage", targets: ["ZImage"])],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift.git", from: "0.30.0"),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm.git", from: "3.31.3"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.1.6"),
        .package(url: "https://github.com/xocialize/mlx-exact-conv-swift", exact: "0.1.2"),
    ],
    targets: [
        .target(
            name: "ZImage",
            dependencies: [
                .product(name: "MLXExactConv", package: "mlx-exact-conv-swift"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXNN", package: "mlx-swift"),
                .product(name: "MLXFast", package: "mlx-swift"),
                .product(name: "MLXRandom", package: "mlx-swift"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ],
            path: "Sources/ZImage"
        ),
    ]
)
