import AppKit
import AudioToolbox
import CoreAudio
import CoreMediaIO

/// Detects active calls, permission-free: CoreMediaIO reports whether any
/// process is using the camera (`DeviceIsRunningSomewhere`) and CoreAudio
/// the same for the default mic. Cross-referenced with known call apps
/// that are running.
///
/// ponytail: heuristic by design — no public "call" API exists. If several
/// known apps run, the frontmost wins; mic use by something unlisted (voice
/// memo etc.) is ignored because no known app matches.
@MainActor
final class CallDetectionService: ObservableObject {
    struct Call: Equatable {
        let bundleID: String
        let appName: String
        let hasVideo: Bool
        let started: Date
    }

    @Published var activeCall: Call?

    /// Our own camera mirror also lights the camera — exclude it.
    var ownCameraActive: (() -> Bool)?
    /// Fired while a call with video runs (auto-mirror hook; consumer dedupes).
    var onVideoCall: ((String) -> Void)?
    /// Fired when the active call ends, with the ended call's bundle id.
    var onCallEnded: ((String) -> Void)?

    /// Shared with PiPService (the picker and auto-mirror must agree).
    static let knownApps: [(id: String, name: String)] = [
        ("com.apple.FaceTime", "FaceTime"),
        ("net.whatsapp.WhatsApp", "WhatsApp"),
        ("us.zoom.xos", "Zoom"),
        ("com.microsoft.teams2", "Teams"),
        ("com.tinyspeck.slackmacgap", "Slack"),
        ("com.hnc.Discord", "Discord"),
        ("ru.keepcoder.Telegram", "Telegram"),
    ]

    private var timer: Timer?

    func setEnabled(_ on: Bool) {
        if on {
            guard timer == nil else { return }
            // Cheap 3s poll: a handful of scalar property reads.
            timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
                MainActor.assumeIsolated { [weak self] in self?.evaluate() }
            }
        } else {
            timer?.invalidate()
            timer = nil
            activeCall = nil
        }
    }

    private func evaluate() {
        // Cheapest check first: no known call app running → no hardware reads.
        let running = NSWorkspace.shared.runningApplications
        let runningKnown = Self.knownApps.filter { app in
            running.contains { $0.bundleIdentifier == app.id }
        }
        guard !runningKnown.isEmpty else {
            clearCall()
            return
        }
        let cameraBusy = !(ownCameraActive?() ?? false) && Self.cameraInUse()
        guard cameraBusy || Self.micInUse() else {  // mic read short-circuited
            clearCall()
            return
        }

        // Sticky: an ongoing call keeps its attribution while its app runs
        // (switching focus to Slack mid-Zoom must not flip the pill).
        if var call = activeCall, runningKnown.contains(where: { $0.id == call.bundleID }) {
            if cameraBusy, !call.hasVideo {
                call = Call(bundleID: call.bundleID, appName: call.appName,
                            hasVideo: true, started: call.started)
                activeCall = call
            }
            // Fire every tick during video — retries mirrors that raced the
            // call window's creation (consumer dedupes + failure-caps).
            if call.hasVideo { onVideoCall?(call.bundleID) }
            return
        }

        // NEW call needs positive evidence, not mere residency: the app is
        // frontmost, or it owns a call-titled window. Otherwise the mic use
        // belongs to something unlisted (voice memo, browser meet) — ignore.
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        var match = runningKnown.first { $0.id == frontmost }
        if match == nil {
            let callOwnerPIDs = Self.callWindowOwnerPIDs()
            match = runningKnown.first { app in
                running.contains {
                    $0.bundleIdentifier == app.id && callOwnerPIDs.contains($0.processIdentifier)
                }
            }
        }
        guard let match else {
            clearCall()
            return
        }
        let call = Call(bundleID: match.id, appName: match.name,
                        hasVideo: cameraBusy, started: Date())
        activeCall = call
        if call.hasVideo { onVideoCall?(call.bundleID) }
    }

    /// PIDs owning a window whose title mentions "call" (WhatsApp names its
    /// call window "… WhatsApp video call"). Titles need Screen Recording;
    /// without it this returns empty and only the frontmost path attributes.
    private static func callWindowOwnerPIDs() -> Set<pid_t> {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID)
            as? [[String: Any]] else { return [] }
        var owners: Set<pid_t> = []
        for window in list {
            guard let name = window[kCGWindowName as String] as? String,
                  name.lowercased().contains("call"),
                  let pid = window[kCGWindowOwnerPID as String] as? Int
            else { continue }
            owners.insert(pid_t(pid))
        }
        return owners
    }

    private func clearCall() {
        if let ended = activeCall {
            activeCall = nil
            onCallEnded?(ended.bundleID)
        }
    }

    /// Any process capturing from any camera.
    private static func cameraInUse() -> Bool {
        var listAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &listAddress, 0, nil, &size) == 0, size > 0
        else { return false }
        var devices = [CMIOObjectID](
            repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &listAddress, 0, nil, size, &used, &devices) == 0
        else { return false }

        var runAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        for device in devices {
            var running: UInt32 = 0
            var dataUsed: UInt32 = 0
            if CMIOObjectGetPropertyData(
                device, &runAddress, 0, nil,
                UInt32(MemoryLayout<UInt32>.size), &dataUsed, &running) == 0,
               running != 0 {
                return true
            }
        }
        return false
    }

    /// Any process capturing from the default input device.
    private static func micInUse() -> Bool {
        var defaultAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &defaultAddress, 0, nil, &size, &device) == noErr,
            device != kAudioObjectUnknown
        else { return false }

        var runAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var runSize = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &runAddress, 0, nil, &runSize, &running) == noErr
            && running != 0
    }
}
