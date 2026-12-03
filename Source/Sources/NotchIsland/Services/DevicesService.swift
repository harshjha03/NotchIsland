import AppKit
import AudioToolbox
import CoreAudio

/// Control-center-style device list. Zero-permission by construction:
/// - Audio outputs + default-output switching: CoreAudio public API.
/// - Bluetooth battery/connected list: `system_profiler SPBluetoothDataType
///   -json` subprocess (no Bluetooth TCC prompt, unlike IOBluetooth).
/// Refreshes only when the widget appears — no background polling.
@MainActor
final class DevicesService: ObservableObject {
    struct Output: Identifiable {
        let id: AudioObjectID
        let name: String
        let isBluetooth: Bool
        let isBuiltIn: Bool
        let isDefault: Bool
    }

    struct BTDevice: Identifiable {
        var id: String { name }
        let name: String
        let battery: String
    }

    @Published var outputs: [Output] = []
    @Published var inputs: [Output] = []
    /// Bluetooth device name → battery text ("75%" or "L 80% · R 75%").
    @Published var battery: [String: String] = [:]
    /// Connected BT devices with no matching audio output (mouse, keyboard).
    @Published var otherDevices: [BTDevice] = []

    private var scanning = false

    func refresh() {
        outputs = Self.audioDevices(scope: kAudioDevicePropertyScopeOutput,
                                    defaultSelector: kAudioHardwarePropertyDefaultOutputDevice)
        inputs = Self.audioDevices(scope: kAudioDevicePropertyScopeInput,
                                   defaultSelector: kAudioHardwarePropertyDefaultInputDevice)
        scanBluetooth()
    }

    func selectOutput(_ output: Output) {
        setDefault(output.id, selector: kAudioHardwarePropertyDefaultOutputDevice)
    }

    func selectInput(_ input: Output) {
        setDefault(input.id, selector: kAudioHardwarePropertyDefaultInputDevice)
    }

    private func setDefault(_ id: AudioObjectID, selector: AudioObjectPropertySelector) {
        Self.setDefaultDevice(id, selector: selector)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        refresh()
    }

    /// Bare default-device switch (no haptic/refresh) — also used by
    /// HeadsetGuardService's automatic mic release.
    static func setDefaultDevice(_ id: AudioObjectID, selector: AudioObjectPropertySelector) {
        var deviceID = id
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
            UInt32(MemoryLayout<AudioObjectID>.size), &deviceID)
    }

    // MARK: CoreAudio

    static func audioDevices(
        scope: AudioObjectPropertyScope,
        defaultSelector: AudioObjectPropertySelector
    ) -> [Output] {
        var listAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &listAddress, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &listAddress, 0, nil, &size, &ids) == noErr else { return [] }

        var defaultAddress = AudioObjectPropertyAddress(
            mSelector: defaultSelector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var defaultID = AudioObjectID(kAudioObjectUnknown)
        var defSize = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(system, &defaultAddress, 0, nil, &defSize, &defaultID)

        return ids.compactMap { id in
            guard hasStreams(id, scope: scope), let name = name(of: id) else { return nil }
            var transportAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyTransportType,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var transport: UInt32 = 0
            var tSize = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(id, &transportAddress, 0, nil, &tSize, &transport)
            let bluetooth = transport == kAudioDeviceTransportTypeBluetooth
                || transport == kAudioDeviceTransportTypeBluetoothLE
            return Output(id: id, name: name, isBluetooth: bluetooth,
                          isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn,
                          isDefault: id == defaultID)
        }
    }

    private static func hasStreams(_ id: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    static func name(of id: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    // MARK: Bluetooth battery (system_profiler, ~1s, off-main)

    private func scanBluetooth() {
        guard !scanning else { return }
        scanning = true
        Task.detached(priority: .utility) {
            let parsed = Self.parseBluetooth(json: Self.runProfiler())
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.scanning = false
                self.battery = parsed.battery
                let audioNames = Set(self.outputs.map(\.name) + self.inputs.map(\.name))
                self.otherDevices = parsed.connected
                    .filter { !audioNames.contains($0.name) }
            }
        }
    }

    private nonisolated static func runProfiler() -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return Data() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }

    private nonisolated static func parseBluetooth(json: Data)
        -> (battery: [String: String], connected: [BTDevice]) {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let section = (root["SPBluetoothDataType"] as? [[String: Any]])?.first,
              let connected = section["device_connected"] as? [[String: Any]]
        else { return ([:], []) }

        var battery: [String: String] = [:]
        var devices: [BTDevice] = []
        for entry in connected {
            for (name, props) in entry {
                let props = props as? [String: Any] ?? [:]
                var text = ""
                if let main = props["device_batteryLevelMain"] as? String {
                    text = main
                } else {
                    let left = props["device_batteryLevelLeft"] as? String
                    let right = props["device_batteryLevelRight"] as? String
                    text = [left.map { "L \($0)" }, right.map { "R \($0)" }]
                        .compactMap(\.self).joined(separator: " · ")
                }
                if !text.isEmpty { battery[name] = text }
                devices.append(BTDevice(name: name, battery: text))
            }
        }
        return (battery, devices)
    }
}
