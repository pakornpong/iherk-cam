import CoreMotion
import Synchronization
import Observation

/// Tilt meter: roll relative to the nearest upright orientation, plus the
/// capture rotation the camera should use for horizon-level photos.
@Observable final class MotionMonitor {
    /// Degrees away from level (−45...45).
    private(set) var deviation: Double = 0
    /// Phone roll from portrait-upright, in degrees (−180...180).
    private(set) var roll: Double = 0
    /// Rotation of the UI glyphs so they stay upright when the phone is turned.
    private(set) var uiRotation: Double = 0
    private(set) var isAvailable = false

    @ObservationIgnored private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        isAvailable = true
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let gravity = motion?.gravity else { return }
            // Flat on a table: roll is meaningless, keep the last orientation.
            guard abs(gravity.z) < 0.85 else { return }
            let roll = atan2(gravity.x, -gravity.y) * 180 / .pi
            let snapped = (roll / 90).rounded() * 90
            deviation = roll - snapped
            self.roll = roll
            if abs(roll - (-uiRotation)) > 55 || uiRotation == 0 && abs(roll) > 55 {
                uiRotation = -snapped
            }
            let angle: Double = switch Int(snapped) {
            case 90: 180     // landscape, home side left
            case -90: 0      // landscape, home side right
            case 180, -180: 270
            default: 90
            }
            CameraService.deviceRotationAngle.withLock { $0 = angle }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
