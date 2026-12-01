//
//  ParallaxStereoView.swift
//  Stereologue
//
//  Renders one synthesized viewpoint of a stereo pair. The Metal shader
//  (`ParallaxShader.metal`) warps both eyes along the disparity map and
//  blends them, so the viewpoint can move continuously between the eyes.
//

#if !os(visionOS)

import SwiftUI

struct ParallaxStereoView: View {
    let left: CGImage
    let right: CGImage
    let disparity: DisparityMap
    /// 0 = left eye, 1 = right eye; values slightly outside extrapolate.
    let viewpoint: Double

    var body: some View {
        // The visual-effect closure is Sendable and runs off the main actor,
        // so capture plain values rather than `self`.
        let leftImage = Image(decorative: left, scale: 1)
        let rightImage = Image(decorative: right, scale: 1)
        let disparityImage = Image(decorative: disparity.texture, scale: 1)
        let maxMagnitude = disparity.maxMagnitude
        let viewpoint = Float(viewpoint)

        Rectangle()
            .aspectRatio(CGFloat(left.width) / CGFloat(left.height), contentMode: .fit)
            .visualEffect { content, proxy in
                content.colorEffect(ShaderLibrary.parallaxView(
                    .image(leftImage),
                    .image(rightImage),
                    .image(disparityImage),
                    .float2(proxy.size),
                    .float(viewpoint),
                    .float(maxMagnitude)
                ))
            }
    }
}

#endif
