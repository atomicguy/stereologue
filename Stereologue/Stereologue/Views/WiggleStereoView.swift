//
//  WiggleStereoView.swift
//  Stereologue
//
//  Flat-screen stereo viewer. Conveys depth without special hardware by
//  synthesizing parallax from a disparity map, alternating the two eyes on
//  a timer (wiggle), or cross-fading them with device tilt (motion).
//

#if !os(visionOS)

import SwiftUI

struct WiggleStereoView: View {
    let card: StereoCard
    let cropOverride: UserCropOverride?

    @Environment(\.spatialPhotoService) private var spatialPhotoService
    @Environment(\.dismiss) private var dismiss

    /// Rendered pairs keyed by style and tier. The base (original, preview)
    /// pair is loaded first; every other variant renders on demand.
    @State private var images: [RenderVariant: StereoFrames] = [:]
    @State private var fullResolution = false

    @State private var viewMode: StereoViewMode = .parallax
    @State private var showingLeft = true
    @State private var isLoading = true
    @State private var loadingMessage = "Loading stereo pair…"
    @State private var error: String?
    @State private var isPlaying = false
    @State private var interval: Double = 0.15
    @State private var currentStyle: RestorationStyle?
    @State private var isRestoring = false
    @State private var restorationError: String?

    /// Measured once from the base pair; restoration styles change tone,
    /// not geometry, so every variant reuses it.
    @State private var disparity: DisparityMap?
    @State private var disparityError: String?
    private let disparityEstimator = StereoDisparityEstimator()

    #if os(iOS)
    @State private var motionManager = DeviceMotionManager()
    #endif

    /// How far past each eye full tilt reaches, in eye-baselines. 0.75 spans
    /// viewpoints −0.25…1.25: a little extrapolation beyond the real eyes.
    private let parallaxReach = 0.75

    /// Seconds per automatic left-right sweep where there's no tilt sensor.
    private let sweepPeriod = 3.0

    private var currentVariant: RenderVariant {
        RenderVariant(style: currentStyle, tier: fullResolution ? .full : .preview)
    }

    /// The pair to display. While the requested variant is still rendering,
    /// falls back to the same style at the other tier, then to the base pair,
    /// so the view never flashes empty.
    private var displayedPair: StereoFrames? {
        let wanted = currentVariant
        if let pair = images[wanted] { return pair }
        let otherTier: RenderTier = wanted.tier == .full ? .preview : .full
        if let pair = images[RenderVariant(style: wanted.style, tier: otherTier)] { return pair }
        return images[.base]
    }

    private var hasDeviceMotion: Bool {
        #if os(iOS)
        motionManager.isAvailable
        #else
        false
        #endif
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if isLoading {
                ProgressView(loadingMessage)
                    .foregroundStyle(.white)
            } else if let error {
                ContentUnavailableView(
                    "Unable to Load",
                    systemImage: "eye.slash",
                    description: Text(error)
                )
            } else {
                stereoContent
            }
        }
        .task { await loadImages() }
        .onChange(of: viewMode, initial: true) { _, mode in modeChanged(to: mode) }
        #if os(iOS)
        .onDisappear { motionManager.stop() }
        #endif
        .alert("Restoration Failed", isPresented: .init(
            get: { restorationError != nil },
            set: { if !$0 { restorationError = nil } }
        )) {
            Button("OK") { restorationError = nil }
        } message: {
            Text(restorationError ?? "")
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .navigationTitle(card.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
        .preferredColorScheme(.dark)
    }

    private func modeChanged(to mode: StereoViewMode) {
        isPlaying = mode == .wiggle
        #if os(iOS)
        if mode.usesDeviceTilt {
            motionManager.start()
        } else {
            motionManager.stop()
        }
        #endif
    }

    // MARK: - Stereo Content

    @ViewBuilder
    private var stereoContent: some View {
        ZStack {
            if let pair = displayedPair {
                switch viewMode {
                case .parallax:
                    parallaxContent(pair)
                case .wiggle:
                    wiggleStereoContent(pair)
                #if os(iOS)
                case .motion:
                    motionStereoContent(pair)
                #endif
                }
            }
        }
        .overlay(alignment: .bottom) {
            controls
                .padding(.bottom, 40)
        }
    }

    /// Both eyes stacked, with the left eye at `leftOpacity`.
    private func crossFade(_ pair: StereoFrames, leftOpacity: Double) -> some View {
        ZStack {
            Image(decorative: pair.left, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .opacity(leftOpacity)

            Image(decorative: pair.right, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .opacity(1 - leftOpacity)
        }
    }

    /// Timer-based wiggle mode: alternates left/right on a timer.
    private func wiggleStereoContent(_ pair: StereoFrames) -> some View {
        crossFade(pair, leftOpacity: showingLeft ? 1 : 0)
            .animation(.easeInOut(duration: 0.08), value: showingLeft)
            .onTapGesture {
                isPlaying.toggle()
            }
            .task(id: isPlaying) {
                guard isPlaying else { return }
                while isPlaying && !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(interval))
                    showingLeft.toggle()
                }
            }
    }

    #if os(iOS)
    /// Motion-based mode: cross-fades based on device tilt.
    private func motionStereoContent(_ pair: StereoFrames) -> some View {
        // tilt −1 (left) shows the left eye, +1 (right) shows the right eye.
        crossFade(pair, leftOpacity: (1 - motionManager.tilt) / 2)
    }
    #endif

    // MARK: - Parallax

    /// Synthesized-viewpoint mode. Measures disparity on first use.
    @ViewBuilder
    private func parallaxContent(_ pair: StereoFrames) -> some View {
        Group {
            if let disparity {
                parallaxFrame(pair, disparity)
            } else if let disparityError {
                ContentUnavailableView(
                    "Depth Unavailable",
                    systemImage: "cube.transparent",
                    description: Text(disparityError)
                )
            } else {
                ProgressView("Measuring depth…")
                    .foregroundStyle(.white)
            }
        }
        .task { await loadDisparity() }
    }

    /// Drives the viewpoint from device tilt where available (tap to
    /// re-center), otherwise from an automatic sweep.
    @ViewBuilder
    private func parallaxFrame(_ pair: StereoFrames, _ disparity: DisparityMap) -> some View {
        #if os(iOS)
        if motionManager.isAvailable {
            ParallaxStereoView(
                left: pair.left, right: pair.right, disparity: disparity,
                viewpoint: 0.5 + parallaxReach * motionManager.tilt
            )
            .onTapGesture { motionManager.recalibrate() }
        } else {
            sweepingParallax(pair, disparity)
        }
        #else
        sweepingParallax(pair, disparity)
        #endif
    }

    private func sweepingParallax(_ pair: StereoFrames, _ disparity: DisparityMap) -> some View {
        TimelineView(.animation) { context in
            let phase = context.date.timeIntervalSinceReferenceDate / sweepPeriod * 2 * .pi
            ParallaxStereoView(
                left: pair.left, right: pair.right, disparity: disparity,
                viewpoint: 0.5 + 0.5 * sin(phase)
            )
        }
    }

    private func loadDisparity() async {
        guard disparity == nil, disparityError == nil, let base = images[.base] else { return }
        do {
            disparity = try await disparityEstimator.disparity(left: base.left, right: base.right)
        } catch is CancellationError {
            // Left parallax mode before measuring finished; retry on return.
        } catch {
            disparityError = error.localizedDescription
        }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 12) {
            Picker("Mode", selection: $viewMode) {
                ForEach(StereoViewMode.available(hasDeviceMotion: hasDeviceMotion)) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 280)

            HStack(spacing: 20) {
                if viewMode == .wiggle {
                    wiggleControls
                }
                restoreMenu
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: Capsule())
    }

    /// Frame interval range: 0.5s (slowest) to 0.06s (fastest).
    private let intervalRange: ClosedRange<Double> = 0.06...0.5

    /// The slider drives *speed* (left = slow, right = fast) while `interval` is
    /// a *delay*, so the binding reflects across the range: sliding right lowers
    /// the interval (faster wiggle), matching the tortoise/hare labels.
    private var wiggleSpeedBinding: Binding<Double> {
        Binding(
            get: { intervalRange.lowerBound + intervalRange.upperBound - interval },
            set: { interval = intervalRange.lowerBound + intervalRange.upperBound - $0 }
        )
    }

    private var wiggleControls: some View {
        HStack(spacing: 20) {
            Button {
                isPlaying.toggle()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
            }

            HStack(spacing: 8) {
                Image(systemName: "tortoise")
                    .font(.caption)
                Slider(value: wiggleSpeedBinding, in: intervalRange)
                    .frame(width: 140)
                Image(systemName: "hare")
                    .font(.caption)
            }
        }
    }

    @ViewBuilder
    private var restoreMenu: some View {
        if isRestoring {
            ProgressView()
                .controlSize(.small)
        } else {
            Menu {
                Picker("Restoration", selection: Binding(
                    get: { currentStyle },
                    set: { selectStyle($0) }
                )) {
                    Text("Original").tag(RestorationStyle?.none)
                    ForEach(RestorationStyle.allCases) { style in
                        Text(style.displayName).tag(RestorationStyle?.some(style))
                    }
                }

                Divider()

                Toggle(isOn: Binding(
                    get: { fullResolution },
                    set: { setFullResolution($0) }
                )) {
                    Label("Full Resolution", systemImage: "arrow.up.left.and.arrow.down.right")
                }
            } label: {
                Image(systemName: currentStyle != nil ? "wand.and.stars" : "wand.and.stars.inverse")
                    .font(.title2)
                    .foregroundStyle(currentStyle != nil ? .yellow : .white)
            }
        }
    }

    // MARK: - Loading

    private func loadImages() async {
        guard let service = spatialPhotoService else {
            error = "Spatial photo service unavailable"
            isLoading = false
            return
        }
        do {
            loadingMessage = "Loading stereo pair…"
            try await load(.base, service: service)
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    private func selectStyle(_ style: RestorationStyle?) {
        currentStyle = style
        ensureCurrentVariantLoaded()
    }

    private func setFullResolution(_ on: Bool) {
        fullResolution = on
        ensureCurrentVariantLoaded()
    }

    /// Kicks off a render for the current style/tier if it isn't cached yet.
    private func ensureCurrentVariantLoaded() {
        let variant = currentVariant
        guard images[variant] == nil, let service = spatialPhotoService else { return }
        Task {
            isRestoring = true
            do {
                try await load(variant, service: service)
            } catch {
                restorationError = error.localizedDescription
                if let style = variant.style, currentStyle == style {
                    currentStyle = nil
                }
            }
            isRestoring = false
        }
    }

    private func load(_ variant: RenderVariant, service: SpatialPhotoService) async throws {
        let cardData = card.spatialPhotoData(cropOverride: cropOverride)
        images[variant] = try await service.preparedStereoPair(
            for: cardData, style: variant.style, tier: variant.tier
        )
    }
}

/// The two prepared eye images of one rendered variant.
private typealias StereoFrames = (left: CGImage, right: CGImage)

/// One rendered look of the pair: a tone style (or the original) at a tier.
private struct RenderVariant: Hashable {
    let style: RestorationStyle?
    let tier: RenderTier

    /// The original pair at preview resolution, loaded first.
    static let base = RenderVariant(style: nil, tier: .preview)
}

#endif
