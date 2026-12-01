//
//  StereoDisparityEstimator.swift
//  Stereologue
//
//  Measures per-pixel horizontal disparity between the two eyes of a
//  rectified stereo pair, using Vision's built-in optical flow or a CPU
//  block-matching fallback. The result drives the parallax viewer, which
//  synthesizes in-between viewpoints instead of flipping between the two
//  fixed frames.
//

import Accelerate
import CoreGraphics
import OSLog

enum DisparityError: LocalizedError {
    case unreadableImage
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .unreadableImage: "Could not read the stereo pair's pixels"
        case .encodingFailed: "Could not encode the disparity map"
        }
    }
}

nonisolated struct StereoDisparityEstimator: Sendable {

    private let logger = Logger(
        subsystem: "net.atompowered.Stereologue",
        category: "StereoDisparity"
    )

    /// Vision flow runs on copies no wider than this. Disparity is smooth and
    /// the shader samples it with linear filtering, so a modest resolution is
    /// plenty and keeps flow fast.
    private let flowMaxWidth = 512

    /// The block-matching fallback costs one whole-image pass per candidate
    /// shift, so it runs smaller still.
    private let blockMatchingMaxWidth = 320

    /// Widest disparity block matching searches, as a fraction of width.
    /// Card disparities rarely exceed a few percent once rectified.
    private let maxDisparityFraction = 0.08

    /// Box-blur radius (analysis pixels) that suppresses flow speckle.
    private let smoothingRadius = 2

    /// Measures disparity in both directions. Runs off the caller's actor.
    ///
    /// Prefers Vision's optical flow; falls back to CPU block matching where
    /// Vision can't run (the Simulator has no flow estimator). The pair must
    /// be rectified (no vertical misalignment): only horizontal shifts count.
    @concurrent
    func disparity(left: CGImage, right: CGImage) async throws -> DisparityMap {
        let planes: DisparityPlanes
        do {
            planes = try flowDisparity(left: left, right: right)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            logger.warning("Optical flow unavailable (\(error.localizedDescription, privacy: .public)); using block matching")
            planes = try blockMatchingDisparity(left: left, right: right)
        }
        try Task.checkCancellation()

        guard let map = DisparityMap(
            left: smoothed(planes.left, planes), right: smoothed(planes.right, planes),
            width: planes.width, height: planes.height
        ) else {
            throw DisparityError.encodingFailed
        }
        return map
    }

    // MARK: - Strategies

    /// Vision optical flow in both directions.
    private func flowDisparity(left: CGImage, right: CGImage) throws -> DisparityPlanes {
        let (l, r) = analysisCopies(left, right, maxWidth: flowMaxWidth)
        let forward = try OpticalFlowField(from: l, to: r)
        try Task.checkCancellation()
        let backward = try OpticalFlowField(from: r, to: l)
        try Task.checkCancellation()

        let (leftLuma, rightLuma) = try luminance(l, r)
        let convention = FlowConvention.detect(
            forward, handler: leftLuma, target: rightLuma,
            width: l.width, height: l.height
        )
        logger.info("Optical flow convention: \(String(describing: convention), privacy: .public)")

        // `forward` lives on the left grid if fields live on the handler's
        // grid; otherwise on the right grid. `backward` is the mirror image.
        let (leftField, rightField) = convention.gridIsHandler
            ? (forward, backward) : (backward, forward)
        let toFraction = convention.sign / Float(leftField.width)
        return DisparityPlanes(
            left: vDSP.multiply(toFraction, leftField.u),
            right: vDSP.multiply(toFraction, rightField.u),
            width: leftField.width,
            height: leftField.height
        )
    }

    /// Row-wise block matching in both directions, on the CPU.
    private func blockMatchingDisparity(left: CGImage, right: CGImage) throws -> DisparityPlanes {
        let (l, r) = analysisCopies(left, right, maxWidth: blockMatchingMaxWidth)
        let (leftLuma, rightLuma) = try luminance(l, r)
        let maxShift = max(1, Int(Double(l.width) * maxDisparityFraction))
        let leftPlane = BlockMatchingDisparity.disparity(
            of: leftLuma, in: rightLuma, width: l.width, height: l.height, maxShift: maxShift
        )
        try Task.checkCancellation()
        let rightPlane = BlockMatchingDisparity.disparity(
            of: rightLuma, in: leftLuma, width: l.width, height: l.height, maxShift: maxShift
        )
        return DisparityPlanes(left: leftPlane, right: rightPlane, width: l.width, height: l.height)
    }

    // MARK: - Helpers

    private func analysisCopies(_ left: CGImage, _ right: CGImage, maxWidth: Int) -> (CGImage, CGImage) {
        let scale = Double(maxWidth) / Double(left.width)
        guard scale < 1 else { return (left, right) }
        return (Vec.downscaled(left, by: scale) ?? left, Vec.downscaled(right, by: scale) ?? right)
    }

    private func luminance(_ left: CGImage, _ right: CGImage) throws -> ([Float], [Float]) {
        guard let l = Vec.planes(of: left)?.luminance(),
              let r = Vec.planes(of: right)?.luminance() else {
            throw DisparityError.unreadableImage
        }
        return (l, r)
    }

    /// Box-blurs a plane to suppress speckle.
    private func smoothed(_ plane: [Float], _ planes: DisparityPlanes) -> [Float] {
        var out = [Float](repeating: 0, count: plane.count)
        Vec.boxBlur(plane, into: &out, width: planes.width, height: planes.height, radius: smoothingRadius)
        return out
    }
}

/// Disparity in both directions as fractions of width, before encoding:
/// `left` on the left eye's grid, `right` on the right eye's grid.
private nonisolated struct DisparityPlanes {
    let left: [Float]
    let right: [Float]
    let width: Int
    let height: Int
}

/// Which grid Vision's flow field lives on and which way it points, found by
/// testing all four possibilities photometrically and keeping the best match.
private nonisolated struct FlowConvention: CustomStringConvertible {
    /// `true` if the field is indexed by the handler image's pixels.
    let gridIsHandler: Bool
    /// +1 if vectors point from the grid image toward the other image.
    let sign: Float

    var description: String {
        "grid=\(gridIsHandler ? "handler" : "target"), sign=\(sign > 0 ? "+" : "-")"
    }

    static func detect(
        _ field: OpticalFlowField,
        handler: [Float],
        target: [Float],
        width: Int,
        height: Int
    ) -> FlowConvention {
        let candidates = [true, false].flatMap { gridIsHandler in
            [Float(1), -1].map { FlowConvention(gridIsHandler: gridIsHandler, sign: $0) }
        }
        return candidates
            .map { ($0, $0.error(field, handler, target, width, height)) }
            .min { $0.1 < $1.1 }!
            .0
    }

    private func error(
        _ field: OpticalFlowField,
        _ handler: [Float], _ target: [Float],
        _ width: Int, _ height: Int
    ) -> Float {
        field.matchError(
            sign: sign,
            grid: gridIsHandler ? handler : target,
            other: gridIsHandler ? target : handler,
            imageWidth: width, imageHeight: height
        )
    }
}
