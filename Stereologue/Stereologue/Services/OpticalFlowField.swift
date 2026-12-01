//
//  OpticalFlowField.swift
//  Stereologue
//
//  Dense optical flow between two images via Vision, plus the photometric
//  check used to pin down which way the vectors point.
//

import CoreGraphics
import CoreVideo
import Vision

enum OpticalFlowError: LocalizedError {
    case noResult

    var errorDescription: String? {
        switch self {
        case .noResult: "Optical flow produced no result"
        }
    }
}

/// A dense flow field: one (u, v) vector per pixel, in pixels of the field.
nonisolated struct OpticalFlowField {
    let u: [Float]
    let v: [Float]
    let width: Int
    let height: Int

    /// Runs `VNGenerateOpticalFlowRequest` with `source` in the handler and
    /// `target` as the targeted image.
    ///
    /// Vision's documentation is vague about which image's grid the field
    /// lives on and which way the vectors point, so callers resolve that
    /// empirically with `matchError` rather than trusting an assumption.
    init(from source: CGImage, to target: CGImage) throws {
        let request = VNGenerateOpticalFlowRequest(targetedCGImage: target, options: [:])
        request.computationAccuracy = .high
        request.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        try VNImageRequestHandler(cgImage: source, options: [:]).perform([request])
        guard let buffer = request.results?.first?.pixelBuffer else {
            throw OpticalFlowError.noResult
        }
        try self.init(buffer)
    }

    /// Deinterleaves a `TwoComponent32Float` pixel buffer.
    private init(_ buffer: CVPixelBuffer) throws {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            throw OpticalFlowError.noResult
        }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)

        var u = [Float](repeating: 0, count: width * height)
        var v = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
            for x in 0..<width {
                u[y * width + x] = row[2 * x]
                v[y * width + x] = row[2 * x + 1]
            }
        }
        self.u = u
        self.v = v
        self.width = width
        self.height = height
    }

    /// Mean absolute luminance difference between `grid(x)` and
    /// `other(x + sign · flow(x))`, sampled sparsely. Low error means the
    /// field lives on `grid`'s pixels and points toward `other` with `sign`.
    ///
    /// Both planes are `imageWidth × imageHeight`; positions and vectors are
    /// rescaled if Vision returned the field at a different size.
    func matchError(
        sign: Float,
        grid: [Float],
        other: [Float],
        imageWidth: Int,
        imageHeight: Int,
        stride: Int = 4
    ) -> Float {
        let sx = Float(imageWidth) / Float(width)
        let sy = Float(imageHeight) / Float(height)
        var total: Float = 0
        var samples = 0
        for fy in Swift.stride(from: 0, to: height, by: stride) {
            for fx in Swift.stride(from: 0, to: width, by: stride) {
                let i = fy * width + fx
                let x = Int((Float(fx) * sx).rounded())
                let y = Int((Float(fy) * sy).rounded())
                let tx = Int(((Float(fx) + sign * u[i]) * sx).rounded())
                let ty = Int(((Float(fy) + sign * v[i]) * sy).rounded())
                guard x < imageWidth, y < imageHeight,
                      (0..<imageWidth).contains(tx), (0..<imageHeight).contains(ty)
                else { continue }
                total += abs(grid[y * imageWidth + x] - other[ty * imageWidth + tx])
                samples += 1
            }
        }
        return samples > 0 ? total / Float(samples) : .infinity
    }
}
