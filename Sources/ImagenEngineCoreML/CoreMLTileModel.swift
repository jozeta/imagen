import CoreML
import Foundation
import ImagenCore

/// Why a Core ML model (the upscaler or the segmenter) couldn't run.
public enum CoreMLEngineError: EngineFailure, Equatable {
    /// The model's files aren't installed under their verified stamps.
    case modelMissing(variantID: String)
    /// The model's inputs or outputs aren't the ones this engine feeds and reads.
    case unexpectedModel(String)
    /// The segmenter's input image couldn't be drawn.
    case encoderInput

    public var isModelMissing: Bool {
        if case .modelMissing = self { return true }
        return false
    }
}

/// Real-ESRGAN x4plus as Core ML compiled it: `input` Float16 1 × 3 × 256 × 256 in, `output` 1 × 3 × 1024 × 1024 out,
/// RGB in 0…1. Checked at load, so a different model is refused before any tile runs.
final class CoreMLTileModel: TileModel {
    let tileSide = 256
    let scale = 4
    private let model: MLModel

    static let inputName = "input"
    static let outputName = "output"

    init(compiledURL: URL, computeUnits: MLComputeUnits) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        model = try MLModel(contentsOf: compiledURL, configuration: configuration)
        let inputs = model.modelDescription.inputDescriptionsByName
        let outputs = model.modelDescription.outputDescriptionsByName
        guard let input = inputs[Self.inputName]?.multiArrayConstraint, inputs.count == 1,
              input.dataType == .float16, input.shape.map(\.intValue) == [1, 3, tileSide, tileSide] else {
            throw CoreMLEngineError.unexpectedModel("input")
        }
        let side = tileSide * scale
        guard let output = outputs[Self.outputName]?.multiArrayConstraint,
              output.shape.map(\.intValue) == [1, 3, side, side] else {
            throw CoreMLEngineError.unexpectedModel("output")
        }
    }

    func upscale(_ planar: [Float]) throws -> [Float] {
        let input = try MLMultiArray(shape: [1, 3, NSNumber(value: tileSide), NSNumber(value: tileSide)],
                                     dataType: .float16)
        try Self.fill(input, with: planar, side: tileSide)
        let features = try MLDictionaryFeatureProvider(dictionary: [Self.inputName: MLFeatureValue(multiArray: input)])
        let result = try model.prediction(from: features)
        guard let output = result.featureValue(for: Self.outputName)?.multiArrayValue else {
            throw CoreMLEngineError.unexpectedModel("no output")
        }
        return try Self.planar(from: output, side: tileSide * scale)
    }

    /// Writes planar RGB (channel by channel, rows top to bottom) into a Float16 1 × 3 × side × side array through its
    /// strides.
    static func fill(_ array: MLMultiArray, with planar: [Float], side: Int) throws {
        try check(array, side: side, role: "input")
        guard array.dataType == .float16, planar.count == 3 * side * side else {
            throw CoreMLEngineError.unexpectedModel("input type")
        }
        array.withUnsafeMutableBytes { bytes, strides in
            let values = bytes.bindMemory(to: Float16.self)
            for channel in 0..<3 {
                for row in 0..<side {
                    let into = channel * strides[1] + row * strides[2], from = (channel * side + row) * side
                    for col in 0..<side { values[into + col * strides[3]] = Float16(planar[from + col]) }
                }
            }
        }
    }

    /// Reads a 1 × 3 × side × side array (Float16, Float32 or Double) through its strides as planar RGB, clamped to
    /// 0…1 (NaN as 0).
    static func planar(from array: MLMultiArray, side: Int) throws -> [Float] {
        try check(array, side: side, role: "output")
        var result = [Float](repeating: 0, count: 3 * side * side)
        func read<Scalar>(_ type: Scalar.Type, _ value: (Scalar) -> Float) {
            array.withUnsafeBytes { bytes in
                let values = bytes.bindMemory(to: Scalar.self)
                let strides = array.strides.map(\.intValue)
                for channel in 0..<3 {
                    for row in 0..<side {
                        let from = channel * strides[1] + row * strides[2], into = (channel * side + row) * side
                        for col in 0..<side {
                            let number = value(values[from + col * strides[3]])
                            result[into + col] = number.isNaN ? 0 : min(max(number, 0), 1)
                        }
                    }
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

    private static func check(_ array: MLMultiArray, side: Int, role: String) throws {
        let shape = array.shape.map(\.intValue)
        guard shape == [1, 3, side, side] else {
            throw CoreMLEngineError.unexpectedModel("\(role) shape \(shape)")
        }
    }
}
