import CoreGraphics
import CoreML
import CoreVideo
import Foundation
import ImagenCore

/// One of SAM's three models.
enum SAMPart: CaseIterable, Sendable {
    case encoder, prompt, decoder
}

/// A prediction of one model failed (so that model alone can fall back to the CPU).
struct SAMPredictionError: Error {
    let part: SAMPart
    let underlying: Error
}

/// The compute units each model was loaded for.
struct SAMComputeUnits: Equatable, Sendable {
    var encoder: MLComputeUnits
    var prompt: MLComputeUnits
    var decoder: MLComputeUnits

    /// All three on the Neural Engine (with the CPU): never the GPU, where the decoder fails to plan.
    static let neuralEngine = SAMComputeUnits(encoder: .cpuAndNeuralEngine, prompt: .cpuAndNeuralEngine,
                                              decoder: .cpuAndNeuralEngine)

    subscript(part: SAMPart) -> MLComputeUnits {
        get {
            switch part {
            case .encoder: return encoder
            case .prompt: return prompt
            case .decoder: return decoder
            }
        }
        set {
            switch part {
            case .encoder: encoder = newValue
            case .prompt: prompt = newValue
            case .decoder: decoder = newValue
            }
        }
    }
}

/// The compiled models (`.mlmodelc` folders).
struct SAMPackages: Sendable {
    let encoder: URL
    let prompt: URL
    let decoder: URL

    func url(_ part: SAMPart) -> URL {
        switch part {
        case .encoder: return encoder
        case .prompt: return prompt
        case .decoder: return decoder
        }
    }
}

/// One image's encoding: what the decoder needs for every click on it (~5.5 MB of Float16).
struct SAMEmbedding: @unchecked Sendable {
    let image: MLMultiArray
    let featsS0: MLMultiArray
    let featsS1: MLMultiArray
}

/// A click's answer: three 256² logit grids (row-major) and their scores.
struct SAMDecoded: Sendable {
    let logits: [[Float]]
    let scores: [Float]
}

/// SAM's three models (`CoreMLSAMModels`; fakes in tests). Used by one call at a time (`SegmentHost`'s gate).
/// A failed prediction throws `SAMPredictionError` naming the model.
protocol SAMModels: AnyObject {
    func encode(_ pixels: CVPixelBuffer) throws -> SAMEmbedding
    /// `promptPoint` is in the 1024² stretched frame (`SegmentGeometry.promptPoint`).
    func decode(_ embedding: SAMEmbedding, promptPoint: CGPoint) throws -> SAMDecoded
    /// Loads one model again for other compute units (the CPU fallback).
    func reload(_ part: SAMPart, units: MLComputeUnits) throws
}

/// Loads the three compiled models for the given compute units.
typealias SAMLoader = @Sendable (_ packages: SAMPackages, _ units: SAMComputeUnits) throws -> SAMModels

/// SAM 2.1 as Apple converted it to Core ML. Each model's inputs and outputs are checked at load against the names,
/// types and shapes this engine feeds and reads, so a different model is refused before anything runs.
final class CoreMLSAMModels: SAMModels {
    private let packages: SAMPackages
    private var encoder: MLModel
    private var prompt: MLModel
    private var decoder: MLModel

    private static let side = SegmentGeometry.logitSide
    private static let embeddingShape = [1, 256, 64, 64]
    private static let s0Shape = [1, 32, 256, 256]
    private static let s1Shape = [1, 64, 128, 128]

    init(packages: SAMPackages, units: SAMComputeUnits) throws {
        self.packages = packages
        encoder = try Self.load(.encoder, from: packages, units: units.encoder)
        prompt = try Self.load(.prompt, from: packages, units: units.prompt)
        decoder = try Self.load(.decoder, from: packages, units: units.decoder)
    }

    func reload(_ part: SAMPart, units: MLComputeUnits) throws {
        let model = try Self.load(part, from: packages, units: units)
        switch part {
        case .encoder: encoder = model
        case .prompt: prompt = model
        case .decoder: decoder = model
        }
    }

    func encode(_ pixels: CVPixelBuffer) throws -> SAMEmbedding {
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pixels)])
        let output = try Self.predict(.encoder, encoder, input)
        return SAMEmbedding(image: try Self.array(output, "image_embedding"), featsS0: try Self.array(output, "feats_s0"),
                            featsS1: try Self.array(output, "feats_s1"))
    }

    func decode(_ embedding: SAMEmbedding, promptPoint: CGPoint) throws -> SAMDecoded {
        let points = try MLMultiArray(shape: [1, 1, 2], dataType: .float16)
        let labels = try MLMultiArray(shape: [1, 1], dataType: .float16)
        points[[0, 0, 0]] = NSNumber(value: Float(promptPoint.x))
        points[[0, 0, 1]] = NSNumber(value: Float(promptPoint.y))
        labels[[0, 0]] = 1
        let prompted = try Self.predict(.prompt, prompt, try MLDictionaryFeatureProvider(dictionary: [
            "points": MLFeatureValue(multiArray: points), "labels": MLFeatureValue(multiArray: labels),
        ]))
        let decoded = try Self.predict(.decoder, decoder, try MLDictionaryFeatureProvider(dictionary: [
            "image_embedding": MLFeatureValue(multiArray: embedding.image),
            "sparse_embedding": MLFeatureValue(multiArray: try Self.array(prompted, "sparse_embeddings")),
            "dense_embedding": MLFeatureValue(multiArray: try Self.array(prompted, "dense_embeddings")),
            "feats_s0": MLFeatureValue(multiArray: embedding.featsS0),
            "feats_s1": MLFeatureValue(multiArray: embedding.featsS1),
        ]))
        let masks = try Self.array(decoded, "low_res_masks"), scores = try Self.array(decoded, "scores")
        guard masks.shape.map(\.intValue) == [1, 3, Self.side, Self.side], scores.shape.map(\.intValue) == [1, 3] else {
            throw CoreMLEngineError.unexpectedModel("decoder output shape")
        }
        let maskValues = try Self.floats(masks), scoreValues = try Self.floats(scores)
        let plane = Self.side * Self.side
        return SAMDecoded(logits: (0..<3).map { Array(maskValues[($0 * plane)..<(($0 + 1) * plane)]) },
                          scores: scoreValues)
    }

    // MARK: - Loading and checking

    private static func load(_ part: SAMPart, from packages: SAMPackages, units: MLComputeUnits) throws -> MLModel {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = units
        let model = try MLModel(contentsOf: packages.url(part), configuration: configuration)
        try check(part, model.modelDescription)
        return model
    }

    /// The spec's I/O: names, element types and fixed shapes (the prompt encoder's are flexible in N).
    static func check(_ part: SAMPart, _ description: MLModelDescription) throws {
        let inputs = description.inputDescriptionsByName, outputs = description.outputDescriptionsByName
        func array(_ features: [String: MLFeatureDescription], _ name: String, _ shape: [Int]?) throws {
            guard let constraint = features[name]?.multiArrayConstraint else {
                throw CoreMLEngineError.unexpectedModel("\(part) \(name)")
            }
            if let shape, constraint.shape.map(\.intValue) != shape {
                throw CoreMLEngineError.unexpectedModel("\(part) \(name) shape")
            }
        }
        switch part {
        case .encoder:
            guard let image = inputs["image"]?.imageConstraint, inputs.count == 1,
                  image.pixelsWide == SegmentGeometry.encoderSide, image.pixelsHigh == SegmentGeometry.encoderSide else {
                throw CoreMLEngineError.unexpectedModel("encoder image")
            }
            try array(outputs, "image_embedding", embeddingShape)
            try array(outputs, "feats_s0", s0Shape)
            try array(outputs, "feats_s1", s1Shape)
        case .prompt:
            for name in ["points", "labels"] {
                guard inputs[name]?.multiArrayConstraint?.dataType == .float16 else {
                    throw CoreMLEngineError.unexpectedModel("prompt \(name)")
                }
            }
            guard inputs.count == 2 else { throw CoreMLEngineError.unexpectedModel("prompt inputs") }
            try array(outputs, "sparse_embeddings", nil)
            try array(outputs, "dense_embeddings", embeddingShape)
        case .decoder:
            guard inputs.count == 5 else { throw CoreMLEngineError.unexpectedModel("decoder inputs") }
            try array(inputs, "image_embedding", embeddingShape)
            try array(inputs, "sparse_embedding", nil)
            try array(inputs, "dense_embedding", embeddingShape)
            try array(inputs, "feats_s0", s0Shape)
            try array(inputs, "feats_s1", s1Shape)
            try array(outputs, "low_res_masks", [1, 3, side, side])
            try array(outputs, "scores", [1, 3])
        }
    }

    private static func predict(_ part: SAMPart, _ model: MLModel, _ input: MLFeatureProvider) throws
        -> MLFeatureProvider {
        do {
            return try model.prediction(from: input)
        } catch {
            throw SAMPredictionError(part: part, underlying: error)
        }
    }

    private static func array(_ provider: MLFeatureProvider, _ name: String) throws -> MLMultiArray {
        guard let array = provider.featureValue(for: name)?.multiArrayValue else {
            throw CoreMLEngineError.unexpectedModel("no \(name)")
        }
        return array
    }

    /// Every element in logical (row-major) order, read through the array's strides (Float16, Float32 or Double).
    static func floats(_ array: MLMultiArray) throws -> [Float] {
        let shape = array.shape.map(\.intValue), strides = array.strides.map(\.intValue)
        let count = shape.reduce(1, *)
        var result = [Float](repeating: 0, count: count)
        func read<Scalar>(_ type: Scalar.Type, _ value: (Scalar) -> Float) {
            array.withUnsafeBytes { bytes in
                let values = bytes.bindMemory(to: Scalar.self)
                for index in 0..<count {
                    var rest = index, offset = 0
                    for axis in shape.indices.reversed() {
                        offset += (rest % shape[axis]) * strides[axis]
                        rest /= shape[axis]
                    }
                    result[index] = value(values[offset])
                }
            }
        }
        switch array.dataType {
        case .float16: read(Float16.self) { Float($0) }
        case .float32: read(Float.self) { $0 }
        case .double: read(Double.self) { Float($0) }
        default: throw CoreMLEngineError.unexpectedModel("output type")
        }
        return result
    }
}
