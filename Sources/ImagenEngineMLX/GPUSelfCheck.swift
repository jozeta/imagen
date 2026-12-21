import Foundation
import MLX

/// Checks, without a model, that MLX can run on this Mac's GPU: it adds two small arrays there, which loads MLX's
/// Metal shader library. A packaged app that can't find its `mlx-swift_Cmlx.bundle` fails here (MLX stops the
/// process) instead of at the first image. Used by the hidden `--self-check` launch flag.
public enum GPUSelfCheck {
    /// True when the sum came back right from the GPU.
    public static func run() -> Bool {
        Device.withDefaultDevice(.gpu) {
            let sum = MLXArray([1, 2, 3] as [Float]) + MLXArray([10, 20, 30] as [Float])
            eval(sum)
            return sum.asArray(Float.self) == [11, 22, 33]
        }
    }
}
