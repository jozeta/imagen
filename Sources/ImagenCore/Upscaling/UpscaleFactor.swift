import CoreGraphics

/// How much larger Upscale makes the opened image. Raw values are stored (history, PNG metadata): never change one.
public enum UpscaleFactor: Int, CaseIterable, Codable, Sendable {
    // swiftlint:disable:next identifier_name
    case x2 = 2, x4 = 4

    /// "×2", "×4".
    public var displayName: String { "×\(rawValue)" }

    /// Why the factor can't be used on an image of this size; nil when it can.
    public func unavailable(width: Int, height: Int) -> UpscaleUnavailable? {
        Int64(width) * Int64(height) * Int64(rawValue * rawValue) > Int64(OutputLimits.maxPixels) ? .tooLarge : nil
    }

    /// Each factor with why it can't be used on an image of `size` (nil: it can).
    public static func allowed(for size: CGSize) -> [UpscaleFactor: UpscaleUnavailable?] {
        Dictionary(uniqueKeysWithValues: allCases.map {
            ($0, $0.unavailable(width: Int(size.width), height: Int(size.height)))
        })
    }
}

/// Why an Upscale factor is greyed out.
public enum UpscaleUnavailable: Equatable, Sendable {
    /// The result would be over `OutputLimits.maxPixels`.
    case tooLarge
}
