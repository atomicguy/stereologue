//
//  DeviceMotionManager.swift
//  Stereologue
//
//  Device tilt from CoreMotion, normalized for driving stereo viewers.
//

#if os(iOS)

import CoreMotion
import Observation

/// Tracks device tilt using CoreMotion to drive parallax between stereo images.
@Observable
final class DeviceMotionManager {
    /// Normalized tilt value from -1 (left) to 1 (right).
    var tilt: Double = 0

    private let motionManager = CMMotionManager()
    private let updateInterval: TimeInterval = 1.0 / 60.0
    /// Reference roll captured when motion tracking starts.
    private var referenceRoll: Double?
    /// Maximum roll angle (radians) that maps to full tilt (~15 degrees).
    private let maxRollAngle: Double = 0.26

    var isAvailable: Bool {
        motionManager.isDeviceMotionAvailable
    }

    func start() {
        guard motionManager.isDeviceMotionAvailable else { return }
        referenceRoll = nil
        motionManager.deviceMotionUpdateInterval = updateInterval
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let roll = motion.attitude.roll
            if self.referenceRoll == nil {
                self.referenceRoll = roll
            }
            let delta = roll - (self.referenceRoll ?? 0)
            self.tilt = max(-1, min(1, delta / self.maxRollAngle))
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        referenceRoll = nil
        tilt = 0
    }

    func recalibrate() {
        referenceRoll = nil
    }
}
#endif
