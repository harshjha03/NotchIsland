# NotchIsland

A Dynamic Island for the MacBook notch. Native Swift 6 + SwiftUI/AppKit,
non-sandboxed, menu-bar only (no Dock icon).

## ⬇️ Download

**[Download NotchIsland.dmg (latest)](https://github.com/harshjha03/NotchIsland/releases/latest/download/NotchIsland.dmg)**
· [all releases](https://github.com/harshjha03/NotchIsland/releases)

Apple Silicon, macOS 15+. Open the DMG and **double-click NotchIsland** — it
installs itself to Applications and ejects the disk image. If macOS blocks it
("could not verify…"), allow it once under System Settings → Privacy &
Security → **Open Anyway** (this build isn't notarized yet).

## Layout

- `NotchIsland.dmg` — the installer (double-click the app inside to install).
- `Source/` — the whole project: SwiftPM package, scripts, assets, vendored
  MediaRemote adapter.

## Build & run

```sh
./Source/Scripts/run-app.sh
```

Builds and launches `NotchIsland.app` (a minimal ad-hoc-signed bundle staged
into `.build/`). Use this, not `swift run`: as a bundle the app owns its TCC
identity, so permission prompts say "NotchIsland" and stick — a bare binary's
Apple Events get attributed to your terminal instead (and a cached denial
there fails silently with error -1743).

`swift build` / `swift run` still work for permission-free development.
Quit via the island's gear → Settings → Quit (or the menu-bar capsule icon,
when the menu bar has room to show it).

## Current features

![Media card](Source/Assets/docs/island-media-card.png)

- Black island merged with the notch; floating capsule on non-notched displays.
- **Liquid Glass** — the open island is clear macOS glass (system
  `NSGlassEffectView` on macOS 26+, frosted blur on older macOS) with
  glass-bubble cards and buttons in your macOS accent color.
- Hover the notch to expand (0.15s dwell filters accidental pass-throughs);
  spring-animated. Drag a file toward the notch to expand and drop it.
- **Media (system-wide)** — opt-in (Settings → Media). One UI–style card:
  full-cover artwork with a color tint sampled from it, title/artist,
  round transport buttons and an animated "hills" seek bar you can **drag
  to seek**. Live pill with equalizer while collapsed.
  **Several players at once** (e.g. a browser video + Spotify): each gets a
  dot; click a dot or **two-finger swipe left/right** to switch, swipe
  up/down to skip tracks — with a firm trackpad haptic click. Controls always
  go to the app shown on the card. Primary source is the **vendored MediaRemote
  adapter** (`Source/Vendor/mediaremote-adapter`, MIT): it runs inside Apple-signed
  `/usr/bin/perl` to pass the MediaRemote entitlement gate, so it sees ANY
  player — browsers, VLC, Music, Spotify — with no permission prompt.
  ⚠️ Private-API loophole; Apple may close it in an update. If the helper
  dies, the app falls back automatically to AppleScript polling of
  Music + Spotify (Automation prompts apply there). Re-verify the adapter:
  `perl Source/Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl Source/Vendor/mediaremote-adapter/build/MediaRemoteAdapter.framework get`
- **Battery** — IOKit, event-driven.
- **System stats** — CPU / RAM / network; polls at 1.5s only while visible.
- **File tray** — drop files, tap one (or "AirDrop all") to share via AirDrop.
- **Camera mirror** — click the Mirror circle for a live mirrored preview;
  click again to stop (session fully torn down).
- **Devices** — control-center-style list in the center card: audio outputs
  (built-in + Bluetooth); click one to route sound there, the highlighted
  row is the current output. Connected Bluetooth devices show battery % when the
  device reports it (AirPods show L/R). Zero-permission (CoreAudio +
  `system_profiler`); battery appears ~a second after opening.
- **Volume HUD** — the collapsed island widens briefly showing level/mute on
  any volume change. Zero-permission: a CoreAudio listener instead of the
  media-key event tap (which would need Accessibility). Brightness is
  deferred — macOS has no public brightness-change API.
- **Weather** — opt-in; temperature + condition chip top-right of the open
  island. One-time Location prompt on enable; fetches from open-meteo.com
  (no API key) at most every 15 minutes, and only when the island opens.
  This is the app's ONLY network call.
- **Gray zone** (all off by default, Settings → Gray zone):
  - *Clipboard history* — "Clips" tab, Windows Win+V style: full text of
    each clip, click a card to copy it back for pasting anywhere. 0.5s
    changeCount polling, in-memory, max 15 items. Items marked
    `org.nspasteboard.ConcealedType`/`TransientType` (password managers) are
    never captured. No permission needed.
- **Settings** — gear button in the open island (bottom-right), or the
  menu-bar capsule icon → Settings…. Per-widget toggles, launch at login,
  Quit. Note: on notched Macs macOS silently hides menu-bar status items
  that don't fit, so the island's gear is the reliable path.

## Permissions — what the app asks for, and why

NotchIsland is a little helper that lives in the black notch at the top of
your screen. For some of its tricks, your Mac wants to check with you first —
it shows a question, and you say yes or no. The app only ever asks **when you
use that trick**, never all at once. Say no, and that one trick stays off;
everything else keeps working.

Here are the four questions your Mac may ask, in kid-simple words:

### 1. 📺 Screen Recording — "can I show a tiny copy of a window in the notch?"

When you use the **PiP tab** (putting your video or your call inside the
notch), the app needs to *see* that window so it can paint a small copy of it.
That's all Screen Recording is used for — showing YOU your own windows,
smaller. Nothing is recorded, saved, or sent anywhere.

**How to allow it:** the first time you open the PiP tab, your Mac shows a
message → click "Open System Settings" → find **NotchIsland** in the list →
turn the switch **ON** → reopen the app.

![Screen Recording settings](Source/Assets/docs/screen-recording.png)

### 2. 🎵 Automation — "can I talk to your music apps?"

To show which song is playing and to press play/pause/next **for you**, the
app needs to talk to Music and Spotify. Your Mac asks once per music app,
the first time it happens. If you ever change your mind, the switches live
here:

![Automation settings](Source/Assets/docs/automation.png)

### 3. 🪞 Camera — "can I show your face in the Mirror?"

The round **Mirror** button shows you… you! Like a pocket mirror. The camera
turns on only while the mirror is open, and the little green camera light
tells you when. Click the mirror again and it's off. Asked once, the first
time you click Mirror.

![Camera settings](Source/Assets/docs/camera.png)

### 4. ⛅ Weather (Location) — "can I know where you are, to show YOUR weather?"

The weather chip needs to know roughly where you are, or it would show
someone else's rain. Only asked if you turn Weather on in Settings (it's off
until you do).

![Location settings](Source/Assets/docs/location.png)

### Things it NEVER asks for

No microphone listening. No reading your files. No calendar. No keyboard
watching. No Accessibility control. If your Mac ever asks for those on
NotchIsland's behalf — something is wrong; don't allow it.

### For grown-ups: the technical bits

| Permission | Used by | When prompted |
|---|---|---|
| Screen Recording | PiP / call mirroring (ScreenCaptureKit + window titles) | first time the PiP tab loads its window list |
| Automation (per app) | Music/Spotify now-playing + transport (Apple Events) | media widget on + that player running |
| Camera | Mirror circle | first click of Mirror |
| Location | Weather chip (off by default) | enabling Weather |

Everything else — battery, stats, devices/audio switching, volume HUD, tray,
clipboard, call *detection* (camera/mic-in-use flags) — is zero-permission.
Network: three HTTPS endpoints only — open-meteo.com (weather, opt-in),
api.github.com (update check), Spotify's image CDN (cover art, fallback mode
only). No analytics, no telemetry. Subprocesses are Apple's own binaries
(`perl` for the vendored MediaRemote adapter, `system_profiler` for Bluetooth
battery).

**Launch at login** uses `SMAppService` and works from the installed
`/Applications` bundle (not from a bare `swift run` binary).

## Packaging (Phase 6)

```sh
./Source/Scripts/package.sh   # ad-hoc signed NotchIsland.dmg in the repo root
```

Signed + notarized release (needs a paid Apple Developer account):

```sh
# one-time: store notarization credentials
xcrun notarytool store-credentials notary \
  --apple-id you@example.com --team-id TEAMID --password <app-specific-pwd>

SIGN_ID="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE=notary ./Source/Scripts/package.sh
```

Installing the packaged app to /Applications also makes **launch at login**
work (SMAppService needs a real installed bundle) and gives TCC grants
(Automation, Camera, Location) a stable identity across updates when signed
with a Developer ID.

## Troubleshooting

- **A playing app missing from the media dots** — list what MediaRemote sees
  per app:
  `perl Source/Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl Source/Vendor/mediaremote-adapter/build/MediaRemoteAdapter.framework players`
- **Media card empty** — check the adapter:
  `perl Source/Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl Source/Vendor/mediaremote-adapter/build/MediaRemoteAdapter.framework get`
  If it errors, Apple likely changed MediaRemote; update the vendored
  `mediaremote-adapter` (github.com/ungive/mediaremote-adapter). The app
  falls back to Music/Spotify AppleScript automatically.
- **Music/Spotify fallback silent, no prompt** — a cached Automation denial
  (error -1743 in the app's stderr). Reset with
  `tccutil reset AppleEvents com.harshjha.NotchIsland` and relaunch.
- **No menu-bar capsule icon** — macOS hides overflowing status items on
  notched Macs; use the island's gear button instead.
- **Island misplaced after display changes** — it re-anchors on
  screen-parameter notifications; if it ever sticks, quit and relaunch.

## Known limitations

- Network calls are limited to two user-sanctioned fetches: the weather
  query (open-meteo.com) and Spotify cover art (Spotify's CDN — Spotify only
  exposes artwork as an HTTPS URL, once per track change). Music artwork
  comes locally over Apple Events.

- On LCD MacBooks (Air), the expanded box's pure-black background is slightly
  lighter than the physical notch cutout — backlight physics, not fixable in
  software; only OLED/mini-LED panels can render "dead" black.
