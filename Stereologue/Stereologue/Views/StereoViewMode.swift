//
//  StereoViewMode.swift
//  Stereologue
//
//  How the flat-screen stereo viewer conveys depth.
//

#if !os(visionOS)

enum StereoViewMode: String, CaseIterable, Identifiable {
    /// Synthesized in-between viewpoints from a disparity map, driven by
    /// device tilt (or an automatic sweep where there's no motion sensor).
    case parallax = "Parallax"
    /// Timer-driven alternation of the two eyes.
    case wiggle = "Wiggle"
    #if os(iOS)
    /// Tilt-driven cross-fade between the two eyes.
    case motion = "Motion"
    #endif

    var id: Self { self }

    #if os(iOS)
    /// Whether this mode reads device tilt.
    var usesDeviceTilt: Bool { self != .wiggle }
    #endif

    /// Modes this device can show; Motion needs device-motion sensors.
    static func available(hasDeviceMotion: Bool) -> [StereoViewMode] {
        #if os(iOS)
        hasDeviceMotion ? allCases : allCases.filter { $0 != .motion }
        #else
        allCases
        #endif
    }
}

#endif
