//
//  DisparityMap.swift
//  Stereologue
//
//  Horizontal disparity between the two eyes of a rectified stereo pair,
//  packed into a texture the parallax shader can sample.
//

import Accelerate
import CoreGraphics

/// Per-pixel horizontal disparity in both directions, as one RGBA8 texture.
///
/// - Red: left→right disparity on the left eye's grid, `left(x) ≈ right(x + d)`.
/// - Green: right→left disparity on the right eye's grid, `right(x) ≈ left(x + d)`.
///
/// Both directions are kept because each eye fills the regions the other
/// can't see (disocclusions). Values are fractions of image width, so a map
/// measured at analysis resolution drives every tier and restoration style
/// of the same pair — styles change tone, never geometry.
nonisolated struct DisparityMap: Sendable {
    /// Channel value `c` (0…1) decodes to `(c - 0.5) * 2 * maxMagnitude`.
    let texture: CGImage
    /// Largest |disparity| stored, as a fraction of image width.
    let maxMagnitude: Float

    /// Packs two same-sized disparity planes (fractions of width) into a texture.
    init?(left: [Float], right: [Float], width: Int, height: Int) {
        let count = width * height
        guard left.count == count, right.count == count else { return nil }

        let peak = max(vDSP.maximumMagnitude(left), vDSP.maximumMagnitude(right), 1e-6)
        let leftBytes = Self.encoded(left, peak: peak)
        let rightBytes = Self.encoded(right, peak: peak)

        var pixels = [UInt8](repeating: 255, count: count * 4)
        for i in 0..<count {
            pixels[i * 4] = leftBytes[i]
            pixels[i * 4 + 1] = rightBytes[i]
            pixels[i * 4 + 2] = 128
        }
        guard let texture = Vec.rgbaImage(pixels, width: width, height: height) else {
            return nil
        }
        self.texture = texture
        self.maxMagnitude = peak
    }

    /// Maps −peak…peak to 0…255, centered on 128.
    private static func encoded(_ values: [Float], peak: Float) -> [UInt8] {
        let unit = vDSP.add(0.5, vDSP.multiply(0.5 / peak, values))
        return Vec.toBytes(unit)  // clips to 0…1
    }
}
