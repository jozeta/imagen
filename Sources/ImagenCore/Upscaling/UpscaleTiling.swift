/// Where Upscale's fixed-size tiles sit on the input image, and how a later tile blends over the earlier ones.
///
/// Tiles are `tile` input pixels square; neighbours share `band` pixels (step `tile - band`), and the last tile of a
/// row or column is moved back to end at the image's edge, so it may share more. A side under `tile` is one tile (the
/// image is padded for it). In each shared area the later tile's weight rises linearly from 0 at its own edge to 1
/// across the band and stays 1 beyond it; the first tile of a row or column has no ramp on that side. Tiles blend
/// across within their row, and rows blend down (`TileUpscaler`), so every edge lies under full weight of what follows.
struct UpscaleTiling {
    static let defaultTile = 256
    static let defaultBand = 32

    /// Each tile column's left and each tile row's top, in input pixels.
    let lefts: [Int]
    let tops: [Int]

    /// Top-left corners in input pixels, row by row (raster order: the order they are run in).
    var origins: [(x: Int, y: Int)] { tops.flatMap { top in lefts.map { (x: $0, y: top) } } }

    init(width: Int, height: Int, tile: Int = defaultTile, band: Int = defaultBand) {
        lefts = Self.axisOrigins(length: width, tile: tile, band: band)
        tops = Self.axisOrigins(length: height, tile: tile, band: band)
    }

    /// 0, step, 2 × step … while a tile still ends before the edge, then the one that ends at it.
    static func axisOrigins(length: Int, tile: Int = defaultTile, band: Int = defaultBand) -> [Int] {
        guard length > tile else { return [0] }
        var origins: [Int] = []
        var origin = 0
        while origin + tile < length {
            origins.append(origin)
            origin += tile - band
        }
        origins.append(length - tile)
        return origins
    }

    /// A tile's weight along one axis at `offset` pixels from its edge (in the output's pixels, as `band` is): 1 for a
    /// tile at the image's edge (`origin` 0), else rising across the band, measured at pixel centres.
    static func ramp(_ offset: Int, origin: Int, band: Int) -> Float {
        guard origin > 0, offset < band else { return 1 }
        return (Float(offset) + 0.5) / Float(band)
    }
}
