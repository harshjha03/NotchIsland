import AppKit
import IOKit

/// Now-playing + transport.
///
/// PRIMARY BACKEND — system-wide via the vendored MediaRemote adapter
/// (Vendor/mediaremote-adapter, MIT): the private MediaRemote framework is
/// entitlement-gated since macOS 15.4, but the check gates the *calling
/// process*, so the adapter runs inside Apple-signed `/usr/bin/perl` and
/// streams now-playing JSON for ANY source — browsers, VLC, Music, Spotify.
/// PRIVATE-API SURFACE: Apple may close this in any update; if the helper
/// dies or its resources are missing we fall back automatically to the
/// AppleScript backend (Music + Spotify only, Apple Events / Automation
/// consent). Re-verify the adapter with:
///   /usr/bin/perl Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl \
///     Vendor/mediaremote-adapter/build/MediaRemoteAdapter.framework get
///
/// LAZY PERMISSION: nothing runs until the media widget is enabled in
/// Settings. The system backend needs no permission at all; only the
/// AppleScript fallback triggers Automation prompts.
@MainActor
final class MediaService: ObservableObject {
    struct NowPlaying {
        var bundleID: String
        var title: String
        var artist: String
        var isPlaying: Bool
        var position: Double
        var duration: Double
        var artwork: NSImage?
        /// When `position` was sampled; views extrapolate from it.
        var fetchedAt = Date()

        func position(at date: Date) -> Double {
            let p = position + (isPlaying ? date.timeIntervalSince(fetchedAt) : 0)
            return duration > 0 ? min(max(p, 0), duration) : max(p, 0)
        }
    }

    /// AppleScript fallback players.
    enum Player: String, CaseIterable {
        case music = "Music"
        case spotify = "Spotify"

        var bundleID: String {
            switch self {
            case .music: "com.apple.Music"
            case .spotify: "com.spotify.client"
            }
        }

        static func from(bundleID: String) -> Player? {
            allCases.first { $0.bundleID == bundleID }
        }
    }

    @Published var nowPlaying: NowPlaying?
    /// Fallback mode: every running player with a track (drives the dots).
    /// System mode: just the one system-wide source.
    @Published var available: [NowPlaying] = []
    /// What the collapsed pill shows. In fallback mode: a single playing app
    /// always wins; only when both play does the card selection decide.
    @Published var pill: NowPlaying?

    /// True while the cursor is over the media card (set by the view).
    var swipeArmed = false

    private var enabled = false
    private var timer: Timer?
    /// Grace timer that clears now-playing only after it's been empty a
    /// while, so track-change gaps don't flash the fallback card.
    private var clearTimer: Timer?

    // MARK: System (MediaRemote adapter) state

    private var streamProcess: Process?
    private var streamBuffer = Data()
    private var systemState: [String: Any] = [:]
    private var systemArtwork: NSImage?
    private var systemArtworkKey = ""
    /// Latest track from each backend; merged into `available` (dedupe by
    /// bundle id, system entry wins) so the dots / vertical swipe can cycle
    /// browser ⇄ Music ⇄ Spotify.
    private var systemInfo: NowPlaying?
    private var scriptInfos: [NowPlaying] = []
    /// Every MediaRemote client (adapter `players`), so a browser that
    /// isn't the system now-playing app still gets a dot. Lowest priority.
    private var playerInfos: [NowPlaying] = []
    private var playersInflight = false
    /// Bundles playing at the last recompute; a NEW one starting drops the
    /// play/pause pin so the card follows what you just started.
    private var lastPlaying: Set<String> = []

    // MARK: AppleScript state

    private var selectedBundleID: String?
    private var artworkCache: [String: NSImage] = [:]
    private var artworkInflight: Set<String> = []

    private var swipeAccumX: CGFloat = 0
    private var swipeAccumY: CGFloat = 0
    private var lastSwipeAt: TimeInterval = 0

    private var systemActive: Bool { streamProcess != nil }

    // MARK: Lifecycle

    func setEnabled(_ on: Bool) {
        on ? start() : stop()
    }

    func start() {
        guard !enabled else { return }
        enabled = true
        _ = startSystemStream()  // best effort; browsers etc.
        startPolling()           // Music/Spotify entries for the switcher
    }

    func stop() {
        enabled = false
        timer?.invalidate()
        timer = nil
        clearTimer?.invalidate()
        clearTimer = nil
        if let process = streamProcess {
            streamProcess = nil
            process.standardOutput = nil
            process.terminate()
        }
        streamBuffer = Data()
        systemState = [:]
        systemInfo = nil
        scriptInfos = []
        playerInfos = []
        selectedBundleID = nil
        nowPlaying = nil
        pill = nil
        available = []
        artworkCache = [:]
        artworkInflight = []
    }

    // MARK: System backend

    /// Locate the vendored adapter, in the app bundle (Scripts/run-app.sh
    /// copies it into Resources) or in the repo when run bare.
    private static func adapterPaths() -> (script: String, framework: String)? {
        var bases: [URL] = []
        if let resources = Bundle.main.resourceURL {
            bases.append(resources)
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        bases.append(cwd.appendingPathComponent("Vendor/mediaremote-adapter"))
        for base in bases {
            for (script, framework) in [
                ("mediaremote-adapter.pl", "MediaRemoteAdapter.framework"),
                ("bin/mediaremote-adapter.pl", "build/MediaRemoteAdapter.framework"),
            ] {
                let scriptPath = base.appendingPathComponent(script).path
                let frameworkPath = base.appendingPathComponent(framework).path
                if FileManager.default.fileExists(atPath: scriptPath),
                   FileManager.default.fileExists(atPath: frameworkPath) {
                    return (scriptPath, frameworkPath)
                }
            }
        }
        return nil
    }

    private func startSystemStream() -> Bool {
        guard let paths = Self.adapterPaths() else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [paths.script, paths.framework, "stream", "--debounce=100"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.consumeStream(data) }
            }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.streamDied() }
            }
        }
        do {
            try process.run()
        } catch {
            return false
        }
        streamProcess = process
        return true
    }

    /// Adapter helper died (or Apple closed the loophole) — the AppleScript
    /// backend keeps running on its own.
    private func streamDied() {
        guard streamProcess != nil else { return }  // deliberate stop()
        streamProcess = nil
        systemInfo = nil
        NSLog("MediaService: MediaRemote adapter stream died; AppleScript backend continues")
        recompute()
    }

    private func consumeStream(_ data: Data) {
        streamBuffer.append(data)
        while let newline = streamBuffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = streamBuffer[streamBuffer.startIndex..<newline]
            streamBuffer.removeSubrange(streamBuffer.startIndex...newline)
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any]
            else { continue }
            if obj["diff"] as? Bool == true {
                for (key, value) in payload {
                    if value is NSNull {
                        systemState.removeValue(forKey: key)
                    } else {
                        systemState[key] = value
                    }
                }
            } else {
                systemState = payload.filter { !($0.value is NSNull) }
            }
        }
        publishSystemState()
    }

    private static let isoParser = ISO8601DateFormatter()

    private func publishSystemState() {
        guard let title = systemState["title"] as? String, !title.isEmpty,
              let bundle = systemState["bundleIdentifier"] as? String
        else {
            systemInfo = nil
            recompute()
            return
        }
        let playing = systemState["playing"] as? Bool ?? false
        var position = systemState["elapsedTime"] as? Double ?? 0
        if playing,
           let stamp = systemState["timestamp"] as? String,
           let date = Self.isoParser.date(from: stamp) {
            position += Date().timeIntervalSince(date)
        }
        // Browser helpers report the tab process; the parent is the browser.
        let ownerBundle = systemState["parentApplicationBundleIdentifier"] as? String ?? bundle
        let artist = systemState["artist"] as? String ?? ""
        let duration = systemState["duration"] as? Double ?? 0

        // Decode artwork only when it changes (payloads can carry ~100s KB).
        let artKey = "\(title)|\(artist)|\((systemState["artworkData"] as? String)?.count ?? 0)"
        if artKey != systemArtworkKey {
            systemArtworkKey = artKey
            systemArtwork = (systemState["artworkData"] as? String)
                .flatMap { Data(base64Encoded: $0) }
                .flatMap { NSImage(data: $0) }?
                .downscaled(maxDimension: 320)
        }

        systemInfo = NowPlaying(
            bundleID: ownerBundle,
            title: title,
            artist: artist,
            isPlaying: playing,
            position: min(position, duration > 0 ? duration : position),
            duration: duration,
            artwork: systemArtwork
        )
        // Keep it for when this app drops out of the system slot and only
        // the art-less `players` entry remains.
        if let info = systemInfo, let art = systemArtwork { artworkCache[cacheKey(info)] = art }
        recompute()
    }

    /// Merge both backends and apply selection. System entry wins a
    /// bundle-id collision (richer, event-driven data).
    private func recompute() {
        var infos: [NowPlaying] = []
        if let systemInfo { infos.append(systemInfo) }
        for info in scriptInfos + playerInfos where !infos.contains(where: { $0.bundleID == info.bundleID }) {
            infos.append(info)
        }

        // Track-change gap: skipping makes a player report no track for a
        // fraction of a second. Don't wipe the card (it would flash the
        // battery/stats fallback) — hold the last state briefly, and only
        // clear if it's genuinely gone after a grace window.
        if infos.isEmpty {
            if nowPlaying != nil, clearTimer == nil {
                clearTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { _ in
                    MainActor.assumeIsolated { [weak self] in
                        self?.clearTimer = nil
                        self?.nowPlaying = nil
                        self?.available = []
                        self?.pill = nil
                    }
                }
            }
            return
        }
        clearTimer?.invalidate()
        clearTimer = nil
        available = infos

        if let selected = selectedBundleID, !infos.contains(where: { $0.bundleID == selected }) {
            selectedBundleID = nil
        }
        let playingNow = Set(infos.filter(\.isPlaying).map(\.bundleID))
        if let selected = selectedBundleID,
           playingNow.subtracting(lastPlaying).contains(where: { $0 != selected }) {
            selectedBundleID = nil
        }
        lastPlaying = playingNow
        var best = selectedBundleID.flatMap { sel in infos.first { $0.bundleID == sel } }
            ?? infos.first(where: \.isPlaying)
            ?? infos.first
        if var info = best, info.artwork == nil {
            info.artwork = artwork(for: info)
            best = info
        }
        nowPlaying = best
        updatePill()
    }

    /// One-shot adapter call, e.g. ["send", "2"] or ["seek", "<µs>"].
    /// MediaRemote command ids: 2 toggle, 4 next, 5 previous.
    private func runAdapter(_ args: [String], env: [String: String] = [:]) {
        guard let paths = Self.adapterPaths() else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [paths.script, paths.framework] + args
        process.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try? process.run()
    }

    // MARK: Shared API (views)

    func openPlayer() {
        guard let bundleID = nowPlaying?.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Route transport to the backend that owns the selected source: the
    /// adapter only controls the SYSTEM now-playing app, so a selected
    /// Music/Spotify that isn't the system source goes via AppleScript.
    private var selectionIsSystemSource: Bool {
        systemActive && nowPlaying?.bundleID == systemInfo?.bundleID
    }

    func playPause() {
        // Pin the card to this app: after a pause the system now-playing
        // slot (and so `best`) can hop to another player.
        selectedBundleID = nowPlaying?.bundleID
        transport("playpause", id: 2)
        haptic()
    }

    func next() {
        transport("next track", id: 4)
        haptic()
    }

    func previous() {
        transport("previous track", id: 5)
        haptic()
    }

    func seek(to seconds: Double) {
        guard var np = nowPlaying, np.duration > 0 else { return }
        let target = min(max(seconds, 0), np.duration)
        if selectionIsSystemSource {
            runAdapter(["seek", "\(Int(target * 1_000_000))"])
            // Patch local state so the next poll's publishSystemState()
            // doesn't snap the bar back before the stream diff arrives.
            systemState["elapsedTime"] = target
            systemState["timestamp"] = Self.isoParser.string(from: Date())
        } else if let player = Player.from(bundleID: np.bundleID) {
            runScript("tell application \"\(player.rawValue)\" to set player position to \(target)")
        } else if systemActive {
            // 24 = SeekToPlaybackPosition, position passed via env.
            runAdapter(["send-to", np.bundleID, "24"], env: ["NOTCH_POSITION": "\(target)"])
        } else {
            return
        }
        np.position = target
        np.fetchedAt = Date()
        nowPlaying = np
        haptic()
    }

    /// Two-finger swipes over the media card: horizontal flips between
    /// players, vertical skips tracks.
    func handleScroll(deltaX: CGFloat, deltaY: CGFloat) {
        guard swipeArmed, nowPlaying != nil else { return }
        let now = Date.timeIntervalSinceReferenceDate
        if now - lastSwipeAt < 0.6 {
            swipeAccumX = 0
            swipeAccumY = 0
            return
        }
        swipeAccumX += deltaX
        swipeAccumY += deltaY
        if abs(swipeAccumX) >= 40, abs(swipeAccumX) > abs(swipeAccumY) {
            cyclePlayer(by: swipeAccumX < 0 ? 1 : -1)
            resetSwipe(at: now)
        } else if abs(swipeAccumY) >= 40 {
            swipeAccumY < 0 ? next() : previous()
            resetSwipe(at: now)
        }
    }

    private func resetSwipe(at time: TimeInterval) {
        swipeAccumX = 0
        swipeAccumY = 0
        lastSwipeAt = time
    }

    func cyclePlayer(by step: Int = 1) {
        guard available.count > 1, let current = nowPlaying?.bundleID,
              let index = available.firstIndex(where: { $0.bundleID == current })
        else { return }
        let n = available.count
        select(bundleID: available[((index + step) % n + n) % n].bundleID)
    }

    func select(bundleID: String) {
        guard available.contains(where: { $0.bundleID == bundleID }) else { return }
        selectedBundleID = bundleID
        recompute()
        haptic()
    }

    // MARK: AppleScript fallback backend

    private func startPolling() {
        guard timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.poll() }
        }
    }

    /// The island's expanded state (wired by the view model).
    var isIslandExpanded: (() -> Bool)?

    /// Immediate refresh when the island opens (the collapsed pause below
    /// means script data may be stale at that moment).
    func pollNow() {
        guard enabled else { return }
        poll()
    }

    private func poll() {
        // AppleScript queries are the dominant idle cost, and while the
        // island is COLLAPSED their only consumer (the player switcher) is
        // invisible — the pill runs off the adapter stream. Pause them,
        // but ONLY while the adapter is alive: in fallback mode AppleScript
        // is the sole source and must keep the pill live.
        if systemActive, isIslandExpanded?() == false {
            // A playing non-system app can feed the pill; keep its entry
            // fresh (so a closed tab drops out). Idle otherwise.
            if playerInfos.contains(where: \.isPlaying) { pollPlayers() }
            publishSystemState()  // cheap position/pill refresh, no scripts
            return
        }
        var infos: [NowPlaying] = []
        for player in Player.allCases where isRunning(player) {
            if let info = query(player) { infos.append(info) }
        }
        scriptInfos = infos
        if systemActive {
            pollPlayers()
            publishSystemState()  // refresh position estimate + recompute
        } else {
            recompute()
        }
    }

    /// Off the main thread: spawns perl (~100 ms). Results land on the
    /// next recompute. ponytail: polled with the 1.5 s timer while
    /// expanded, or collapsed while one of its entries plays.
    /// expanded (the dots are the only consumer); no artwork — the per-player
    /// info doesn't carry it, so non-system browsers show the app icon.
    private func pollPlayers() {
        guard !playersInflight, let paths = Self.adapterPaths() else { return }
        playersInflight = true
        Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = [paths.script, paths.framework, "players"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            try? process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let entries = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
            let infos = entries.compactMap { e -> NowPlaying? in
                guard let bundle = e["bundleIdentifier"] as? String,
                      let title = e["title"] as? String else { return nil }
                let playing = (e["playing"] as? NSNumber)?.boolValue ?? false
                let duration = (e["duration"] as? NSNumber)?.doubleValue ?? 0
                var position = (e["elapsedTime"] as? NSNumber)?.doubleValue ?? 0
                if playing, let stamp = (e["timestamp"] as? NSNumber)?.doubleValue {
                    position += Date().timeIntervalSince1970 - stamp
                }
                return NowPlaying(bundleID: bundle, title: title,
                                  artist: e["artist"] as? String ?? "", isPlaying: playing,
                                  position: duration > 0 ? min(position, duration) : position,
                                  duration: duration)
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.playersInflight = false
                guard self.enabled else { return }
                self.playerInfos = infos
                self.recompute()
            }
        }
    }

    private func updatePill() {
        let playing = available.filter(\.isPlaying)
        guard !playing.isEmpty else {
            pill = nil
            return
        }
        var track = (nowPlaying?.isPlaying == true) ? nowPlaying! : playing[0]
        // Hide the pill only while the MEDIA SOURCE itself is fullscreen
        // (watching a video); other apps' fullscreen (editor, etc.) keeps it.
        guard !Self.appIsFullscreen(bundleID: track.bundleID) else {
            pill = nil
            return
        }
        if track.artwork == nil {
            track.artwork = artwork(for: track)
        }
        pill = track
    }

    /// True when a window OF THE GIVEN APP covers the main screen (i.e. the
    /// media source is showing fullscreen video). Window bounds via
    /// CGWindowList need no permission — only titles/content are gated
    /// behind Screen Recording.
    /// ponytail: main-display only; per-screen logic if multi-monitor matters.
    private static func appIsFullscreen(bundleID: String) -> Bool {
        guard let screen = NSScreen.main else { return false }
        let sf = screen.frame
        let pids = Set(
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .map(\.processIdentifier))
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]]
        else { return false }
        for window in list {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? Int32, pids.contains(pid),
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }
            // Fullscreen content may letterbox below the notch, so allow the
            // safe-area strip to be uncovered.
            if bounds.width >= sf.width - 2,
               bounds.height >= sf.height - screen.safeAreaInsets.top - 2 {
                return true
            }
        }
        return false
    }

    private func isRunning(_ player: Player) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty
    }

    private func query(_ player: Player) -> NowPlaying? {
        // Spotify reports duration in ms, Music in seconds.
        let durationExpr = player == .spotify
            ? "(((duration of current track) / 1000) as text)"
            : "((duration of current track) as text)"
        let script = """
            tell application "\(player.rawValue)"
                if player state is stopped then return ""
                return (name of current track) & "|~|" & (artist of current track) \
            & "|~|" & (player position as text) & "|~|" & \(durationExpr) \
            & "|~|" & ((player state is playing) as text)
            end tell
            """
        guard let raw = runScript(script), !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "|~|")
        guard parts.count == 5 else { return nil }
        return NowPlaying(
            bundleID: player.bundleID,
            title: parts[0],
            artist: parts[1],
            isPlaying: parts[4] == "true",
            position: Self.number(parts[2]),
            duration: Self.number(parts[3]),
            artwork: nil
        )
    }

    private func cacheKey(_ info: NowPlaying) -> String {
        "\(info.bundleID)|\(info.title)|\(info.artist)"
    }

    /// Per-track artwork cache for the fallback backend. Music hands over
    /// bytes via Apple Events; Spotify only exposes an HTTPS URL to its CDN,
    /// so that one is downloaded (user-sanctioned network exception).
    private func artwork(for info: NowPlaying) -> NSImage? {
        let key = cacheKey(info)
        if let cached = artworkCache[key] { return cached }
        if artworkCache.count > 8 { artworkCache = [:] }  // ponytail: crude cap
        switch Player.from(bundleID: info.bundleID) {
        case .music:
            var error: NSDictionary?
            let script = NSAppleScript(
                source: "tell application \"Music\" to get data of artwork 1 of current track")
            if let desc = script?.executeAndReturnError(&error), error == nil,
               let image = NSImage(data: desc.data)?.downscaled(maxDimension: 320) {
                artworkCache[key] = image
                return image
            }
        case .spotify:
            guard !artworkInflight.contains(key),
                  let urlString = runScript("tell application \"Spotify\" to artwork url of current track"),
                  let url = URL(string: urlString)
            else { break }
            artworkInflight.insert(key)
            Task { [weak self] in
                let image = (try? await URLSession.shared.data(from: url))
                    .flatMap { NSImage(data: $0.0) }
                guard let self else { return }
                self.artworkInflight.remove(key)
                guard let image = image?.downscaled(maxDimension: 320) else { return }
                self.artworkCache[key] = image
                if var np = self.nowPlaying, self.cacheKey(np) == key {
                    np.artwork = image
                    self.nowPlaying = np
                }
                if var track = self.pill, self.cacheKey(track) == key {
                    track.artwork = image
                    self.pill = track
                }
            }
        case nil:
            break
        }
        return nil
    }

    private func transport(_ command: String, id: Int) {
        guard let bundleID = nowPlaying?.bundleID else { return }
        let player = Player.from(bundleID: bundleID)
        // Adapter alive: address the app by bundle id (`send-to`). A plain
        // `send` goes to whatever is system now-playing at that instant,
        // which after a pause may already be a different app. Music/Spotify
        // outside the system slot keep their direct AppleScript control.
        if systemActive, player == nil || selectionIsSystemSource {
            runAdapter(["send-to", bundleID, "\(id)"])
            Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { _ in
                MainActor.assumeIsolated { [weak self] in self?.pollPlayers() }
            }
            return
        }
        guard let player else { return }
        runScript("tell application \"\(player.rawValue)\" to \(command)")
        // Don't poll immediately — that reads the mid-skip gap (empty track)
        // and makes the card stutter. Refresh after the player has resolved
        // the next track; the grace timer holds the old state until then.
        for delay in [0.35, 0.9] {
            Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
                MainActor.assumeIsolated { [weak self] in
                    guard let self, self.enabled else { return }
                    self.poll()
                }
            }
        }
    }

    @discardableResult
    private func runScript(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            // -1743 = Automation consent denied for the responsible process.
            NSLog("MediaService AppleScript error: %@", error)
            return nil
        }
        return result?.stringValue
    }

    /// AppleScript renders numbers with the user's locale decimal separator.
    private static func number(_ s: String) -> Double {
        Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    private func haptic() {
        if Self.actuate() { return }
        // .now, not .default — deferred haptics get silently dropped when
        // triggered from inside an active scroll gesture.
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    /// Stronger click straight from the Force Touch actuator (the public
    /// NSHapticFeedbackManager has no intensity). PRIVATE API
    /// (MultitouchSupport, as used by HapticKey); false → caller falls back.
    /// Every Force Touch trackpad clicks (built-in + Magic Trackpad) — we
    /// can't tell which one the finger is on. Actuation 6 = strongest preset.
    private static let actuators: [UnsafeMutableRawPointer] = {
        typealias Create = @convention(c) (UInt64) -> Unmanaged<AnyObject>?
        typealias Open = @convention(c) (UnsafeMutableRawPointer) -> Int32
        guard let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let createSym = dlsym(lib, "MTActuatorCreateFromDeviceID"),
              let openSym = dlsym(lib, "MTActuatorOpen")
        else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [UnsafeMutableRawPointer] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func prop(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard prop("ActuationSupported") as? Bool == true,
                  let id = (prop("Multitouch ID") as? NSNumber)?.uint64Value,
                  let ref = unsafeBitCast(createSym, to: Create.self)(id)
            else { continue }
            let ptr = ref.toOpaque()  // retained for app lifetime
            if unsafeBitCast(openSym, to: Open.self)(ptr) == 0 { result.append(ptr) }
        }
        return result
    }()

    private static func actuate() -> Bool {
        typealias Actuate = @convention(c) (UnsafeMutableRawPointer, Int32, UInt32, Float, Float) -> Int32
        guard !actuators.isEmpty,
              let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let sym = dlsym(lib, "MTActuatorActuate")
        else { return false }
        let actuate = unsafeBitCast(sym, to: Actuate.self)
        return actuators.map { actuate($0, 6, 0, 0, 0) == 0 }.contains(true)
    }
}
