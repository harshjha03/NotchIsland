import ServiceManagement
import SwiftUI

struct SettingsView: View {
    /// Explicit dependency — the old (NSApp.delegate as? AppDelegate)
    /// reach-through failed silently if the cast ever broke.
    let viewModel: IslandViewModel

    @AppStorage(WidgetKey.media) private var media = false
    @AppStorage(WidgetKey.battery) private var battery = true
    @AppStorage(WidgetKey.stats) private var stats = true
    @AppStorage(WidgetKey.tray) private var tray = true
    @AppStorage(WidgetKey.mirror) private var mirror = true
    @AppStorage(WidgetKey.devices) private var devices = true
    @AppStorage(WidgetKey.pip) private var pip = true
    @AppStorage(WidgetKey.calls) private var calls = true
    @AppStorage(WidgetKey.headsetGuard) private var headsetGuard = true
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
                        viewModel.media.setEnabled(enable)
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
                Toggle("Picture in picture", isOn: $pip)
                    .onChange(of: pip) { _, enable in
                        if enable {
                            viewModel.pip.startAutoGrab()
                        } else {
                            viewModel.pip.stopAutoGrab()
                            viewModel.pip.stop()
                            // The unpin control lives in the PiP tab — never
                            // strand a pinned island with the tab hidden.
                            viewModel.isPinned = false
                        }
                    }
                if pip {
                    Text("Mirror any window into the island (needs Screen Recording). Browser PiP windows are grabbed automatically. Pin (📌) keeps it open.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Call detection", isOn: $calls)
                    .onChange(of: calls) { _, enable in
                        viewModel.calls.setEnabled(enable)
                    }
                if calls {
                    Text("Shows a call pill when a known app uses the camera/mic; video calls mirror into the island automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Keep Bluetooth audio in music quality", isOn: $headsetGuard)
                    .onChange(of: headsetGuard) { _, enable in
                        viewModel.headsetGuard.setEnabled(enable)
                    }
                if headsetGuard {
                    Text("When an app holds your headphones' mic without recording (music turns to phone-call quality), switch the input back to the Mac's mic.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Weather", isOn: $weather)
                    .onChange(of: weather) { _, enable in
                        viewModel.weather.setEnabled(enable)
                    }
                if weather {
                    Text("Asks for location; fetches from open-meteo.com — the app's only network call.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Volume HUD at the notch", isOn: $volumeHUD)
                    .onChange(of: volumeHUD) { _, enable in
                        viewModel.volumeHUD.setEnabled(enable)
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
                        viewModel.clipboard.setEnabled(enable)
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
                UpdatesRow(updates: viewModel.updates)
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
    @ObservedObject var updates: UpdateService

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
