import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let viewModel = IslandViewModel()
    private var panel: IslandPanel?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Launched straight from the disk image → install silently:
        // copy to /Applications, relaunch there, eject the image.
        if installFromDiskImage() { return }

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "capsule.fill",
            accessibilityDescription: "NotchIsland"
        )
        let menu = NSMenu()
        menu.addItem(
            NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        )
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(title: "Quit NotchIsland", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        )
        statusItem.menu = menu
        self.statusItem = statusItem

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(placePanel),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        placePanel()

        // Media widget is opt-in (its first Apple Event triggers the
        // Automation prompt); resume polling only if previously enabled.
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: WidgetKey.media) {
            viewModel.media.start()
        }
        // Volume HUD is permission-free; default on.
        if defaults.object(forKey: WidgetKey.volumeHUD) as? Bool ?? true {
            viewModel.volumeHUD.start()
        }
        // Clipboard history captures continuously while enabled; focus and
        // notification mirroring only poll while the island is open (wired
        // to view lifetime, nothing to start here).
        if defaults.bool(forKey: WidgetKey.clipboard) {
            viewModel.clipboard.setEnabled(true)
        }
        if defaults.bool(forKey: WidgetKey.weather) {
            viewModel.weather.setEnabled(true)
        }
        viewModel.updates.check()
        if defaults.object(forKey: WidgetKey.pip) as? Bool ?? true {
            viewModel.pip.startAutoGrab()  // no-ops without Screen Recording
        }
        if defaults.object(forKey: WidgetKey.calls) as? Bool ?? true {
            viewModel.calls.setEnabled(true)
        }
        if defaults.object(forKey: WidgetKey.headsetGuard) as? Bool ?? true {
            viewModel.headsetGuard.setEnabled(true)
        }
    }

    /// (Re)create the panel on the current main screen. Called at launch and
    /// whenever displays are added/removed/rearranged.
    @objc private func placePanel() {
        panel?.close()
        // The fresh panel starts collapsed and click-transparent; stale
        // expanded/pinned state would render an expanded island whose
        // window ignores every click (dead ghost after display changes).
        viewModel.isPinned = false
        viewModel.isExpanded = false
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            panel = nil
            return
        }
        let panel = IslandPanel(screen: screen, viewModel: viewModel)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    /// Returns true if an install was started (the app will terminate).
    private func installFromDiskImage() -> Bool {
        let bundlePath = Bundle.main.bundlePath
        guard bundlePath.hasPrefix("/Volumes/") else { return false }
        let destination = "/Applications/NotchIsland.app"
        do {
            if FileManager.default.fileExists(atPath: destination) {
                try FileManager.default.removeItem(atPath: destination)
            }
            try FileManager.default.copyItem(atPath: bundlePath, toPath: destination)
        } catch {
            let failure = NSAlert()
            failure.messageText = "Couldn't copy to Applications"
            failure.informativeText = error.localizedDescription
            failure.runModal()
            return false
        }
        // Relaunch the installed copy and eject the image after we exit.
        let volume = "/Volumes/" + bundlePath.dropFirst("/Volumes/".count).split(separator: "/")[0]
        let handoff = Process()
        handoff.executableURL = URL(fileURLWithPath: "/bin/sh")
        handoff.arguments = ["-c", "sleep 1; open '\(destination)'; hdiutil detach '\(volume)' -force"]
        try? handoff.run()
        NSApp.terminate(nil)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Reap the MediaRemote adapter helper (perl) so it doesn't outlive us.
        viewModel.media.stop()
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 340, height: 280),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "NotchIsland Settings"
            window.contentView = NSHostingView(rootView: SettingsView(viewModel: viewModel))
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
