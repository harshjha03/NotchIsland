# NotchIsland — Complete Product & Engineering Context

The single source of truth for this product: what it is, who it's for, every
feature and the logic behind it, the design system with real screenshots, the
architecture, permissions, build pipeline, and history. Written so a new
engineer, designer, or AI session can pick it up cold.

- **Repo:** https://github.com/harshjha03/NotchIsland (public, MIT)
- **Download:** https://github.com/harshjha03/NotchIsland/releases/latest/download/NotchIsland.dmg
- **Version:** 0.2.0 (+ unreleased: AppleScript-pause idle optimization,
  One UI–style media card with drag-to-seek — §3.1a)
- **Bundle id:** `com.harshjha.NotchIsland` · Apple Silicon · macOS 15+
- **Footprint:** 1.7 MB installed · ~0.6% CPU collapsed-idle · ~100 MB RSS
- **Author:** Harsh Jha · portfolio entry: king-in-the-north.vercel.app → "The Night's Watch"

---

## 1. What it is & who it's for

NotchIsland turns the MacBook notch — dead pixels everyone ignores — into an
interactive **Dynamic Island**: a black overlay that merges with the hardware
cutout and expands on hover into a control surface. It's a free, open-source
alternative to paid apps like NotchNook.

### Use cases (what a user actually does with it)

| Use case | Flow |
|---|---|
| **Glance & control music** — from ANY app incl. YouTube in a browser | Playing → collapsed pill (artwork + equalizer) beside the notch. Hover → media card, tinted with the blurred album art: artwork, title/artist, play/pause/skip, and a One UI–style seek bar (animated hills on the played part, in a color sampled from the artwork). Drag the bar to seek. Two-finger swipe on the card: horizontal = switch between Music/Spotify/browser source, vertical = skip. Click artwork → opens the source app. |
| **Watch a video while working, across desktops** | Hit the browser's own PiP button on any tab's video → the island auto-grabs that floating window within ~3s and mirrors it in the PiP tab. Pin (📌) keeps it open while you work; it survives Space switches (the browser renders its PiP window everywhere). |
| **Keep a video call visible** | Start a FaceTime/WhatsApp/Zoom video call → the call window auto-mirrors into the PiP tab. Audio call → a call pill at the notch (app icon + live timer) and a call card with a manual "Mirror call window" button. |
| **AirDrop in one gesture** | Drag a file at the notch → island opens on the Tray tab → drop → tap the file to AirDrop it (or "AirDrop all"). Files also drag back OUT to Finder/any app to copy them. |
| **Windows-style clipboard history** | Enable Clips → every copied text/image is kept (15 max, in-memory). Full text shown; click a card to re-copy. Password-manager items are never captured. |
| **Switch audio devices + check buds' battery** | Devices card lists SPEAKER and MIC rows (built-in, Bluetooth, wired) with a checkmark on the current one — click to route. Bluetooth rows show battery ("L 80% · R 75%" for buds). |
| **Quick self-check before a meeting** | Click the Mirror circle → live camera preview in the notch. Click again → off (camera light confirms). |
| **Ambient info** | Volume keys → the collapsed island widens briefly with a level bar. Weather chip (opt-in) shows local temp + condition; click → Weather app. Battery %, CPU/RAM/network stats on the Island tab. |

### User flows (step by step)

**F1 — Install & first launch**
1. Download `NotchIsland.dmg` from the latest release → double-click it.
2. Double-click NotchIsland in the DMG window → the app sees it's running
   from `/Volumes/`, copies itself to /Applications, relaunches from there
   and ejects the DMG. (Dragging to Applications also works.)
3. Builds signed with the dev cert need one *System Settings → Privacy &
   Security → Open Anyway* on other Macs.
4. A menu-bar icon appears (menu: *Settings…* ⌘, · Quit). The island sits
   invisibly in the notch; nothing asks for permission yet.

**F2 — Open / close the island**
1. Move the cursor into the notch → after the dwell (0.15s default) the
   island springs open on the **Island** tab.
2. Move the cursor out → it collapses at once (unless pinned in the PiP tab).
3. Dragging a file to the notch opens it immediately on the **Tray** tab.

**F3 — Music (incl. seek)**
1. *Settings → Widgets → Media* (off by default) → on.
2. Play anything (Music, Spotify, a YouTube tab) → the collapsed pill shows
   artwork + equalizer beside the notch.
3. Open the island → the media card shows the track, tinted with the
   album art.
4. Play/pause/skip with the buttons, or two-finger swipe up/down to skip.
5. **Seek:** press anywhere on the seek bar and drag → the thumb grows, the
   hills flatten, the time label follows → release to jump there. Live
   streams (no duration) show a flat bar that can't be dragged.
6. Several sources? Click a dot (or two-finger swipe left/right) to switch;
   first control of Music/Spotify triggers an Automation prompt.

**F4 — Video in PiP**
1. In a browser, hit the video's own PiP button.
2. Within ~3s the island grabs that window into the **PiP** tab (first
   time: Screen Recording prompt).
3. 📌 Pin keeps the island open; Stop ends the mirror (and stops it
   auto-grabbing that source again); Change/Pick switches source.

**F5 — Calls**
1. Start a call in FaceTime/WhatsApp/Zoom/Teams/Slack/Discord/Telegram.
2. Audio call → collapsed call pill (app icon · mic glyph · live timer);
   the PiP tab shows a call card with *Mirror call window*.
3. Video call → the call window auto-mirrors into the PiP tab.
4. Hang up → pill and mirror go away.

**F6 — AirDrop / file tray**
1. Drag files onto the notch → drop on the Tray tab.
2. Click a file to AirDrop it, or *AirDrop all*; drag files back out to
   copy them anywhere.

**F7 — Clipboard history**
1. *Settings → Clipboard history* (off by default) → on.
2. Copy text/images as usual → open the **Clips** tab → click a card to
   copy it again. Disabling clears the history.

**F8 — Audio devices / headset**
1. Island tab → Devices card → click a SPEAKER or MIC row to route audio.
2. Bluetooth rows show battery (L/R for buds).
3. If a headset drops into "call quality" with nobody actually using its
   mic, the headset guard moves the input to the Mac mic within ~6s and
   shows "Mic → Mac".

**F9 — Mirror, weather, volume**
- Click the Mirror circle → camera preview (first time: Camera prompt);
  click again → off.
- *Settings → Weather* → Location prompt → temperature chip in the top
  strip; click → Weather app.
- Volume keys → the collapsed island widens briefly with a level bar.

**F10 — Updates**
- On launch (or *Settings → Check*), a newer GitHub release shows a
  *Download* button in Settings.

---

## 2. Design system

Screenshots live in `Source/Assets/docs/`:

| File | Shows |
|---|---|
| `island-media-card.png` | Island tab with the One UI media card: art-tinted card, accent seek bar with hills, ringed thumb (Spotify, blue accent from the artwork, Dec 2026) |
| `island-expanded.png` | Island tab (media/stats card · Devices · Mirror). Predates the One UI media card. |
| `island-pip-tab.png` | PiP tab with a mirrored window |
| `settings.png` | Settings window |
| `dmg-installer.png` | DMG installer window |
| `screen-recording.png`, `automation.png`, `camera.png`, `location.png` | System Settings permission panes (used in the README's permission guide) |

### The island — expanded (Island tab, One UI media card)

![Expanded island with the One UI media card](Source/Assets/docs/island-media-card.png)

### The island — expanded (before the One UI media card)

![Expanded island](Source/Assets/docs/island-expanded.png)

### The island — PiP tab

![PiP tab](Source/Assets/docs/island-pip-tab.png)

### Settings window

![Settings](Source/Assets/docs/settings.png)

### DMG installer

![Installer](Source/Assets/docs/dmg-installer.png)

### Design language

NotchNook-inspired, "the notch is the anchor": the island is a pure-black
surface that visually merges with the hardware cutout; content lives on
slightly-lighter cards so the black frame reads as bezel.

**Layout grammar**
- **Top strip** (height = notch height): flanks the physical notch. Left wing
  = tab pills (Island · Tray · Clips). Right wing = PiP tab pill hugging the
  notch, weather chip, gear at the far edge. The notch gap itself is an
  explicit `Color.clear` spacer of the notch's width.
- **Body** = cards in an HStack (Island tab: flexible media/stats card ·
  170pt Devices card · 112pt Mirror circle) or a single full-width card
  (Tray/Clips/PiP).
- Collapsed states are *wings*: content sits left and right of the physical
  notch, never under it (macOS reserves that region — nothing can render
  there).

**Tokens**

| Token | Value |
|---|---|
| Island fill | pure `#000000` (LCD can't match the cutout's true black — accepted, documented) |
| Card surface | `Color(white: 0.07)`, corner radius 14 |
| Row/tile fill | `Color(white: 0.13–0.16)` (clips, control tiles, pills) |
| Selected row highlight | `Color(white: 0.15)` + green checkmark |
| Corner radii | collapsed island 10 · expanded island 24 · cards 14 · tiles 7 · artwork 10 |
| Type scale | SF system: 8pt (timestamps, mono) → 10–11pt (body) → 12–13pt (titles, semibold); monospaced digits for times/stats |
| Accent colors | white/secondary hierarchy; green = active/live (checkmarks, call dot); yellow = pinned; red = destructive (Stop); purple was Focus (removed) |
| Color scheme | forced `.dark` inside the island regardless of system setting |
| Media accent | vivid average color of the album art (saturation ≥ 0.65, brightness ≥ 0.9); white for near-gray art |
| Media card tint | album art, blurred 30pt (opaque), black 35% overlay, 60% opacity, clipped to the card |

**Geometry**
- Collapsed = notch size exactly (width = screen − aux areas + 8pt overhang to
  kill the seam; height = `safeAreaInsets.top`). Non-notched displays get a
  200×30 floating capsule.
- Expanded = collapsed width + 370pt, height 195pt, top-anchored, centered.
- Collapsed variants widen the island: media pill +64pt, call pill +64pt,
  volume HUD +130pt.

**Motion**
- One spring everywhere: `response 0.38, dampingFraction 0.62` (iOS-bounce).
  Expanded content cross-fades (`.opacity`).
- Equalizer bars: 3 capsules, 0.45s ease loop, staggered 0.13s.
- Media card: artwork scales to 0.88 when paused (spring 0.4s, bounce 0.3);
  tint crossfades 0.5s on track change; seek-bar hills rise/sink over 0.6s
  on play/pause/scrub; thumb grows 11 → 14pt while dragging (bouncy spring).
- No perpetual animation unless media is actively playing.
- Trackpad haptics (`.levelChange`, performanceTime `.now` — `.default` gets
  dropped mid-scroll-gesture) on: play/pause, skip, player switch, device
  switch.

**Interaction rules**
- Hover the notch → island opens after a **dwell** (default 0.15s, user
  slider 0–0.5s) so pass-through cursor swipes don't trigger it. Collapse is
  immediate on exit. Pin (in PiP tab) blocks all collapse paths.
- Collapsed island is **click-transparent** (whole window ignores mouse);
  expanded is interactive. Drag-a-file opens it instantly (no dwell) onto the
  Tray tab.
- Swipe gestures only arm while the cursor is over the media card.
- App icon (island, night-sky + palm + moon): `Source/Assets/AppIcon.icns`.
  DMG installer: dark 2000×1200 background, arrow art, "Double-click
  NotchIsland to install".

---

## 3. Features & the logic behind them

### 3.1 Media (system-wide now-playing) — `Services/MediaService.swift` (largest service)

**Two backends, run together:**
- **Primary — MediaRemote adapter** (vendored `Source/Vendor/mediaremote-adapter`,
  MIT, github.com/ungive/mediaremote-adapter). Apple entitlement-gated the
  private MediaRemote framework in macOS 15.4, but the check gates the
  *calling process* — so the adapter runs inside Apple-signed `/usr/bin/perl`
  and streams now-playing JSON for **any** source (browsers, VLC, Music,
  Spotify): title/artist/play-state/position/duration/base64 artwork/bundle id.
  We spawn `perl mediaremote-adapter.pl <framework> stream --debounce=100`,
  parse newline-JSON `{type, diff, payload}` applying diffs to accumulated
  state. Transport = `send <id>` (2 toggle, 4 next, 5 prev). Browser helpers
  resolve to the parent browser via `parentApplicationBundleIdentifier`.
- **Fallback — AppleScript** polling of Music + Spotify every 1.5s
  (`NSAppleScript`, Automation permission). ALSO populates the multi-player
  switcher even when the adapter is alive. **Idle optimization:** while the
  island is collapsed AND the adapter is alive, AppleScript polling pauses
  (its only consumer, the switcher, is invisible; the pill rides the adapter
  stream) — this took collapsed idle from ~6% to 0.6% CPU. Poll fires
  immediately on expand. In fallback mode polling never pauses.

**Merge logic (`recompute`)**: `available` = system source + Music/Spotify
entries (dedupe by bundle id, system wins). Selection: user's sticky pick
(horizontal swipe / dots) → else whoever is playing → else first. Transport
routes to the adapter only when the selection IS the system source, else
AppleScript. A 2s grace timer holds the last track through skip gaps so the
card never flashes the stats fallback; AppleScript transport refreshes at
0.35s/0.9s after a command instead of reading the mid-skip void.

**Pill logic (`updatePill`)**: exactly one app playing → pill shows it
regardless of card selection; several playing → card selection wins. Pill
hides while the media source's own app has a fullscreen window
(`CGWindowList` bounds check, scoped to the source app so a fullscreen editor
does NOT hide it). Artwork: per-track cache (≤8, downscaled ≤320px); Music art
arrives as bytes over Apple Events, Spotify via its CDN URL (fallback mode
only), adapter art as base64 in the stream.

**Seek (`seek(to:)`)**: adapter source → `seek <microseconds>` (the
adapter's `seek.m` divides by 1e6); Music/Spotify →
`set player position to <seconds>` via AppleScript. The UI updates right
away: `nowPlaying.position`/`fetchedAt` are set at once, and for the adapter
`systemState.elapsedTime`/`timestamp` are patched too. Otherwise the 1.5s
poll's `publishSystemState()` would snap the bar back before the stream
reports the new position. Sources that ignore `setElapsedTime` (some
browsers) snap back on the next update — accepted.

**Smooth position**: `NowPlaying.fetchedAt` + `position(at:)` extrapolate
the playhead between updates (clamped to duration), so the bar and time
label move every frame instead of jumping every 1.5s.

### 3.1a Media card UI — `Views/ExpandedView.swift` (`MediaWidget`, `WaveSeekBar`, `HillShape`)

Modeled on Samsung One UI's media player (Now Bar / notification player):
- **Card:** blurred album art fills the card (see tokens). The tint is a
  `Color.clear` with the image overlaid, then clipped. A `.scaledToFill()`
  image reports its overflowing size, so clipping the image directly leaked
  past the card. `padding(-10)` covers `Card`'s inset. Title is one line —
  the island is a fixed 195pt tall and two lines + seek bar overflowed.
- **Seek bar** (25pt tall + 8pt mono time labels):
  - Played part: 4pt accent capsule. Rest: 4pt white-30% capsule. Gap of
    thumb/2 + 3pt on each side of the thumb.
  - Hills: 3 filled `HillShape` layers on the bar, each a drifting sine
    (wavelength 52/34/71pt, speed 14/−9/22 pt/s, height ≤ 16pt × 1/0.8/0.65),
    fill accent 80% / white 30% / accent 60%. (First tuned at 11pt and
    45/18/35% — too faint on screen.) Envelope `u^1.5·√(1−u)`
    normalized so they're low on the left, peak at ¾ of the played width
    and drop to zero at the thumb.
  - Thumb: accent circle, 2pt white ring, accent glow, 11pt (14pt dragging).
  - `TimelineView(.animation(paused: !isPlaying || scrubbing))` — no frames
    are drawn while paused or scrubbing; hill height is an animatable
    `level` (0↔1) so the flatten animates even with the timeline paused.
  - Drag: `DragGesture(minimumDistance: 0)` → local scrub fraction →
    `media.seek(to:)` on release. Disabled when duration ≤ 0.

### 3.2 Picture-in-Picture — `Services/PiPService.swift`

- **Rendering**: ScreenCaptureKit `SCStream` (≤640px wide, 30fps, no cursor)
  → CMSampleBuffers enqueued into an **`AVSampleBufferDisplayLayer`**
  (critical: a plain CALayer shows ONE stale frame because SCK recycles
  IOSurface objects and CoreAnimation never re-uploads). Only `.complete`
  frames enqueue; each is marked DisplayImmediately.
- **Space-independence**: `SCContentFilter(desktopIndependentWindow:)` — the
  system picker's filter is display-bound and froze on Space switches.
  Browser video still freezes when *the browser* stops painting a hidden
  window — hence the flagship flow: mirror the browser's own PiP window,
  which the browser renders on every Space.
- **Auto-grab**: 3s scan (gated: not mirroring ∧ a known browser is running ∧
  Screen Recording preflight passes — zero syscalls otherwise) finds windows
  titled "Picture in Picture" and mirrors them automatically.
- **Window titles**: `SCWindow.title` is EMPTY for Catalyst child windows
  (WhatsApp's call window!) — real names come from `CGWindowListCopyWindowInfo`
  merged by window id. Call-window selection: prefer titles containing
  "call", layers ≤3 (WhatsApp uses layer 3), prefer on-screen (FaceTime keeps
  stale hidden windows that mirror frozen), dedupe same-titled windows by
  size with size-labeled menu entries. WhatsApp always titles its call
  windows, so it never falls back to an untitled window (that's the chat) —
  neither in auto-mirror nor in the switcher (`callTitledAppIDs`).
- **Switcher menu (Change/Pick)**: deliberately narrow — call-app windows +
  browser PiP windows only; refreshes every 3s while the tab is visible plus
  on call end. One shared 2.5s-cached SCShareableContent fetch serves scan +
  refresh (no duplicate XPC).
- **Suppression**: user Stop suppresses auto re-grab of *that source only*;
  cleared when the target disappears, its call ends, or the user starts any
  mirror. Stream-error stops don't suppress (mid-call window recreation
  recovers automatically). Auto-mirror caps at 5 failed window hunts per call.
- **Lifecycle**: all startCapture/stopCapture ops run through a serialized
  task queue (unordered fire-and-forget raced into frozen/orphaned streams).
  Capture pauses while the island is collapsed (incl. mirrors *started*
  collapsed) and resumes on expand.
- **Pinning**: `viewModel.isPinned` gates the single collapse funnel
  (`HoverView.setHover`). Pin lives in the PiP tab; disabling the PiP feature
  or a display reconfiguration force-unpins (lockout prevention).

### 3.3 Call detection — `Services/CallDetectionService.swift`

Zero-permission: every 3s (cheapest check first — known call app running?
else bail) read CoreMediaIO `kCMIODevicePropertyDeviceIsRunningSomewhere`
(any camera in use by anyone) and CoreAudio's per-process objects
(`kAudioHardwarePropertyProcessObjectList` → `IsRunningInput` + `BundleID`:
WHICH apps are on the mic). Known apps: FaceTime, WhatsApp, Zoom, Teams,
Slack, Discord, Telegram (one list, shared with PiP's switcher). An app
counts as on the mic if a capturing bundle ID starts with its ID (covers
`.helper` processes) or matches `captureAliases` (FaceTime →
`com.apple.avconferenced` — unverified, confirm with a real FaceTime call).

**Attribution logic** (anti-false-positive): an *ongoing* call is **sticky**
to its app while that app runs AND (it's still on the mic OR a camera is on)
— focus changes can't flip the pill or reset the timer. A *new* call needs
the app ITSELF on the mic, plus frontmost OR a call-titled window — so
WhatsApp frontmost while another app records, or a camera used elsewhere,
never fabricates a "WhatsApp call". Camera busy → `hasVideo`, upgrading mid-call; video calls fire
the auto-mirror hook every tick (consumer dedupes + failure-caps). Call end
fires `onCallEnded(bundleID)` → drops the mirror only if it WAS that call.
Own camera Mirror is excluded from the camera signal (documented limitation:
a video call started during Mirror use classifies audio-only until Mirror
closes). UI: collapsed call pill (app icon · green mic/video glyph · live
timer) — priority: volume HUD > headset notice > call pill > media pill;
call card in the PiP tab with "Mirror call window".

### 3.3a Headset guard — `Services/HeadsetGuardService.swift`

Problem (measured 2026-11-25, JBL Tour Pro 3): macOS drops a Bluetooth
headset from A2DP (AAC 44.1k) to HFP (mSBC 16k mono — "phone call" sound)
while any app holds its mic. WhatsApp keeps a voice-processing unit after a
call/voice note that follows the default input and holds HFP **without ever
recording** (`DeviceIsRunningSomewhere` = 0). macOS also makes a headset the
default input on connect, so the follower lands on it automatically.

Rule (3s poll, setting "Keep Bluetooth audio in music quality", default on):
default output is Bluetooth AND its nominal rate < 44100 AND the default
input is the same headset (matched by name — separate input/output objects)
AND that input isn't running AND no detected call — for 2 consecutive ticks
(3–6s grace) → set the default input to the built-in mic. Followers let go;
macOS restores A2DP itself (~1s observed). Collapsed notice "Mic → Mac".
Never fires during a real call/recording (the mic runs). Limits: an app
that captures the headset BY ID (not via default) can't be released this
way; no built-in mic (Mac mini) → no-op; a deliberately chosen headset mic
with a holder attached gets switched back (toggle off to opt out).

### 3.4 The rest, briefly

- **Devices** (`DevicesService`): CoreAudio enumeration → SPEAKER/MIC rows,
  set default output/input on click (no Microphone permission — that only
  gates recording). Bluetooth battery via `system_profiler SPBluetoothDataType
  -json` off-main (~1s; list renders instantly, battery fills in). Wired
  earwear icon heuristic (EarPods/headset/buds → headphones symbol).
- **Tray** (`FileTrayService`): in-memory URLs; `.onDrop` island-wide jumps
  to the Tray tab; `NSSharingService` AirDrop; `.onDrag` re-export.
- **Clipboard** (`ClipboardService`): 0.5s changeCount poll only while
  enabled; skips `org.nspasteboard.ConcealedType/TransientType`; text +
  images (compressed bytes + ≤200px thumbnail — never the decoded bitmap;
  paste-back is lossless); move-to-top dedupe; 15 cap; cleared on disable.
- **Volume HUD** (`VolumeHUDService`): CoreAudio listener blocks on the
  default output's virtual-main-volume + mute + device-changed (re-attaches
  on switch). Zero-permission (chosen over media-key taps needing
  Accessibility). 1.5s auto-hide. Brightness intentionally omitted (no public
  change API).
- **Camera Mirror** (`CameraService`): AVCapture session built on first
  click (lazy Camera prompt), mirrored preview layer, full teardown on stop.
- **Weather** (`WeatherService`): opt-in; CoreLocation one-shot → Open-Meteo
  (no key); ≤1 fetch/15min, only when the island opens; WMO codes → SF
  Symbols; °C/°F setting; chip opens Weather.app.
- **Stats/Battery**: `host_statistics` deltas + `getifaddrs` (poller runs
  only while the widget is visible); IOKit power-source notifications
  (event-driven, no polling).
- **Updates** (`UpdateService`): GitHub Releases API at launch + manual
  Check; flags newer versions in Settings with a Download button (nudge only;
  Sparkle deferred until Developer ID notarization exists).

### 3.4a Settings reference — `Views/SettingsView.swift`

Opened from the island's gear or the menu-bar item (*Settings…* ⌘,).
All keys are `@AppStorage` (`WidgetKey.*`).

| Setting | Default | Notes |
|---|---|---|
| Media (Music / Spotify) | off | Starts MediaService; Automation prompt on first Music/Spotify control |
| Battery · System stats | on · on | Fallback content of the media card when nothing plays |
| File tray + AirDrop | on | Tray tab |
| Camera mirror | on | Mirror circle |
| Devices (audio outputs + Bluetooth) | on | Devices card |
| Picture in picture | on | PiP tab; turning off force-unpins |
| Call detection | on | Call pill + call card |
| Keep Bluetooth audio in music quality | on | Headset guard (§3.3a) |
| Weather | off | Location prompt; °C/°F picker |
| Volume HUD at the notch | on | |
| Open delay (dwell) | 0.15s | Slider 0–0.5s, step 0.05 |
| Clipboard history | off | Clips tab; disabling clears it |
| Launch at login | — | |
| Updates | — | Shows latest version, *Check* / *Download* |
| Quit NotchIsland | — | |

### 3.5 The overlay window itself — `Overlay/IslandPanel.swift`

Borderless non-activating `NSPanel`, level `.mainMenu + 3`,
`canJoinAllSpaces + fullScreenAuxiliary + stationary`, clear/no-shadow.
Always sized to the expanded bounds; only the SwiftUI shape animates.
Hover machine (hard-won):
- Collapsed → `ignoresMouseEvents = true`; entry detected by a **global**
  mouseMoved/leftMouseDragged monitor (works *because* the window ignores
  events — they route to apps beneath). +1pt top slop (a cursor pinned to the
  screen edge reports `y == maxY`, which `NSRect.contains` excludes). Dwell
  timer re-verifies position on fire.
- Expanded → window interactive; full-bounds `NSTrackingArea` handles exit
  (its `mouseEntered` is position-verified, never trusted — it fires even on
  ignoring windows). Global monitor stays as backup collapse.
- Scroll input via a **local** scrollWheel monitor scoped to the panel's
  window (SwiftUI's hosting view eats events before `scrollWheel(with:)`).
- Rebuilt on `didChangeScreenParametersNotification` (resets
  expanded/pinned — a stale expanded state renders a click-dead ghost).
  NOTE: macOS fires this notification spuriously at app launch.

---

## 4. Permissions & security (final, audited)

Four TCC permissions, all lazy (never at launch), each mapped to one feature:

| Permission | Feature | Prompted when |
|---|---|---|
| Screen Recording | PiP/call mirroring + window titles | first PiP-tab window-list load (background paths preflight-gated, never prompt) |
| Automation (per app) | Music/Spotify fallback + switcher | media widget on + that player running |
| Camera | Mirror circle | first Mirror click |
| Location | Weather (off by default) | enabling Weather |

Everything else is zero-permission. **Not used, never requested:**
Accessibility (an end-call feature was built then removed by user choice —
no AX references may exist), Microphone, Calendar/EventKit, Full Disk
Access, Input Monitoring. Network = exactly three HTTPS endpoints:
open-meteo.com (opt-in), api.github.com (update check), Spotify image CDN
(fallback artwork). No analytics. Subprocesses are Apple's own binaries
(perl, system_profiler). README carries a plain-language permission guide
with System Settings screenshots (`Source/Assets/docs/{screen-recording,
automation,camera,location}.png`).

**Signing:** a self-signed **"NotchIsland Dev"** cert (created via
openssl/security CLI, lives in the login keychain) gives a stable TCC
identity — ad-hoc signatures change per build and silently invalidated every
grant. Both scripts source `Scripts/lib-sign.sh` (`sign_app`: dev cert →
loud ad-hoc fallback). `SIGN_ID`/`NOTARY_PROFILE` env vars switch
`package.sh` to Developer ID + hardened runtime + notarization when the $99
account exists. NEVER commit key material (`ni*.pem`, `ni*.p12` are
git-ignored after a near-miss).

---

## 5. Repo layout, build & distribution

```
Notch-Island/
  NotchIsland.dmg      ← built installer (git-ignored; distributed via Releases)
  README.md            ← user-facing: download, features, permission guide
  CONTEXT.md           ← this file
  LICENSE              ← MIT (Harsh Jha)
  Source/
    Package.swift      ← SwiftPM manifest; embeds Info.plist via -sectcreate
    Info.plist         ← bundle identity + 3 usage strings
    Assets/AppIcon.icns + Assets/docs/*.png (all screenshots)
    Scripts/run-app.sh    ← dev loop: build → bundle → sign → launch
    Scripts/package.sh    ← release: build -c release → bundle → sign → styled DMG (→ notarize)
    Scripts/lib-sign.sh   ← shared signing helper
    Scripts/dmg-background.png
    Sources/NotchIsland/  ← App/ Overlay/ ViewModels/ Views/ Services/ (~3k lines Swift 6)
    Vendor/mediaremote-adapter/  ← MIT vendored; framework compiled by clang in the scripts
```

- **Dev:** `./Source/Scripts/run-app.sh` (never bare `swift run` — TCC
  attribution goes to the terminal and cached denials fail silently with
  error -1743; `tccutil reset <service> com.harshjha.NotchIsland` clears).
  Both scripts work from any folder (they `cd` into `Source/` and load
  `Scripts/lib-sign.sh` from there).
- **No Xcode needed:** on a Mac with only Command Line Tools, the macOS 27
  SDK fails every `@State` ("plugin for module 'SwiftUIMacros' not found").
  Build against the 26.5 SDK instead:
  `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ./Source/Scripts/run-app.sh`.
- **Release:** bump `CFBundleShortVersionString` → `./Source/Scripts/package.sh`
  (CLT-only Macs on the 27.x SDK: SwiftUI `@State` macro plugin is missing —
  prefix with `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk`)
  → `gh release create vX.Y.Z NotchIsland.dmg --title … --notes …`. Vercel-style
  evergreen download link: `releases/latest/download/NotchIsland.dmg`.
  Installed apps flag the new version via UpdateService.
- **Install UX:** DMG double-click → app detects `/Volumes/` prefix → copies
  itself to /Applications, relaunches, ejects (Chrome-style). Drag-install
  also offered. Ad-hoc/dev-signed builds need one "Open Anyway" on other Macs.
- **Download count:** `gh api repos/harshjha03/NotchIsland/releases --jq '...download_count'`.

---

## 6. Known limitations (honest list)

- Expanded-island black ≠ notch black on LCD Airs (backlight physics; only
  OLED/mini-LED closes it). Collapsed is invisible by design.
- MediaRemote loophole can die in any macOS update → automatic
  Music/Spotify-only fallback; re-verify with the adapter's `get` command.
- Window-capture PiP freezes if the SOURCE app stops painting (browser tab
  video on another Space) — the browser-PiP-window flow exists precisely to
  avoid this. Minimized windows produce no frames. PiP is view-only.
- Call detection is heuristic: English "call" titles, known-app list,
  frontmost/call-window evidence. Backgrounded-from-the-start audio calls may
  need one app focus to register. Mirror-open masks video-call upgrade.
- English-only window-title matching (single classifier site each for
  PiP/call titles — extend there for locales).
- Multi-monitor: placement re-anchors on reconfigure; fullscreen detection is
  main-display-only. arm64-only (notches only exist on Apple Silicon).
- ~100MB RSS SwiftUI baseline; memory-optimized (compressed clipboard
  storage, downscaled artwork) so it stays flat.

## 7. Development history (context for decisions)

Built Aug 2026 in phases with user testing between each: skeleton → hover
machine → zero-permission widgets → media → TCC widgets → gray zone →
packaging. Then: NotchNook-style UI restyle, calendar slot → Devices control
center, Shortcuts/Focus/notification-mirror features removed by user choice
(killed all Full Disk Access surface), MediaRemote adapter adopted after the
user pointed out NotchNook shows browser media, PiP module + call detection,
a 27-finding code review pass (traps: pin lockout, phantom calls, TCC prompt
leaks, capture races — all fixed), and the AppleScript-pause idle
optimization (6% → 0.6%). Nov 2026: call attribution per app (never
mirror the WhatsApp chat), the headset guard, and the One UI media card.
The card went through three rounds: a thin sine line (rejected as "not
One UI"), then accent bar + translucent hills from a One UI reference
screenshot, then a fix for the art tint spilling outside the
card. The `ponytail` lazy-engineering discipline governed
throughout: stdlib/native first, minimal diffs, deliberate shortcuts marked
with `// ponytail:` comments naming their ceilings.
