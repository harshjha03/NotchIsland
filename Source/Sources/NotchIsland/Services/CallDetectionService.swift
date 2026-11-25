import AppKit
import AudioToolbox
import CoreAudio
import CoreMediaIO

/// Detects active calls, permission-free: CoreAudio's per-process objects
/// report which app is capturing the mic, CoreMediaIO whether any camera is
/// in use (`DeviceIsRunningSomewhere`). A call needs the known app ITSELF on
/// the mic — WhatsApp frontmost while something else records, or a camera
/// used elsewhere, is not a WhatsApp call.
///
/// ponytail: heuristic by design — no public "call" API exists. If several
/// known apps capture, the frontmost wins. Camera use can't be attributed per
/// process, so `hasVideo` is still global.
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
        let capturing = Self.capturingBundleIDs()
        let onMic = runningKnown.filter { app in
            let alias = Self.captureAliases[app.id]
            return capturing.contains { $0.hasPrefix(app.id) || $0 == alias }
        }

        // Sticky: an ongoing call keeps its attribution while its app runs
        // and it still holds the mic or a camera is on (muted video call)
        // — switching focus to Slack mid-Zoom must not flip the pill.
        if var call = activeCall, runningKnown.contains(where: { $0.id == call.bundleID }),
           cameraBusy || onMic.contains(where: { $0.id == call.bundleID }) {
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

        // The previous call (if any) is over: fire its end before a new one
        // can take the slot, so its mirror is dropped.
        clearCall()

        // NEW call: the app itself is on the mic AND is frontmost or owns a
        // call-titled window (a backgrounded app's mic use alone — voice
        // note, lingering audio unit — isn't enough).
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        var match = onMic.first { $0.id == frontmost }
        if match == nil, !onMic.isEmpty {
            let callOwnerPIDs = Self.callWindowOwnerPIDs()
            match = onMic.first { app in
                running.contains {
                    $0.bundleIdentifier == app.id && callOwnerPIDs.contains($0.processIdentifier)
                }
            }
        }
        guard let match else { return }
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

    /// Apps whose call audio is captured by a different process. Matching is
    /// otherwise by bundle-ID prefix, which covers "<app>.helper" processes.
    /// ponytail: FaceTime → avconferenced is from platform knowledge, not yet
    /// observed here; verify with a FaceTime call (see CONTEXT.md §3.3).
    private static let captureAliases = [
        "com.apple.FaceTime": "com.apple.avconferenced",
    ]

    /// Bundle IDs of every process currently capturing audio input, from
    /// CoreAudio's per-process objects (macOS 14+). No permission needed.
    static func capturingBundleIDs() -> [String] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0
        else { return [] }
        var processes = [AudioObjectID](
            repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr
        else { return [] }

        return processes.compactMap { process in
            address.mSelector = kAudioProcessPropertyIsRunningInput
            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(process, &address, 0, nil, &runSize, &running) == noErr,
                  running != 0
            else { return nil }
            address.mSelector = kAudioProcessPropertyBundleID
            var bundleID: Unmanaged<CFString>?
            var idSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(process, &address, 0, nil, &idSize, &bundleID) == noErr
            else { return nil }
            return bundleID?.takeRetainedValue() as String?
        }
    }
}
