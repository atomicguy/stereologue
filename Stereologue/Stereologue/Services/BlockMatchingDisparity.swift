//
//  BlockMatchingDisparity.swift
//  Stereologue
//
//  CPU fallback for disparity when Vision's optical flow is unavailable
//  (it can't run in the Simulator). Classic block matching along rows,
//  valid because the pair is rectified: corresponding points share a row.
//

import Accelerate

nonisolated enum BlockMatchingDisparity {

    /// Disparity on `grid`'s pixels such that `grid(x) ≈ other(x + d)`,
    /// as a fraction of `width`.
    ///
    /// For each candidate shift, the per-pixel absolute luminance difference
    /// is box-filtered (a `(2·radius+1)²` matching window, whole-image vDSP
    /// passes); each pixel takes the cheapest shift, refined to sub-pixel
    /// precision with a parabola through its neighbors' costs.
    static func disparity(
        of grid: [Float],
        in other: [Float],
        width: Int,
        height: Int,
        maxShift: Int,
        radius: Int = 3
    ) -> [Float] {
        let n = width * height
        let shifts = Array(-maxShift...maxShift)
        var costs = [Float](repeating: 0, count: shifts.count * n)
        var window = [Float](repeating: 0, count: n)

        for (k, shift) in shifts.enumerated() {
            let diff = absoluteDifference(grid, other, shift: shift, width: width, height: height)
            Vec.boxBlur(diff, into: &window, width: width, height: height, radius: radius)
            costs.replaceSubrange(k * n..<(k + 1) * n, with: window)
        }

        var result = [Float](repeating: 0, count: n)
        costs.withUnsafeBufferPointer { c in
            for i in 0..<n {
                var best = 0
                var bestCost = Float.infinity
                for k in shifts.indices where c[k * n + i] < bestCost {
                    best = k
                    bestCost = c[k * n + i]
                }
                var refined = Float(best)
                if best > 0, best < shifts.count - 1 {
                    let before = c[(best - 1) * n + i]
                    let after = c[(best + 1) * n + i]
                    let curvature = before - 2 * bestCost + after
                    if curvature > 1e-6 {
                        refined += 0.5 * (before - after) / curvature
                    }
                }
                result[i] = (refined - Float(maxShift)) / Float(width)
            }
        }
        return result
    }

    /// `|grid(x) − other(x + shift)|`, with 1 (the worst possible luminance
    /// difference) where `x + shift` falls outside the image.
    private static func absoluteDifference(
        _ grid: [Float],
        _ other: [Float],
        shift: Int,
        width: Int,
        height: Int
    ) -> [Float] {
        var diff = [Float](repeating: 1, count: width * height)
        let start = max(0, -shift)
        let length = min(width, width - shift) - start
        guard length > 0 else { return diff }

        grid.withUnsafeBufferPointer { g in
            other.withUnsafeBufferPointer { o in
                diff.withUnsafeMutableBufferPointer { d in
                    for y in 0..<height {
                        let row = y * width + start
                        let out = d.baseAddress! + row
                        vDSP_vsub(g.baseAddress! + row, 1, o.baseAddress! + row + shift, 1,
                                  out, 1, vDSP_Length(length))
                        vDSP_vabs(out, 1, out, 1, vDSP_Length(length))
                    }
                }
            }
        }
        return diff
    }
}
