import AppKit
import AVFoundation
import ScreenCaptureKit

/// Picture-in-picture: live-mirrors another app's window into the island
/// via ScreenCaptureKit (Screen Recording permission, requested lazily —
/// the first time the PiP tab loads its window list).
///
/// View-only by design: we render pixels; clicks can't be forwarded into
/// the source app. Frames stop while the source window is minimized.
@MainActor
final class PiPService: NSObject, ObservableObject {
    struct WindowChoice: Identifiable, Equatable {
        let id: CGWindowID
        let label: String
    }

    @Published var isActive = false
    /// Width / height of the mirrored content, for the card's aspect ratio.
    @Published var aspect: CGFloat = 16.0 / 9.0
    /// Mirrorable windows for the in-island picker menu.
    @Published var choices: [WindowChoice] = []
    @Published var accessDenied = false

    /// Bundle id of the app currently being mirrored (nil when inactive).
    private(set) var mirroredBundleID: String?

    /// The island's expanded state (wired by the view model) so a mirror
    /// started while collapsed pauses immediately instead of capturing
    /// invisibly at 30fps.
    var isIslandExpanded: (() -> Bool)?

    /// Real video-player layer — frames are enqueued as CMSampleBuffers.
    /// (A plain CALayer + IOSurface goes STALE: SCK recycles the same
    /// surface objects, so CoreAnimation never re-uploads and you get a
    /// static first frame.) nonisolated(unsafe): enqueue is thread-safe and
    /// called from the capture queue.
    nonisolated(unsafe) let layer = AVSampleBufferDisplayLayer()

    private var stream: SCStream?
    private var paused = false
    private var scanTimer: Timer?

    /// User-Stop suppression, targeted: only the stopped source's bundle id
    /// is blocked from auto re-grab; it clears when that target disappears,
    /// its call ends, or the user starts any mirror themselves. Stream-error
    /// stops do NOT suppress (auto-recovery relies on retrying).
    private var suppressedBundleID: String?
    /// Auto-mirror gives up on a bundle after this many failed window hunts
    /// (reset when its call ends) so a filter miss doesn't refetch forever.
    private var autoMirrorFailures: [String: Int] = [:]
    private static let maxAutoMirrorFailures = 5

    override init() {
        super.init()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
    }

    /// Call ended for `bundleID` — lift its suppression and failure count.
    func clearSuppression(ifTarget bundleID: String) {
        if suppressedBundleID == bundleID { suppressedBundleID = nil }
        autoMirrorFailures[bundleID] = nil
    }

    // MARK: Shared window enumeration

    /// One XPC fetch serves all 3s consumers (auto-grab scan + tab refresh)
    /// via a short cache instead of duplicate enumerations.
    private var cachedContent: (at: Date, content: SCShareableContent)?

    private func shareableContent() async -> SCShareableContent? {
        if let cached = cachedContent, Date().timeIntervalSince(cached.at) < 2.5 {
            return cached.content
        }
        guard let content = try? await SCShareableContent
            .excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return nil }
        cachedContent = (Date(), content)
        return content
    }

    /// SCWindow.title is often EMPTY for Catalyst child windows (WhatsApp's
    /// call window) — CGWindowList reports the real name. Merge by window id.
    private static func cgTitles() -> [CGWindowID: String] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID)
            as? [[String: Any]] else { return [:] }
        var titles: [CGWindowID: String] = [:]
        for window in list {
            if let number = window[kCGWindowNumber as String] as? Int,
               let name = window[kCGWindowName as String] as? String, !name.isEmpty {
                titles[CGWindowID(number)] = name
            }
        }
        return titles
    }

    private static func title(of window: SCWindow, in titles: [CGWindowID: String]) -> String {
        let sc = window.title ?? ""
        return sc.isEmpty ? (titles[window.windowID] ?? "") : sc
    }

    /// ponytail: English titles only — localized systems ("Bild-in-Bild",
    /// "Videoanruf") won't match; add locale terms here (single site) if
    /// that ever matters.
    private static func isPiPTitle(_ title: String) -> Bool {
        let t = title.lowercased()
        return t.contains("picture in picture") || t.contains("picture-in-picture")
    }

    private static func isCallTitle(_ title: String) -> Bool {
        title.lowercased().contains("call")
    }

    /// Apps that ALWAYS title their call windows ("… WhatsApp video call"):
    /// an untitled window there is a chat, never a call — don't fall back to
    /// it. Other apps (FaceTime, Zoom) keep the largest-window fallback.
    private static let callTitledAppIDs: Set<String> = ["net.whatsapp.WhatsApp"]

    /// One shared app list with call detection — the picker and auto-mirror
    /// must agree on what counts as a call app.
    private static var callAppIDs: [String] { CallDetectionService.knownApps.map(\.id) }

    private static let browserIDs: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox",
        "com.microsoft.edgemac", "company.thebrowser.Browser",
        "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
    ]

    private static func browserRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            guard let id = $0.bundleIdentifier else { return false }
            return browserIDs.contains(id)
        }
    }

    // MARK: Browser-PiP auto-grab

    /// True "video extraction" from a tab only exists inside the browser —
    /// its native Picture-in-Picture window is rendered on every Space and
    /// never freezes. So: user hits PiP in the browser, we detect that
    /// window by title and mirror it automatically.
    func startAutoGrab() {
        guard scanTimer == nil else { return }
        scanTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.scanForBrowserPiP() }
        }
    }

    func stopAutoGrab() {
        scanTimer?.invalidate()
        scanTimer = nil
    }

    private func scanForBrowserPiP() {
        // Idle-cost gates, cheapest first: never prompt, never fetch when no
        // browser is even running, never fetch while already mirroring.
        guard !isActive,
              Self.browserRunning(),
              CGPreflightScreenCaptureAccess()
        else { return }
        Task {
            guard let content = await self.shareableContent() else { return }
            let cgTitles = Self.cgTitles()
            let pipWindows = content.windows.filter { win in
                Self.isPiPTitle(Self.title(of: win, in: cgTitles))
            }
            if let suppressed = self.suppressedBundleID,
               !pipWindows.contains(where: { $0.owningApplication?.bundleIdentifier == suppressed }) {
                self.suppressedBundleID = nil  // stopped target is gone
            }
            guard !self.isActive,  // re-check after the await
                  let window = pipWindows.first(where: {
                      $0.owningApplication?.bundleIdentifier != self.suppressedBundleID
                  })
            else { return }
            self.mirror(window)
        }
    }

    /// Mirror a specific app's biggest call-like window (video calls).
    func mirrorApp(bundleID: String, userInitiated: Bool = false) {
        if userInitiated {
            suppressedBundleID = nil
            autoMirrorFailures[bundleID] = nil
        } else {
            guard bundleID != suppressedBundleID,
                  autoMirrorFailures[bundleID, default: 0] < Self.maxAutoMirrorFailures
            else { return }
        }
        Task {
            guard let content = await self.shareableContent() else { return }
            let candidates = content.windows.filter {
                $0.owningApplication?.bundleIdentifier == bundleID
                    && $0.windowLayer <= 3  // WhatsApp call windows use layer 3
                    && $0.frame.width > 200 && $0.frame.height > 150
            }
            // Prefer the actual call window ("… WhatsApp video call") over
            // the main chat window.
            let cgTitles = Self.cgTitles()
            let callLike = candidates.filter {
                Self.isCallTitle(Self.title(of: $0, in: cgTitles))
            }
            var pool = callLike.isEmpty && !Self.callTitledAppIDs.contains(bundleID)
                ? candidates : callLike
            // Prefer on-screen windows — apps like FaceTime keep stale
            // hidden windows around that mirror as frozen/black.
            let onScreen = pool.filter(\.isOnScreen)
            if !onScreen.isEmpty { pool = onScreen }
            guard !self.isActive || userInitiated,  // re-check after the await
                  let window = pool.max(by: {
                      $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
                  })
            else {
                if !userInitiated {
                    self.autoMirrorFailures[bundleID, default: 0] += 1
                }
                return
            }
            self.autoMirrorFailures[bundleID] = nil
            self.mirror(window)
        }
    }

    private func mirror(_ window: SCWindow) {
        mirroredBundleID = window.owningApplication?.bundleIdentifier
        aspect = window.frame.width / max(window.frame.height, 1)
        start(filter: SCContentFilter(desktopIndependentWindow: window))
    }

    // MARK: Switcher list

    /// Refresh the switcher list: call-app windows and browser PiP windows.
    /// `prompting: true` (the PiP tab, a user action) may trigger the
    /// one-time Screen Recording prompt; background callers never do.
    func refreshWindows(prompting: Bool = false) {
        guard prompting || CGPreflightScreenCaptureAccess() else {
            accessDenied = true
            return
        }
        Task {
            guard let content = await self.shareableContent() else {
                self.accessDenied = true
                self.choices = []
                return
            }
            var choices: [WindowChoice] = []
            var map: [CGWindowID: SCWindow] = [:]
            var callWindows: [String: [(SCWindow, String)]] = [:]  // bundleID → (window, appName)
            let cgTitles = Self.cgTitles()
            for window in content.windows {
                guard let app = window.owningApplication else { continue }
                let title = Self.title(of: window, in: cgTitles)
                if Self.isPiPTitle(title) {
                    choices.append(WindowChoice(
                        id: window.windowID, label: "\(app.applicationName) video"))
                    map[window.windowID] = window
                } else if Self.callAppIDs.contains(app.bundleIdentifier),
                          // WhatsApp call windows sit on layer 3, not 0.
                          window.windowLayer <= 3,
                          window.frame.width > 180, window.frame.height > 120 {
                    callWindows[app.bundleIdentifier, default: []]
                        .append((window, app.applicationName))
                }
            }
            // Call windows are titled "… WhatsApp video call"; the main
            // window is titled like the app (with an invisible Unicode
            // prefix, so never compare titles for equality). If any window
            // mentions "call", offer only those.
            for (bundleID, windows) in callWindows {
                let inCall = windows.filter { window, _ in
                    Self.isCallTitle(Self.title(of: window, in: cgTitles))
                }
                if inCall.isEmpty, Self.callTitledAppIDs.contains(bundleID) { continue }
                // FaceTime exposes several same-titled windows — dedupe by
                // size, prefer on-screen ones, and label ambiguous entries
                // with their size so they're distinguishable.
                var kept: [(SCWindow, String)] = []
                var sizes = Set<String>()
                for (window, appName) in (inCall.isEmpty ? windows : inCall)
                    .sorted(by: { $0.0.isOnScreen && !$1.0.isOnScreen }) {
                    let sizeKey = "\(Int(window.frame.width))x\(Int(window.frame.height))"
                    guard !sizes.contains(sizeKey) else { continue }
                    sizes.insert(sizeKey)
                    kept.append((window, appName))
                }
                for (window, appName) in kept {
                    let title = Self.title(of: window, in: cgTitles)
                    var label = Self.isCallTitle(title)
                        ? "\(appName) — \(String(title.prefix(24)))"
                        : appName
                    if kept.count > 1, !label.contains("—") {
                        label += " (\(Int(window.frame.width))×\(Int(window.frame.height)))"
                    }
                    choices.append(WindowChoice(id: window.windowID, label: label))
                    map[window.windowID] = window
                }
            }
            // Avoid publish storms re-rendering an unchanged menu.
            if choices != self.choices { self.choices = choices }
            self.scWindows = map
            self.accessDenied = false
        }
    }

    private var scWindows: [CGWindowID: SCWindow] = [:]

    func select(_ id: CGWindowID) {
        guard let window = scWindows[id] else { return }
        suppressedBundleID = nil
        mirror(window)
    }

    // MARK: Stream lifecycle

    /// `userInitiated: true` (the Stop button) suppresses auto re-grab of
    /// the stopped source; error/teardown stops don't, so auto-recovery
    /// (call window recreated mid-call) keeps working.
    func stop(userInitiated: Bool = false) {
        if userInitiated {
            suppressedBundleID = mirroredBundleID
        }
        isActive = false
        paused = false
        mirroredBundleID = nil
        layer.flushAndRemoveImage()
        teardownStream()
    }

    /// Pause capture while the island is collapsed (nothing to render);
    /// resume on expand. Keeps idle cost at zero.
    func setPaused(_ pause: Bool) {
        guard isActive, pause != paused, let stream else { return }
        paused = pause
        enqueueCapture { [pause] in
            if pause {
                try? await stream.stopCapture()
            } else {
                try? await stream.startCapture()
            }
        }
    }

    private func start(filter: SCContentFilter) {
        teardownStream()
        let rect = filter.contentRect
        guard rect.width > 0, rect.height > 0 else { return }

        let config = SCStreamConfiguration()
        // Small target — the island card is tiny; cap at 640px wide.
        let scale = min(CGFloat(filter.pointPixelScale), 640 / rect.width)
        config.width = max(Int(rect.width * scale), 64)
        config.height = max(Int(rect.height * scale), 64)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 3
        config.showsCursor = false

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try? stream.addStreamOutput(self, type: .screen,
                                    sampleHandlerQueue: DispatchQueue(label: "notchisland.pip"))
        self.stream = stream
        paused = false
        isActive = true
        layer.flush()
        enqueueCapture { try? await stream.startCapture() }
        // Mirror started while the island is collapsed → pause right away.
        if isIslandExpanded?() == false {
            setPaused(true)
        }
    }

    private func teardownStream() {
        guard let stream else { return }
        self.stream = nil
        enqueueCapture { try? await stream.stopCapture() }
    }

    /// All start/stopCapture calls run strictly in order — fire-and-forget
    /// Tasks raced (a stopCapture could land after the next startCapture,
    /// freezing a stream the UI believes is live).
    private var captureQueue: Task<Void, Never>?

    private func enqueueCapture(_ op: @escaping () async -> Void) {
        let previous = captureQueue
        captureQueue = Task {
            await previous?.value
            await op()
        }
    }
}

extension PiPService: SCStreamDelegate, SCStreamOutput {
    nonisolated func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType
    ) {
        guard type == .screen, sampleBuffer.isValid,
              sampleBuffer.imageBuffer != nil
        else { return }
        // SCK also emits .idle/.blank frames without new content — only
        // enqueue complete ones or the display layer errors out.
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
                  sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let statusRaw = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: statusRaw) == .complete
        else { return }
        // Render each frame as it arrives (no timebase needed).
        if let mutable = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer, createIfNecessary: true) as? NSArray,
           let first = mutable.firstObject as? NSMutableDictionary {
            first[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        if layer.status == .failed {
            layer.flush()
        }
        layer.sampleBufferRenderer.enqueue(sampleBuffer)
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        // Source window closed (or capture revoked) — clear the card.
        // NOT user-initiated: auto paths may re-mirror (recovery).
        nonisolated(unsafe) let stream = stream
        Task { @MainActor in
            if self.stream === stream { self.stop() }
        }
    }
}
