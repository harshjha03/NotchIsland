# NotchIsland

A Dynamic Island for the MacBook notch. Native Swift 6 + SwiftUI/AppKit,
non-sandboxed, menu-bar only (no Dock icon).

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

## Current features (Phases 0–5)

- Black island merged with the notch; floating capsule on non-notched displays.
- Hover the notch to expand (0.15s dwell filters accidental pass-throughs);
  spring-animated. Drag a file toward the notch to expand and drop it.
- **Media (system-wide)** — opt-in (Settings → Media). Now-playing card with
  artwork, transport, progress; live pill with equalizer while collapsed;
  two-finger swipes over the media card: horizontal skips, vertical switches
  player (fallback mode). Primary source is the **vendored MediaRemote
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
  (built-in + Bluetooth); click one to route sound there, checkmark marks
  the current output. Connected Bluetooth devices show battery % when the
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

## Permissions

Everything except Media is zero-permission by design.

- **Media** (off by default): enabling it sends Apple Events to Music/Spotify,
  which triggers macOS's one-time **Automation** consent prompt per player —
  the first time that player is running while the widget is on. Until Phase 6
  packages a real `.app`, the prompt is attributed to the terminal that
  launched the binary; revoke/re-grant under System Settings → Privacy &
  Security → Automation. The usage string lives in `Info.plist`, embedded
  into the executable via `-sectcreate` (see `Package.swift`).
- **Camera mirror**: one-time Camera prompt on first click of the circle.

- **Launch at login** uses `SMAppService`, which requires a real `.app`
  bundle; running as a bare `swift build` binary it will show an error in
  Settings. It will work after Phase 6 packaging.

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
