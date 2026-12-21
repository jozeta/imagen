/// Limits shared by the edits that make an image larger (Extend, Upscale).
public enum OutputLimits {
    /// The largest saved image, in pixels: a PNG of it (at most 4 bytes a pixel) stays under
    /// `ImageLoader.defaultMaxBytes`, so the result can always be opened again (a test checks).
    public static let maxPixels = 64_000_000
}
