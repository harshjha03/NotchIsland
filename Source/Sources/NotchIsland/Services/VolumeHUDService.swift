import AppKit
import AudioToolbox
import CoreAudio

/// Volume HUD in the island. Instead of intercepting media keys (which needs
/// Accessibility + Input Monitoring), a CoreAudio property listener fires on
/// ANY output-volume change — volume keys, Control Center, sliders — with
/// zero permissions. The island briefly widens to show level/mute.
///
/// ponytail: brightness is omitted — macOS has no public brightness-change
/// API (only the private DisplayServices framework); revisit in Phase 5's
/// gray zone if wanted.
@MainActor
final class VolumeHUDService: ObservableObject {
    struct HUD: Equatable {
        var level: Float
        var muted: Bool
    }

    @Published var hud: HUD?

    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var listener: AudioObjectPropertyListenerBlock?
    private var hideTimer: Timer?

    private static var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )
    private static var muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )
    private static var defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    func setEnabled(_ on: Bool) {
        on ? start() : stop()
    }

    func start() {
        guard listener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            // Registered with DispatchQueue.main, so this is main-thread.
            MainActor.assumeIsolated { self?.changed() }
        }
        listener = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, .main, block)
        attach(to: Self.defaultOutputDevice(), block: block)
    }

    func stop() {
        guard let block = listener else { return }
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, .main, block)
        detach(block: block)
        listener = nil
        hideTimer?.invalidate()
        hud = nil
    }

    private func attach(to device: AudioObjectID, block: @escaping AudioObjectPropertyListenerBlock) {
        deviceID = device
        guard device != kAudioObjectUnknown else { return }
        AudioObjectAddPropertyListenerBlock(device, &Self.volumeAddress, .main, block)
        AudioObjectAddPropertyListenerBlock(device, &Self.muteAddress, .main, block)
    }

    private func detach(block: @escaping AudioObjectPropertyListenerBlock) {
        guard deviceID != kAudioObjectUnknown else { return }
        AudioObjectRemovePropertyListenerBlock(deviceID, &Self.volumeAddress, .main, block)
        AudioObjectRemovePropertyListenerBlock(deviceID, &Self.muteAddress, .main, block)
        deviceID = kAudioObjectUnknown
    }

    private func changed() {
        guard let block = listener else { return }
        // Default device may have switched — re-attach to the current one.
        let current = Self.defaultOutputDevice()
        if current != deviceID {
            detach(block: block)
            attach(to: current, block: block)
            return  // device switch itself isn't worth a HUD flash
        }
        hud = HUD(level: Self.volume(of: deviceID), muted: Self.muted(deviceID))
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
            MainActor.assumeIsolated { [weak self] in self?.hud = nil }
        }
    }

    private static func defaultOutputDevice() -> AudioObjectID {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &defaultDeviceAddress, 0, nil, &size, &device)
        return device
    }

    private static func volume(of device: AudioObjectID) -> Float {
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &value)
        return value
    }

    private static func muted(_ device: AudioObjectID) -> Bool {
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        // Some devices don't expose mute; failure reads as unmuted.
        let status = AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &size, &value)
        return status == noErr && value == 1
    }
}
