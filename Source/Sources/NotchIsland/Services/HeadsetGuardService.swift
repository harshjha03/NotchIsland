import AppKit
import CoreAudio

/// Keeps Bluetooth headphones in music quality. macOS drops a headset from
/// A2DP (44.1/48 kHz stereo) to HFP (16 kHz mono, "phone call" sound) while
/// any app holds its mic — and some apps (WhatsApp after a call or voice
/// note) hold it without ever recording. Measured stuck state: output at
/// 16 kHz, input = the headset, input NOT running. That never happens in a
/// real call or recording (the mic runs), so it's safe to act on: move the
/// default input to the built-in mic; apps following the default let go and
/// macOS restores A2DP by itself (~1 s in testing).
///
/// ponytail: 3 s poll of a few CoreAudio reads, bailing after two when the
/// output isn't Bluetooth — property listeners would add attach/detach
/// bookkeeping for no gain, since the grace period dominates latency.
@MainActor
final class HeadsetGuardService: ObservableObject {
    /// Short collapsed-island notice after a switch (auto-hides).
    @Published var notice: String?
    /// Extra guard for muted calls whose app stopped mic IO.
    var isInCall: (() -> Bool)?

    /// Consecutive 3 s ticks the stuck state must hold (2 → 3–6 s grace),
    /// so an app that's about to start recording gets to start.
    private static let requiredTicks = 2

    private var timer: Timer?
    private var hideTimer: Timer?
    private var stuckTicks = 0

    func setEnabled(_ on: Bool) {
        if on {
            guard timer == nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
                MainActor.assumeIsolated { [weak self] in self?.evaluate() }
            }
        } else {
            timer?.invalidate()
            timer = nil
            stuckTicks = 0
        }
    }

    private func evaluate() {
        guard Self.headsetStuckInCallMode(), !(isInCall?() ?? false) else {
            stuckTicks = 0
            return
        }
        stuckTicks += 1
        guard stuckTicks >= Self.requiredTicks else { return }
        stuckTicks = 0
        releaseHeadsetMic()
    }

    private func releaseHeadsetMic() {
        let inputs = DevicesService.audioDevices(
            scope: kAudioDevicePropertyScopeInput,
            defaultSelector: kAudioHardwarePropertyDefaultInputDevice)
        guard let builtIn = inputs.first(where: \.isBuiltIn) else { return }  // e.g. Mac mini
        DevicesService.setDefaultDevice(builtIn.id, selector: kAudioHardwarePropertyDefaultInputDevice)
        notice = "Mic → Mac"
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { _ in
            MainActor.assumeIsolated { [weak self] in self?.notice = nil }
        }
    }

    /// Bluetooth output below A2DP rates, its own mic is the default input,
    /// and nobody is recording from that mic.
    private static func headsetStuckInCallMode() -> Bool {
        let output = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        let transport: UInt32 = read(output, kAudioDevicePropertyTransportType) ?? 0
        guard transport == kAudioDeviceTransportTypeBluetooth
                || transport == kAudioDeviceTransportTypeBluetoothLE,
              let rate: Float64 = read(output, kAudioDevicePropertyNominalSampleRate),
              rate > 0, rate < 44_100
        else { return false }

        let input = defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        // Headsets expose separate input/output objects; same name = same buds.
        guard input != kAudioObjectUnknown,
              let inputName = DevicesService.name(of: input),
              inputName == DevicesService.name(of: output)
        else { return false }
        let running: UInt32 = read(input, kAudioDevicePropertyDeviceIsRunningSomewhere) ?? 1
        return running == 0
    }

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioObjectID {
        read(AudioObjectID(kAudioObjectSystemObject), selector) ?? AudioObjectID(kAudioObjectUnknown)
    }

    /// Scalar global-scope property read; nil on failure.
    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> T? {
        guard object != kAudioObjectUnknown else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<T>.size)
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, value) == noErr
        else { return nil }
        return value.pointee
    }
}
