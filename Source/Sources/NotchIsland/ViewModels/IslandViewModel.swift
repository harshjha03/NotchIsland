import SwiftUI

/// Single source of UI truth; composes the independent services.
@MainActor
final class IslandViewModel: ObservableObject {
    @Published var isExpanded = false {
        didSet {
            pip.setPaused(!isExpanded)
            if isExpanded { media.pollNow() }  // script data may be stale
        }
    }
    /// Pinned: the island stays open when the cursor leaves.
    @Published var isPinned = false

    let media = MediaService()
    let battery = BatteryService()
    let stats = StatsService()
    let tray = FileTrayService()
    let camera = CameraService()
    let devices = DevicesService()
    let volumeHUD = VolumeHUDService()
    let clipboard = ClipboardService()
    let weather = WeatherService()
    let updates = UpdateService()
    let pip = PiPService()
    let calls = CallDetectionService()
    let headsetGuard = HeadsetGuardService()

    init() {
        calls.ownCameraActive = { [weak self] in self?.camera.isRunning ?? false }
        headsetGuard.isInCall = { [weak self] in self?.calls.activeCall != nil }
        // Lets a mirror started while collapsed pause itself immediately.
        pip.isIslandExpanded = { [weak self] in self?.isExpanded ?? false }
        media.isIslandExpanded = { [weak self] in self?.isExpanded ?? false }
        // Video call detected → mirror the call window automatically (only
        // when Screen Recording is already granted; never prompts by itself).
        calls.onVideoCall = { [weak self] bundleID in
            guard let self, !self.pip.isActive, CGPreflightScreenCaptureAccess() else { return }
            self.pip.mirrorApp(bundleID: bundleID)
        }
        calls.onCallEnded = { [weak self] bundleID in
            guard let self else { return }
            // Drop the mirror with the call (only if it WAS the call), and
            // lift suppression/failure counts for that app only — a call
            // ending must not re-arm a browser PiP the user stopped.
            if self.pip.isActive, self.pip.mirroredBundleID == bundleID {
                self.pip.stop()
            }
            self.pip.clearSuppression(ifTarget: bundleID)
            self.pip.refreshWindows()  // self-guards on preflight; never prompts
        }
    }
}
