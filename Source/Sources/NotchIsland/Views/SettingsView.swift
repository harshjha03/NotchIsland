import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage(WidgetKey.media) private var media = false
    @AppStorage(WidgetKey.battery) private var battery = true
    @AppStorage(WidgetKey.stats) private var stats = true
    @AppStorage(WidgetKey.tray) private var tray = true
    @AppStorage(WidgetKey.mirror) private var mirror = true
    @AppStorage(WidgetKey.devices) private var devices = true
    @AppStorage(WidgetKey.volumeHUD) private var volumeHUD = true
    @AppStorage(WidgetKey.clipboard) private var clipboard = false
    @AppStorage(WidgetKey.weather) private var weather = false
    @AppStorage(WidgetKey.dwell) private var dwell = 0.15
    @AppStorage(WidgetKey.fahrenheit) private var fahrenheit = false

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Widgets") {
                Toggle("Media (Music / Spotify)", isOn: $media)
                    .onChange(of: media) { _, enable in
                        (NSApp.delegate as? AppDelegate)?.viewModel.media.setEnabled(enable)
                    }
                if media {
                    Text("First use asks permission to control Music/Spotify.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Battery", isOn: $battery)
                Toggle("System stats", isOn: $stats)
                Toggle("File tray + AirDrop", isOn: $tray)
                Toggle("Camera mirror", isOn: $mirror)
                Toggle("Devices (audio outputs + Bluetooth)", isOn: $devices)
                Toggle("Weather", isOn: $weather)
                    .onChange(of: weather) { _, enable in
                        (NSApp.delegate as? AppDelegate)?.viewModel.weather.setEnabled(enable)
                    }
                if weather {
                    Text("Asks for location; fetches from open-meteo.com — the app's only network call.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Volume HUD at the notch", isOn: $volumeHUD)
                    .onChange(of: volumeHUD) { _, enable in
                        (NSApp.delegate as? AppDelegate)?.viewModel.volumeHUD.setEnabled(enable)
                    }
            }
            Section("Appearance") {
                VStack(alignment: .leading) {
                    Slider(value: $dwell, in: 0...0.5, step: 0.05) {
                        Text("Hover open delay")
                    }
                    Text(String(format: "%.2fs — how long the cursor must rest in the notch before the island opens", dwell))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Picker("Temperature unit", selection: $fahrenheit) {
                    Text("°C").tag(false)
                    Text("°F").tag(true)
                }
                .pickerStyle(.segmented)
            }
            Section("Gray zone — fragile, off by default") {
                Toggle("Clipboard history", isOn: $clipboard)
                    .onChange(of: clipboard) { _, enable in
                        (NSApp.delegate as? AppDelegate)?.viewModel.clipboard.setEnabled(enable)
                    }
                if clipboard {
                    Text("In-memory only. Password-manager items (concealed/transient) are never captured.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enable in
                        do {
                            if enable {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                            loginError = nil
                        } catch {
                            // Expected while running as a bare SwiftPM binary:
                            // SMAppService needs a real .app bundle (Phase 6
                            // packaging).
                            loginError = error.localizedDescription
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginError {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            Section("Updates") {
                UpdatesRow()
            }
            Section {
                Button("Quit NotchIsland", role: .destructive) {
                    NSApp.terminate(nil)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 340, height: 620)
    }
}

private struct UpdatesRow: View {
    @ObservedObject private var updates: UpdateService

    init() {
        updates = (NSApp.delegate as? AppDelegate)?.viewModel.updates ?? UpdateService()
    }

    var body: some View {
        HStack {
            if let update = updates.update {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Version \(update.version) available")
                        .font(.system(size: 12, weight: .semibold))
                    Text("You have \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Download") { NSWorkspace.shared.open(update.url) }
                    .buttonStyle(.borderedProminent)
            } else {
                Text(updates.checking ? "Checking…" : "You're up to date")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Check") { updates.check() }
                    .disabled(updates.checking)
            }
        }
    }
}
