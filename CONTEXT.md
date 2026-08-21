# NotchIsland — Product & Engineering Context

A single, exhaustive reference for this product: what it is, how every piece
works, why each decision was made, and where the bodies are buried. Written so
a new engineer (or a fresh AI session) can pick it up cold.

---

## 1. What it is

**NotchIsland** turns the MacBook notch into an interactive Dynamic Island — a
black overlay hugging the hardware notch that expands on hover into a
control-center panel (media, device/audio switching, file tray, clipboard,
camera mirror, weather, volume HUD). Native macOS, menu-bar-only (no Dock
icon), non-sandboxed, personal-use / direct-distribution.

- **Bundle id:** `com.harshjha.NotchIsland`
- **Version:** 0.1.0
- **Platform:** macOS 15+ (built/tested on macOS 26 era), Apple Silicon (arm64).
- **Language/toolchain:** Swift 6 (strict concurrency), SwiftUI + AppKit,
  SwiftPM executable (no Xcode project).
- **Repo:** https://github.com/harshjha03/NotchIsland (public, MIT).
- **Release:** https://github.com/harshjha03/NotchIsland/releases/tag/v0.1.0
  (`NotchIsland.dmg` attached).
- **Idle cost:** ~0% CPU collapsed; ~100MB RSS (SwiftUI/AppKit baseline).

### Hard constraints (never violate)
1. **Non-sandboxed.** Event taps, CoreAudio, subprocesses, private DB reads are
   sandbox-incompatible. Do not enable App Sandbox.
2. **Lazy permissions.** Never request a permission at launch. Each is requested
   only when the user first enables the widget that needs it.
3. **Never render *under* the physical notch.** macOS reserves that region. Draw
   the black shape *around and below* the cutout so it merges. Non-notched
   displays get a centered floating capsule.
4. **Near-zero idle cost.** No perpetual animation, no tight polling. Pollers run
   only while their widget/panel is visible.
5. **Privacy is load-bearing.** Clipboard skips concealed/transient (password)
   items. Only two network calls exist (weather + Spotify art). No analytics,
   no telemetry, nothing persisted off `UserDefaults`.

---

## 2. Repository layout

```
Notch-Island/
  NotchIsland.dmg          ← the installer (double-click app inside to install)
  README.md                ← user-facing: install, features, permissions, troubleshooting
  CONTEXT.md               ← this file
  LICENSE                  ← MIT (Harsh Jha)
  Source/
    Package.swift          ← SwiftPM manifest; embeds Info.plist via -sectcreate
    Info.plist             ← bundle identity + TCC usage strings
    Assets/AppIcon.icns    ← island app icon (night sky, palm, moon)
    Scripts/
      run-app.sh           ← dev: build + bundle + ad-hoc sign + launch
      package.sh           ← release: build + bundle + sign + styled DMG (+ notarize)
      dmg-background.png    ← generated DMG window background art
    Sources/NotchIsland/
      App/main.swift            ← NSApplication bootstrap, AppDelegate, status item, settings window, DMG self-install
      Overlay/IslandPanel.swift ← the NSPanel, geometry, hover/scroll input (HoverView)
      ViewModels/IslandViewModel.swift ← single source of truth; owns all services
      Views/
        IslandView.swift    ← the black shape; collapsed pill / volume HUD / expanded content switch
        ExpandedView.swift  ← all expanded UI: tabs, cards, every widget view
        SettingsView.swift  ← settings window form
      Services/             ← one ObservableObject per capability (see §6)
    Vendor/mediaremote-adapter/ ← MIT, github.com/ungive/mediaremote-adapter (system-wide now-playing)
```

`.gitignore` excludes `.build/`, the adapter's `build/`, `*.dmg`, `.DS_Store`,
`.vscode/`, `.claude/`. The DMG is distributed via GitHub Releases, not committed.

Source is ~2,535 lines of Swift. Largest files: `ExpandedView.swift` (635),
`MediaService.swift` (545).

---

## 3. Architecture

- **`IslandPanel: NSPanel`** — the overlay surface. Borderless,
  `.nonactivatingPanel`, level `.mainMenu + 3`,
  `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]`,
  clear background, no shadow, not opaque. Always sized to the *expanded* bounds;
  the black shape inside animates — the window frame never animates.
- **`IslandViewModel: ObservableObject`** — the single source of UI truth. Owns
  every service as a `let`. Holds `@Published var isExpanded`. Views observe the
  view model and/or individual services.
- **Services** — one `@MainActor final class …: ObservableObject` per capability,
  independent of each other, composed by the view model.
- **Views** — SwiftUI, hosted in the panel via `NSHostingView`. Rendered in a
  forced `.dark` color scheme.
- **AppDelegate** — `NSApp.setActivationPolicy(.accessory)` (no Dock icon),
  status item, settings window, screen-reconfiguration handling, DMG self-install.
- **Persistence** — `@AppStorage` / `UserDefaults`, keys under `WidgetKey`
  (`widget.*`, `appearance.*`). Launch-at-login via `SMAppService.mainApp`.

Everything UI is `@MainActor`. Swift 6 strict concurrency: background work uses
`Task.detached` / `DispatchQueue.global`, hops back with
`MainActor.assumeIsolated` inside main-thread callbacks (event monitors, CoreAudio
listener blocks registered on `.main`, Process readability handlers dispatched to
main).

---

## 4. The overlay window & geometry (`IslandPanel.swift`)

### Geometry
- **Notched screen** (`screen.safeAreaInsets.top > 0` and both
  `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` present): collapsed size =
  `(screenWidth − leftAux.width − rightAux.width + 8, safeAreaInsets.top)`. The
  `+8` (`widthOverhang`) makes the black merge with the cutout without a seam.
  Height is exactly the notch height (no vertical overhang — tuned to
  pixel-perfect on the user's M5).
- **Non-notched screen:** a 200×30 centered capsule (`capsuleSize`).
- **Panel frame:** width = `collapsedWidth + 370` (`expandedExtraWidth`, capped at
  screen width), height = `195` (`expandedHeight`), centered on the notch, pinned
  to the top edge. Radius: collapsed 10 → expanded 24.

### Hover / expand (`HoverView`, an `NSView` inside the panel)
Getting this right took several iterations; the current design:
- **Collapsed → window is `ignoresMouseEvents = true`** (fully click-transparent,
  so the oversized transparent frame never blocks the menu bar or clicks). Entry
  is detected by a **global `mouseMoved`/`leftMouseDragged` monitor** — works
  precisely *because* the window ignores events (they route to apps beneath, where
  global monitors can observe them). `leftMouseDragged` is included so dragging a
  file toward the notch opens the island for a tray drop.
- On entry the cursor position is checked against the collapsed rect **with +1pt
  top slop** — a cursor pinned to the screen's top edge reports `y == maxY`, which
  `NSRect.contains` excludes; without the slop, parking in the notch never
  triggered.
- **Open dwell:** the island opens only if the cursor *stays* in the notch for
  `openDwell` seconds (default 0.15, user-tunable via `appearance.dwell`). This
  filters accidental pass-throughs when reaching for a browser tab. Implemented
  with a one-shot `Timer` that re-verifies position on fire. Collapse is
  immediate.
- **Expanded → window becomes interactive** (`ignoresMouseEvents = false`, needed
  for buttons) and a full-bounds `NSTrackingArea` handles exit. The global monitor
  stays on as a belt-and-suspenders collapse path (e.g. if `mouseExited` is lost
  on a Space switch). Crucially, `mouseEntered` from that tracking area is
  **position-verified**, not trusted — otherwise touching the future expansion
  area (before opening) would trigger it.
- **Scroll input:** a **local `.scrollWheel` monitor scoped to the panel's
  window** (an override of `scrollWheel(with:)` never fires because the SwiftUI
  hosting view consumes the event first). Forwards `(deltaX, deltaY)` to
  `MediaService.handleScroll` only while expanded.

### Animation
SwiftUI spring `response: 0.38, dampingFraction: 0.62` (iOS-style bounce), applied
to the shape's size and to the collapsed↔pill↔HUD width changes.

---

## 5. The island content (`IslandView.swift` + `ExpandedView.swift`)

### Collapsed states (mutually exclusive, `IslandView.swift`)
1. **Volume HUD** (highest priority) — when a volume change just happened, the
   island widens by `hudExtra` (130pt): speaker icon on the left wing, level bar
   on the right, mute → slashed speaker. Auto-hides 1.5s after the last change.
2. **Live media pill** — when something is playing (and no HUD), widens by
   `pillExtra` (64pt): mini artwork on the left wing, animated 3-bar equalizer on
   the right. Hidden while the media source is itself fullscreen (see §6 Media).
3. **Bare notch** — nothing playing, nothing changed.

### Expanded panel (`ExpandedView.swift`, NotchNook-style)
Top strip flanks the physical notch: **left wing** = tab pills
(Island / Tray / Clips), **notch gap** = `Color.clear` sized to the notch width,
**right wing** = weather chip (hugging the notch) + gear (hugging the edge).
Unselected pills are icon-only (`.contentShape` makes the whole pill tappable —
transparent backgrounds are excluded from hit-testing otherwise).

Body by tab:
- **Island tab:** three cards —
  - *Left card* (`LeftCardContent`, observes MediaService directly since nested
    ObservableObjects don't republish through the view model): the media player
    when something's loaded, else battery + system stats.
  - *Center card* (width 170): the **Devices** control center.
  - *Mirror circle* (112pt): camera mirror.
- **Tray tab:** the file drop zone full-width.
- **Clips tab:** clipboard history (only shown when clipboard enabled).

Content renders in forced `.dark` scheme; cards are `#121212`-ish rounded rects on
the pure-black island.

---

## 6. Services (one per capability, all `@MainActor`)

### MediaService.swift (545 lines — the most complex)
Now-playing + transport with **two backends**:

- **Primary — system-wide via the vendored MediaRemote adapter.** The private
  `MediaRemote` framework is entitlement-gated since macOS 15.4, but the gate
  checks the *calling process*, so the adapter runs inside Apple-signed
  `/usr/bin/perl` and streams now-playing JSON for **any** source — browsers
  (YouTube), VLC, Music, Spotify. We spawn
  `perl mediaremote-adapter.pl <framework> stream --debounce=100`, parse
  newline-delimited JSON (`{type,diff,payload}`), applying diffs to accumulated
  state. Transport uses `send <id>` (2=toggle, 4=next, 5=prev). Artwork arrives
  base64 in the payload.
- **Fallback — AppleScript polling of Music + Spotify.** Runs *concurrently* with
  the system stream (not only on failure) so its entries populate the
  player-switcher. `NSAppleScript` queries `player state`, track name/artist,
  position, duration. Transport via `tell application … to playpause/next track`.
  Triggers per-app **Automation** TCC prompts. Music artwork comes as raw bytes
  over Apple Events; Spotify only exposes an HTTPS artwork URL → downloaded from
  Spotify's CDN (one of the two sanctioned network calls).

Merging: `recompute()` builds `available` = system source + Music/Spotify (deduped
by bundle id, system wins). `nowPlaying` = user selection (sticky) else playing
else first. Transport routes to the adapter only when the selected source *is* the
system source; otherwise AppleScript.

- **Pill logic** (`updatePill`, independent of card selection): one app playing →
  pill always shows that one; multiple playing → the card selection wins. Pill
  hidden when `appIsFullscreen(bundleID:)` — checks via `CGWindowListCopyWindowInfo`
  (window *bounds* need no Screen Recording permission) whether a window **of the
  media source's own app** covers the main screen. Scoped to the source app so a
  fullscreen editor/other app does NOT hide it — only fullscreen video does.
- **Swipe** (`handleScroll`): horizontal skips track, vertical cycles player;
  bigger-axis-wins so diagonals don't double-fire; 0.6s cooldown swallows scroll
  momentum. Only armed while cursor is over the media card (`swipeArmed`, set by
  `.onHover`). Haptic on player switch uses `performanceTime: .now` (`.default`
  gets dropped mid-gesture).
- **Artwork** downscaled to ≤320px on store, cache capped at 8 tracks (memory).
- Clicking the artwork opens the source app; the app icon is a 24pt badge on the
  artwork's bottom-right.

### DevicesService.swift
Control center for audio + Bluetooth. Zero-permission.
- **Audio outputs & inputs** via CoreAudio public API: enumerate
  `kAudioHardwarePropertyDevices`, keep devices with output/input streams,
  read name + transport type (Bluetooth flag), current default. Clicking a row
  sets `kAudioHardwarePropertyDefaultOutputDevice` / `…DefaultInputDevice`
  (switching default input needs no Microphone permission — that only gates
  *recording*). SPEAKER and MIC sections.
- **Bluetooth battery** via `system_profiler SPBluetoothDataType -json`
  (subprocess, off-main): `device_connected` entries carry
  `device_batteryLevelMain` or `…Left`/`…Right` (AirPods → "L 80% · R 75%").
  Merged into rows by name; non-audio BT devices (mouse/keyboard) shown as
  unclickable rows with battery. Refresh only on card appear.
- Icons: Bluetooth → wave symbol; wired earwear (name contains
  headphone/earphone/earpod/headset/buds) → headphones; else laptop; mic → mic.

### VolumeHUDService.swift
CoreAudio property listener on the default output device's virtual main volume +
mute + default-device-changed. Zero-permission (chosen over media-key event taps,
which need Accessibility + Input Monitoring). Re-attaches on device switch. Sets
`hud` for 1.5s on any change. Brightness intentionally omitted — macOS has no
public brightness-change API (only private DisplayServices).

### BatteryService.swift
IOKit `IOPSCopyPowerSourcesInfo` + a run-loop notification source. Event-driven,
no polling. `percent`, `isCharging`, `hasBattery`.

### StatsService.swift
CPU (`host_statistics` tick deltas), RAM (`host_statistics64` active+wire+
compressed × page size), network up/down (`getifaddrs` `en*` byte deltas). 1.5s
timer that **starts on the stats widget's `onAppear`, stops on `onDisappear`** —
runs only while visible.

### ClipboardService.swift
`NSPasteboard.general` changeCount poll at 0.5s, only while enabled. Captures
**text and images**. Skips items with `org.nspasteboard.ConcealedType` /
`TransientType` (password managers). Images stored as the pasteboard's
**compressed bytes** (png preferred, tiff fallback) + a ≤200px thumbnail — never
the decoded full-size bitmap (a Retina screenshot is tens of MB). `copyBack`
writes the original data via `setData(_:forType:)` (full quality). Move-to-top on
re-copy; max 15 items; in-memory; cleared on disable. Win+V-style UI: click a card
to copy.

### CameraService.swift
AVFoundation. Session built on first Mirror click → triggers the one-time Camera
prompt. `AVCaptureVideoPreviewLayer` mirrored. `stop()` tears the session down
fully (camera light off). `denied` state shows a slashed-camera.

### WeatherService.swift
CoreLocation + Open-Meteo (no API key). Opt-in. Enabling triggers the Location
prompt. Fetches throttled to one per 15 min, only when the island opens. WMO
weather codes → SF Symbols. °C/°F via `appearance.fahrenheit`. Chip opens
Weather.app on click. This + Spotify art are the only network calls.

### FileTrayService.swift
In-memory list of dropped file URLs + `NSSharingService(named: .sendViaAirDrop)`.
Tap a file to AirDrop it, or "AirDrop all" / "Clear".

---

## 7. Permissions map (all lazy)

| Feature | Mechanism | Permission | When prompted |
|---|---|---|---|
| Overlay, hover, battery, stats, tray/AirDrop, volume HUD, devices, clipboard | AppKit / IOKit / CoreAudio / subprocess | **none** | never |
| Media (system) | MediaRemote adapter via perl | **none** | never |
| Media (fallback) | Apple Events → Music/Spotify | Automation | first query per app |
| Camera mirror | AVFoundation | Camera | first Mirror click |
| Weather | CoreLocation | Location | on enabling Weather |
| Call detection | CoreMediaIO/CoreAudio "DeviceIsRunningSomewhere" polls | **none** | never |
| PiP / call mirroring (PiPService, CallDetectionService) | ScreenCaptureKit `desktopIndependentWindow` + CGWindowList titles | Screen Recording | first PiP window-list load; auto paths gated on `CGPreflightScreenCaptureAccess` |

An end-call-via-Accessibility feature was built and REMOVED (user choice) —
the app must not reference AXUIElement/AXIsProcessTrusted. Signing uses a
self-signed "NotchIsland Dev" cert so TCC grants survive rebuilds (ad-hoc
signatures invalidated them every build).

Removed during development (were in the original spec, cut as low-value/fragile):
Calendar peek (EventKit), Focus/DND status (needed Full Disk Access), Notification
mirror (FDA + private SQLite), Shortcuts runner. **No feature needs Full Disk
Access anymore.** Usage strings for Apple Events / Camera / Location live in
`Info.plist`, embedded into the bare executable via `-sectcreate __TEXT
__info_plist` (see `Package.swift`) so TCC has strings to show.

---

## 8. The MediaRemote adapter (vendored, `Source/Vendor/mediaremote-adapter`)

- MIT, from github.com/ungive/mediaremote-adapter. **Keep its LICENSE.**
- Compiled to `MediaRemoteAdapter.framework` with a one-liner `clang` invocation
  in `run-app.sh` / `package.sh` (no cmake needed): all `src/**/*.m`,
  `-framework Foundation AppKit UniformTypeIdentifiers`,
  `-install_name @rpath/…`. Bundled into `Resources/` alongside the
  `mediaremote-adapter.pl` script.
- At runtime `MediaService.adapterPaths()` finds it in `Bundle.main.resourceURL`
  (installed app) or `Vendor/mediaremote-adapter` (bare/dev run).
- **Fragility (honest):** this is a private-API loophole. Apple already tightened
  MediaRemote in 15.4; a future update could kill it. On failure the perl process
  dies, `streamDied()` fires, and the app runs on the AppleScript fallback alone.
  Re-verify with:
  `perl Source/Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl Source/Vendor/mediaremote-adapter/build/MediaRemoteAdapter.framework get`

---

## 9. Build, run, package

### Develop
```sh
./Source/Scripts/run-app.sh      # build (debug) + bundle + ad-hoc sign + launch
```
Use this, **not** `swift run` — the bundle gives the app its own TCC identity, so
prompts say "NotchIsland" and stick. A bare binary's Apple Events get attributed
to the launching terminal (VS Code), and a cached denial there fails silently with
error **-1743** (fix: `tccutil reset AppleEvents com.harshjha.NotchIsland`, or the
launcher avoids it entirely by bundling).

### Package
```sh
./Source/Scripts/package.sh      # release build → styled DMG at repo root
```
Produces `NotchIsland.dmg`: release build, full `.app` (Info.plist + adapter +
icon), ad-hoc signed, staged next to an `/Applications` symlink and a dark
background PNG, styled into a Finder window via AppleScript (dark bg, arrow,
positioned icons, no toolbar), converted to compressed UDZO. The script
force-detaches any stale NotchIsland volume first (a left-mounted DMG makes the
new one mount as "NotchIsland 1" and styling would hit the wrong disk).

**Signed + notarized** (needs paid Apple Developer account):
```sh
xcrun notarytool store-credentials notary --apple-id … --team-id … --password …
SIGN_ID="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=notary ./Source/Scripts/package.sh
```
Adds hardened runtime (nested framework signed first), `notarytool submit --wait`,
and `stapler staple`.

### Install experience
Double-click the app inside the DMG → `installFromDiskImage()` in `main.swift`
detects it's running from `/Volumes/…`, silently copies to `/Applications`,
relaunches the installed copy, and ejects the disk image (Chrome-style). Dragging
to the Applications shortcut also works (but macOS gives no hook to auto-launch/
eject after a Finder drag, so double-click is the headline path). App icon:
`Assets/AppIcon.icns` (night sky, sand islet, palm, moon, stars).

### Distribution / Gatekeeper
Ad-hoc signed → other users must approve once via **System Settings → Privacy &
Security → Open Anyway** (the DMG carries the quarantine flag when downloaded).
Notarized build removes this. Arm64-only is fine — only Apple Silicon has a notch.

### Analytics
GitHub counts release-asset downloads (not shown in web UI):
```sh
gh api repos/harshjha03/NotchIsland/releases --jq '.[] | "\(.tag_name): \(.assets[].download_count)"'
```
Repo traffic (14-day rolling): the repo's Insights → Traffic page.

---

## 10. Known limitations & deliberate non-goals

- **Expanded box black ≠ notch black on LCD.** The MacBook Air's IPS panel can't
  render true black behind lit pixels; the physical notch (no backlight) is
  darker. Not software-fixable — only OLED/mini-LED panels close the gap. The
  collapsed island hides entirely behind the real notch, so this only shows when
  expanded. Apple's own fullscreen letterbox has the same issue; they avoid a
  visible *seam* rather than matching the black.
- **MediaRemote loophole** may break on macOS updates (see §8).
- **Launch at login** requires an installed `.app` (SMAppService) — errors as a
  bare `swift run` binary; works once installed to /Applications.
- **Memory floor** ~85–100MB is the SwiftUI/AppKit baseline; not reducible without
  a raw-AppKit rewrite (not worth it).
- **Single built-in display assumed** for placement; re-anchors on
  `didChangeScreenParametersNotification`. Multi-monitor fullscreen detection is
  main-display-only.
- **Browser now-playing** works only through the adapter (system backend); the
  AppleScript fallback covers Music/Spotify only.

---

## 11. History / decisions worth remembering

- Built in phases (skeleton → interaction → zero-perm widgets → media → TCC
  widgets → gray zone → packaging), stopping for user testing each phase.
- UI restyled to NotchNook's language (tab pills flanking notch, card body) at the
  user's request.
- Calendar slot replaced by the Devices control center; Shortcuts, Focus, and
  Notification mirror removed as low-value or too fragile (all FDA-related surface
  is gone as a result).
- Media evolved from AppleScript-only (Music/Spotify) to the hybrid system-wide
  adapter after the user pointed out NotchNook shows browser media — the adapter
  is the same technique NotchNook/boring.notch use.
- The `ponytail` lazy-engineering mode governed the build: stdlib/native first,
  shortest diff, deliberate simplifications marked with `// ponytail:` comments
  (a few remain — e.g. crude artwork-cache cap, main-display-only fullscreen
  check, 32-bit net-counter wrap handling).
