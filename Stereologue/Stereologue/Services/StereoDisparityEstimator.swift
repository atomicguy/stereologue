//
//  StereoDisparityEstimator.swift
//  Stereologue
//
//  Measures per-pixel horizontal disparity between the two eyes of a
//  rectified stereo pair using Vision's built-in optical flow. The result
//  drives the parallax viewer, which synthesizes in-between viewpoints
//  instead of flipping between the two fixed frames.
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

    /// Flow runs on copies no wider than this. Disparity is smooth and the
    /// shader samples it with linear filtering, so a modest resolution is
    /// plenty and keeps Vision's flow fast.
    private let analysisMaxWidth = 512

    /// Box-blur radius (analysis pixels) that suppresses flow speckle.
    private let smoothingRadius = 2

    /// Measures disparity in both directions. Runs off the caller's actor.
    ///
    /// The pair must be rectified (no vertical misalignment), so only the
    /// horizontal flow component is kept.
    @concurrent
    func disparity(left: CGImage, right: CGImage) async throws -> DisparityMap {
        let scale = min(1, Double(analysisMaxWidth) / Double(left.width))
        let l = scale < 1 ? (Vec.downscaled(left, by: scale) ?? left) : left
        let r = scale < 1 ? (Vec.downscaled(right, by: scale) ?? right) : right

        let forward = try OpticalFlowField(from: l, to: r)
        try Task.checkCancellation()
        let backward = try OpticalFlowField(from: r, to: l)
        try Task.checkCancellation()

        guard let leftLuma = Vec.planes(of: l)?.luminance(),
              let rightLuma = Vec.planes(of: r)?.luminance() else {
            throw DisparityError.unreadableImage
        }
        let convention = FlowConvention.detect(
            forward, handler: leftLuma, target: rightLuma,
            width: l.width, height: l.height
        )
        logger.info("Optical flow convention: \(String(describing: convention), privacy: .public)")

        // `forward` lives on the left grid if fields live on the handler's
        // grid; otherwise on the right grid. `backward` is the mirror image.
        let (leftField, rightField) = convention.gridIsHandler
            ? (forward, backward) : (backward, forward)

        guard let map = DisparityMap(
            left: normalized(leftField, sign: convention.sign),
            right: normalized(rightField, sign: convention.sign),
            width: leftField.width,
            height: leftField.height
        ) else {
            throw DisparityError.encodingFailed
        }
        return map
    }

    /// Smoothed horizontal component as a fraction of the field's width.
    private func normalized(_ field: OpticalFlowField, sign: Float) -> [Float] {
        var smoothed = [Float](repeating: 0, count: field.u.count)
        Vec.boxBlur(
            field.u, into: &smoothed,
            width: field.width, height: field.height, radius: smoothingRadius
        )
        return vDSP.multiply(sign / Float(field.width), smoothed)
    }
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
