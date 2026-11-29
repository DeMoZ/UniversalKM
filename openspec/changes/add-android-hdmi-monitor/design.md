# Design

## Context

See proposal.md for why. What exists (code read on 2026-11-30):

- **Device screen as a monitor** (add-android-second-display, not archived). `SecondDisplays` keeps sessions by peer ID and allows one at a time (`guard sessions.isEmpty`). `SecondDisplaySession` checks Screen Recording, installs or updates `ukm-display.apk` by versionCode, and runs `am force-stop` and then `am start -n com.universalkm.display/.DisplayActivity`. It connects with `adb forward tcp:0 localabstract:ukm_display` and reads `HELLO`. It creates `UKMVirtualDisplay` (vendor `0x756B`, product `0x4B44`, serial = peer + 1, `hiDPI = 0`, so points = pixels), captures it with `DisplayCapture`, encodes it with `DisplayEncoder` (12 / 6 Mbit/s for USB / Wi‑Fi) and places it at the device's layout rectangle (`CGConfigureDisplayOrigin`). `ROTATED` changes the mode. `finish` removes the forward and runs `am force-stop` on the whole package.
- **Receiver** `android/display` (Java, minSdk 31, targetSdk 34, no permissions): one `DisplayActivity` with a `LocalServerSocket`, `MediaCodec` (`KEY_LOW_LATENCY`, `KEY_PRIORITY 0`), "Waiting for Mac…", and it closes 60 s after losing the Mac. `core/Protocol.java` mirrors `Sources/UniversalKMCore/SecondDisplay.swift` (v1, message kinds 1–7; the Mac's parser skips unknown kinds). Core Java tests run without the SDK (`scripts/build-display-apk.sh --test`).
- **Panel** (`MenuBarView.deviceSwitches`): the segmented "Keyboard and mouse | Monitor" picker (`DeviceModePicker`, shown for Android with adb, not saved), with switches "Keyboard and mouse" (hidden while Monitor), "Shared clipboard" and "Wi‑Fi" (the switch keeps the saved choice, and a text line under it gives the connection, `AndroidWiFiNote`), and "Files…". Status uses text plus color; the app has 10 languages (`scripts/localization.py`).
- **Layout** (`ArrangementView`, `ArrangementLayout`): the Mac displays are read-only and come from `DisplayLayoutProvider`, which drops every display with vendor `0x756B`. Devices snap to outer edges, and hand-off zones are cut where another display touches the edge. `DeviceArrangement.maxDevices = 3`.
- **Polling:** `AndroidHIDTransport` runs `dumpsys battery` every 30 s per adb device and publishes `AndroidDeviceStatus`. Choices keyed by serial are stored as sets (`androidWifiOn`).
- **Phone facts** (read-only adb, 2026-11-30, SM-G970F, Android 12, adb over Wi‑Fi `192.168.1.108:5555`, monitor on): `dumpsys display | grep "mBaseDisplayInfo=DisplayInfo{"` gives two lines, 2066 bytes, in 0.11 s. The lines are `"Built-in Screen"` (displayId 0) and `"HDMI Screen", displayId 9, … FLAG_PRESENTATION, FLAG_TRUSTED, real 2560 x 1600, … modes [{id=18, width=2560, height=1600, fps=60.01…}, {id=19, 720×480}, {id=20, 1280×720}, {id=21, 1920×1200}, …]`. No DeX "Desktop" display was listed at that moment.
- **HubBridge lessons** (`/Users/roman/Git/HubBridge/openspec/changes/mac-screen-to-monitor/design.md`, spike 2026-11-28 on the same phone):
  - A `Presentation` shown from a foreground service draws on the HDMI display, and the monitor shows it only while Samsung DeX is off. With DeX on, the monitor keeps showing DeX and nothing reports an error.
  - Display ids change when DeX is toggled or the monitor is replugged (8 → 9 → 10), and the mode depends on DeX (1280 × 720 with DeX, 2560 × 1600 without).
  - Phone screen off or locked by the power button makes the monitor go dark. The `Presentation` survives and draws again after unlock. `FLAG_KEEP_SCREEN_ON` on the presentation window keeps both screens on.
  - Android 12 cancels a `Presentation` when its display's size changes; HubBridge recreates it (300 ms delay, at most 5 times in 30 s).
  - Unplugging cancels the `Presentation`. DeX is detected with Samsung's documented `Configuration.semDesktopModeEnabled` reflection.
  - The decoder is `OMX.Exynos.avc.dec` with `FEATURE_LowLatency`.

## Goals / Non-Goals

**Goals:** plug a monitor into the phone and it becomes a Mac display without further clicks once the switch is on. The phone stays usable as a keyboard-and-mouse target at the same time. Reuse the existing virtual display, capture, encoder and receiver: one new Android component, no new Mac pipeline. Every rule (parser, start/retry, sizes, status text) is a pure function with unit tests.

**Non-Goals:** a resolution or scale picker, the phone's own screen and its HDMI monitor as monitors at once, several monitors on one phone, touch or input from the monitor, DeX mode, a picture while the phone is locked, Wi‑Fi Display / Smart View casting (it may appear as a presentation display; it is not tested or promised).

## Decisions

### D1. Spike on the phone first, with a go/no-go gate

The route in UniversalKM differs from HubBridge's: our receiver has no long-running service, and its process is started by adb. Before any other code, a minimal `MonitorService` (test pattern: moving bar, frame counter, display size; no socket yet) is built into `ukm-display.apk` and tried on the SM-G970F with DeX off. The executor runs the adb commands and reads `dumpsys`/logcat; **Roman looks at the monitor**.

| Route | How | Concern |
|---|---|---|
| R1 (planned) | `adb shell am start-foreground-service -n com.universalkm.display/.MonitorService`; the service shows a `Presentation` with `FLAG_NOT_FOCUSABLE`, `FLAG_NOT_TOUCHABLE` and `FLAG_KEEP_SCREEN_ON` | whether Android lets the shell start a foreground service of a stopped app (shell is expected to be exempt) |
| R2 | a transparent `MonitorStartActivity` started by `am start` starts the service and finishes at once | a flash on the phone screen; foreground focus moves for a moment |
| R3 | `am start --display <id>` of a full-screen activity on the monitor | it takes input focus from the phone's app (keyboard to the phone breaks); Samsung may refuse it |

Record for the passing route, in "Spike results" at the end of this file:
- whether the pattern shows on the monitor;
- whether the phone's own screen keeps its app;
- whether keys typed on the Mac (phone in Keyboard and mouse mode) go into the phone's app;
- where the Android mouse pointer stays (the phone screen is expected);
- the phone locked and then unlocked;
- the screen timeout with the pattern on (10 min);
- the monitor unplugged and replugged (display id, `onDisplayRemoved`);
- DeX turned on while the pattern shows (what `dumpsys display` then contains, to find a DeX marker for D3);
- `getSupportedModes()` against the `dumpsys` modes;
- whether a `preferredDisplayModeId` request is honored (only noted; no resolution choice in this change).

Also note whether the tablet SM-X115 lists any presentation display with a USB-C adapter. It is not expected to.

**Gate:** GO when R1 or R2 shows the pattern with DeX off, the phone unlocked, and the phone's own screen and HID keyboard still working. R3 alone, or nothing, means NO-GO: stop and report to Roman.

### D2. What an Android device can offer, and what runs at once

A device has its own screen (the existing picker: Keyboard and mouse | Monitor) and at most one external monitor (the first presentation display that is not built in, in `dumpsys` order).

- **Phone screen in Keyboard and mouse mode + HDMI monitor at once:** supported. This is the main case: the phone is on the hub, and the Mac drives both the monitor and the phone's input. The monitor session never adds the peer to `AppStateManager.monitorPeers`, so the HID zone and binding stay.
- **Phone screen as Monitor + its HDMI monitor at once:** not in this change. It needs two sessions in one receiver process, and `am force-stop` (used by the screen session) would kill both. It would double the video over one phone's Wi‑Fi. A phone on a hub with a big monitor gains little from also being a small one. While the picker says Monitor, the HDMI session stops or does not start. Its switch stays on, and its line says it waits. When the picker returns to Keyboard and mouse, the monitor comes back by itself. The socket names are already separate (D5), so a later change can lift this.
- **Across devices:** at most **two** monitor sessions at once, for example the tablet's own screen and the phone's HDMI monitor. That is two encoders and two virtual displays, which is light on Apple Silicon. A third start is refused with a text and waits; the switch stays on. The picker shows the same text when it would be the third.

*Alternative:* keep one monitor at a time. This is rejected because it makes the tablet and the phone's monitor exclusive, and those two are Roman's two devices.

### D3. Discovery: a cheap adb poll, the receiver only while running

`AndroidHIDTransport` runs `adb -s <transport> shell 'dumpsys display | grep "mBaseDisplayInfo=DisplayInfo{"'` on each device adb reaches: every 5 s while that device's switch is on, every 15 s otherwise. A pure parser in Core (`ExternalMonitors.parse`) keeps lines with `FLAG_PRESENTATION` and returns `ExternalMonitor {displayId, name, width, height, refreshHz, modes}`. It is tested on a fixture copied from the phone (both lines above) and on synthetic lines: no presentation display, two displays, malformed text. The result goes into `AndroidDeviceStatus.externalMonitor` (the first one). If the spike finds a stable DeX marker in `dumpsys display` (D1), the same command greps it too, and `ExternalMonitor.dexOn` is set from it. Without a marker, DeX is known only once the receiver answers (D5).

While a session runs, the receiver's `DisplayListener` is the fast path (unplug, mode change). The poll only starts sessions.

*Alternatives:*
- The receiver always running with a `DisplayListener`: a process kept on the phone all the time, which Samsung's battery manager kills and the user never asked for.
- `am broadcast` to a receiver that answers with the list: it spawns the app process on every poll.
- The full `dumpsys display`: 30–60 KB instead of 2 KB.

### D4. The switch is a saved choice; the Mac starts and restarts by itself

`androidExternalMonitorOn`: a set of device serials in UserDefaults (like `androidWifiOn`). A click is the only thing that changes it. A pure Core function `ExternalMonitorStart.decide(…)` turns (choice, monitor seen, adb transport, DeX known on, picker = Monitor, sessions running, last failure and its time, failures in a row, Screen Recording state) into `start`, `wait(reason)` or `idle`. `SecondDisplays` asks it on every status change and every 5 s.

- Start when: the choice is on, a monitor is seen, adb reaches the device, no session for this target, the picker is not Monitor, fewer than two sessions, and not blocked.
- After a failure: try again after 30 s, at most 3 times in a row. After that, wait for a change: a different monitor line from the poll, the adb transport coming back, or a click off and on. The line says which.
- DeX on (from the receiver's `ENDED(dexOn)` or the poll marker): no new start until the monitor line changes. Turning DeX off changes the display id and mode, which brings it back.
- Screen Recording missing: no start until a click or an app restart. The system alert (`askForScreenRecording`) is shown only when the start came from a click. Automatic attempts show the line and an "Open Settings" button in the row.
- The monitor is unplugged: the session ends (D5); the choice stays; the poll starts the session again when the monitor is back.

*Alternative:* a button "Show the Mac on the monitor" with no saved state, like the old picker. This is rejected by the project's rule that switches keep the user's choice (fix-wifi-toggle-keeps-choice), and because plugging the monitor in again should be enough.

### D5. Receiver: a foreground service with a non-focusable Presentation

- **`MonitorService`** (`foregroundServiceType="mediaPlayback"`, permissions `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, both normal):
  - The Mac starts it with extras `width`, `height` and `name` (the monitor it saw, used to pick the same display when there are several).
  - It calls `startForeground` at once with a notification: "Showing the Mac on <monitor name>" (en, ru).
  - It listens on `localabstract:ukm_display_monitor` (the screen activity keeps `ukm_display`).
  - It stops itself 60 s after losing the Mac, when its display is removed, and when DeX goes on.
  - The Mac grants `POST_NOTIFICATIONS` with `pm grant` (shell may do that) so the notification shows on Android 13+. A refusal is ignored; the service still runs.
- **`MonitorPresentation`** on that display:
  - a black `FrameLayout` with a `SurfaceView` centered at the stream's aspect ratio (bars only if the stream was reduced, D7), and "Waiting for the Mac…" while there is no picture;
  - window flags `FLAG_KEEP_SCREEN_ON | FLAG_NOT_FOCUSABLE | FLAG_NOT_TOUCHABLE`, so the phone's app keeps the focus and the HID keyboard keeps typing there.
- **The decoding session** (socket, `HELLO`, `CONFIG`/`FRAME` into `MediaCodec`, output thread, `STATS`, key frame requests, pause/resume on surface loss) moves out of `DisplayActivity` into `StreamSession`, used by both. Touches stay in the activity only.
- **Pure rules** in `core/MonitorRules.java` (JVM tests in `CoreTests`):
  - which display to use: the presentation display matching the size and name, else the first one;
  - the stream size (D7);
  - what to do when the `Presentation` is dismissed: display gone → `ENDED(displayRemoved)`; DeX on → `ENDED(dexOn)`; else recreate it after 300 ms, at most 5 times in 30 s, then `ENDED(surfaceLost)`.
- **Phone state:**
  - `ACTION_SCREEN_OFF` / `ACTION_SCREEN_ON` / `ACTION_USER_PRESENT` plus `KeyguardManager.isKeyguardLocked` → `MONITOR_STATE(locked)`;
  - DeX through the `semDesktopModeEnabled` reflection, at start and on `onConfigurationChanged`;
  - `DisplayListener.onDisplayChanged` with a new size → `ROTATED(width, height)` (reused as "the size changed");
  - `onDisplayRemoved` of our display → `ENDED(displayRemoved)`, then stop.
- **Refusals at start**, sent as `ENDED` right after `HELLO`: DeX on (`dexOn`), no presentation display (`noDisplay`), no hardware decoder for the size (`decoder`).

*Alternatives:* show the picture from `DisplayActivity` on the monitor (route R3, focus problem); a second APK (a second install and signing for the same decoder code).

### D6. Protocol version 2

`SecondDisplay.protocolVersion` and `Protocol.VERSION` become 2; receiver `versionCode` 3, `versionName` 1.2. The Mac always installs the bundled receiver when the device has an older one, so the versions move together. A v1 receiver is never driven by a v2 Mac: the existing check says "not compatible" and the next start updates it.

| Message | Kind | Direction | Body |
|---|---|---|---|
| `HELLO` | 1 | receiver → Mac | unchanged layout. For the monitor: the stream size the receiver can show (D7) and `hardwareH264` |
| `ROTATED` | 5 | receiver → Mac | unchanged; for the monitor it means "the display mode changed" |
| `MONITOR_STATE` | 8 | receiver → Mac | `u8 flags` (bit 0 locked, bit 1 DeX on), `u16 length`, UTF-8 display name. Sent after `HELLO` and on every change |
| `ENDED` | 9 | receiver → Mac | `u8 reason`: 1 displayRemoved, 2 dexOn, 3 noDisplay, 4 decoder, 5 surfaceLost. The Mac words the reason in its own language |

Encode/parse in both languages with tests for every cut of the stream, an unknown reason, and a name of 0 and 300 bytes.

### D7. Size of the display and bitrate

- The receiver puts the monitor's current mode into `HELLO`, reduced with the same proportions (even sides) when the long side exceeds 2560 (`SecondDisplay.maxLongSide`) or `VideoCapabilities.areSizeAndRateSupported(w, h, 60)` is false for the decoder. It then halves until supported.
- The Mac creates the virtual display at exactly that size, 1:1 (points = pixels, as in add-android-second-display D9), 60 Hz. When the stream is smaller than the mode, the monitor's hardware scales it up.
- A mode change (`ROTATED`) goes through the existing `retarget()`: new mode, capture and encoder restart, and the display and its windows stay.
- Bitrate: `SecondDisplay.bitrate(overUSB:pixels:)` = the existing 12 / 6 Mbit/s × max(1, pixels / 2 400 000), at most 20 Mbit/s. The tablet's 2000 × 1200 stays the same; 2560 × 1600 gets 10 Mbit/s over Wi‑Fi. Tested; tuned in the hardware check if text smears.
- The virtual display: name `UniversalKM · <device> · HDMI`, product `0x4844`, serial = peer + 1. Vendor, product and serial make it a distinct display to macOS, which remembers where the user put it. No `CGConfigureDisplayOrigin`: the monitor is placed in macOS Settings → Displays like any monitor.

*Alternatives:*
- Always 1920 × 1080: blurry on a 2560 × 1600 monitor, and 1080p on a 16:10 monitor gives bars.
- Switch the monitor's mode with `preferredDisplayModeId`: Android 12 cancels the `Presentation` on a size change, so it is noted by the spike for a later change.

### D8. Mac session structure

- `MonitorTarget { peer, kind: .screen | .external }` keys `SecondDisplays.sessions`, `states` and `errors`. `isOn(peer)` keeps meaning the screen (picker). New `externalState(peer)` / `externalNote(peer)` feed the row.
- `SecondDisplaySession` gets `target`. For `.external` it:
  - starts with `am start-foreground-service -n …/.MonitorService --ei width … --ei height … --es name …` (no `force-stop`, which would also kill a screen session);
  - forwards `localabstract:ukm_display_monitor`;
  - uses a `Host` without a layout rectangle (no `place()`, no `deviceScreen`), and no touch injector;
  - handles `MONITOR_STATE` and `ENDED`;
  - stops with a forward removal and `am stopservice -n …/.MonitorService`.

  `.screen` behaves as today.
- `SecondDisplays` asks `ExternalMonitorStart.decide` (D4) and enforces the two-session limit and the picker rule (D2). Choosing Monitor in the picker ends the device's external session first.
- `UKMVirtualDisplay` gets a `productID` argument (`0x4B44` screen, `0x4844` external) and `+isExternalMonitorDisplayID:`.

### D9. Layout view and hand-off zones

- `DisplayLayoutProvider` keeps dropping the device-screen virtual displays (product `0x4B44`), whose place is the device rectangle. It now keeps external-monitor displays (product `0x4844`) with `DisplayInfo.acceptsDevices = false`.
- `ArrangementLayout` ignores such displays for snapping, anchors and the default place of a temporary device. It still uses them when it cuts zones, so a phone zone on an edge where the monitor display touches is cut there. The cursor then goes onto the monitor display, not into the phone.
- A device anchored to a display that disappears keeps today's fallback; this does not happen because monitor displays are never anchors.
- `ArrangementView` draws such a display like the others (wallpaper thumbnail, name from `NSScreen.localizedName`) with a small `display` symbol and the device name. The tooltip says "<device>'s monitor: arrange it in macOS Settings → Displays". No gestures.
- Tests in `ArrangementTests`: snap ignores it, default placement ignores it, zones are cut by it.

### D10. UI: how the external monitor appears in the panel

The device card today (Android with adb; see `MenuBarView.deviceSwitches`):

```
│ ▯ Galaxy S10e                                   ⌄   ⋯ │
│   ● Wi‑Fi · 84 % · charging                           │
│      [ Keyboard and mouse | Monitor ]                 │
│      Keyboard and mouse                       [ on ]  │
│      Shared clipboard                         [ on ]  │
│      Wi‑Fi                                    [ on ]  │
│      Connected over Wi‑Fi                             │
│      Files on the device                  [ Files… ]  │
```

**Option A: an "External monitor" row with its own switch (recommended).**

```
│ ▯ Galaxy S10e                                   ⌄   ⋯ │
│   ● Wi‑Fi · 84 % · charging                           │
│      [ Keyboard and mouse | Monitor ]                 │
│      Keyboard and mouse                       [ on ]  │
│      Shared clipboard                         [ on ]  │
│      Wi‑Fi                                    [ on ]  │
│      Connected over Wi‑Fi                             │
│      External monitor                         [ on ]  │
│      Showing a Mac display · 2560 × 1600 · Wi‑Fi      │
│      Files on the device                  [ Files… ]  │

  the same row in other states (the switch never changes by itself):
│      External monitor                         [ off]  │
│      HDMI Screen connected · 2560 × 1600              │
│      External monitor                         [ on ]  │
│      No monitor on the phone now. Plug one in: the    │
│      Mac display comes back by itself.                │
│      External monitor                         [ on ]  │
│      ⚠ Samsung DeX is on. Turn DeX off on the phone;  │
│      the display starts by itself.                    │
│      External monitor                         [ on ]  │
│      🔒 The phone is locked: the monitor is dark      │
│      until you unlock it.                             │
│      External monitor                         [ on ]  │
│      ⚠ Screen Recording is needed.  [ Open Settings ] │
```

The layout view with option A: the monitor is one more Mac display, drawn like the others. The phone keeps its own rectangle and zone.

```
┌───────────────────────────────────────────────────────┐
│ ┌──┐ ┌──────────────────┐┌───────────────────────┐    │
│ │▯ │▕│▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔││                       │    │
│ │S1│▕│                  ││   🖥 Galaxy S10e      │    │
│ │0e│▕│   MacBook Pro    ││                       │    │
│ └──┘ │                  ││  UniversalKM · Galaxy │    │
│      └──────────────────┘│  S10e · HDMI          │    │
│                          └───────────────────────┘    │
└───────────────────────────────────────────────────────┘
   ▕ = the phone's hand-off zone; the monitor is placed in macOS Settings → Displays
```

- *Pros:*
  - It matches what the hardware is: a second, independent output of the phone.
  - The phone can stay a keyboard-and-mouse target while it drives the monitor.
  - The switch saves the choice as the project rule requires. Plugging the monitor in is enough afterwards.
  - It sits with the device's other switches.
  - The row is hidden when no monitor is seen and the switch is off, so tablets without video out see nothing new.
- *Cons:*
  - A taller card.
  - "Monitor" in the picker and "External monitor" can be confused. The picker's help names the device's own screen, and the row's help names the plugged-in monitor.

**Option B: a third value of the picker.**

```
│      [ Keyboard and mouse | Monitor | HDMI monitor ]  │
│      Showing a Mac display · 2560 × 1600 · Wi‑Fi      │
│      Shared clipboard                         [ on ]  │
```

- *Pros:* no new row; one place to pick what the device is for.
- *Cons:*
  - It makes keyboard-and-mouse and the HDMI monitor exclusive, which is wrong for the main case (phone on the hub, typed on from the Mac).
  - The picker is not saved, so the monitor would not come back after unplugging or a restart, breaking the switches rule.
  - Three segments do not fit the 400-pt panel in German or Russian.
  - The segment would have to appear and disappear with the monitor.

**Option C: a separate rectangle in the layout view, tied to the device.**

```
┌───────────────────────────────────────────────────────┐
│ ┌──┐ ┌──────────────────┐ ┌ ─ ─ ─ ─ ─ ─ ─ ─ ┐         │
│ │▯ │▕│▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔│ 🖥 HDMI · S10e     ⏻        │
│ │S1│▕│   MacBook Pro    │ │  drag me          │       │
│ │0e│▕│                  │  ─ ─ ─ ─ ─ ─ ─ ─ ─          │
│ └──┘ └──────────────────┘   ╲ dotted link to the phone│
└───────────────────────────────────────────────────────┘
```

- *Pros:* one place for "where is what"; the monitor can be dragged like devices.
- *Cons:*
  - The layout's rectangles are hand-off targets sized by the device's physical size. A desk monitor is neither, and its physical size is unknown.
  - It needs a new kind of layout item, its own persistence, drag rules and a switch inside the layout. It also competes with macOS Settings → Displays, where users already arrange monitors.
  - `maxDevices = 3` and zone logic would need exceptions.
  - It is the largest change for the least gain.

**Recommendation: A.** Specs and tasks follow it. The layout part of C is kept in its cheap form: the monitor is drawn as a read-only Mac display (D9).

Row details (option A):
- **Shown** for an Android device with adb when a monitor is seen now or its switch is on.
- **Title:** "External monitor". **Help:** "Show a Mac display on the monitor plugged into this device (USB‑C hub or adapter). Stays on: the display comes back whenever the monitor is connected."
- **The line under the switch** is a pure Core function `ExternalMonitorNote.make(…)` (tested for every branch and its priority):

  | State | Text |
  |---|---|
  | off | `<name> connected · W × H` |
  | on, no adb | "The device is not connected through adb." |
  | on, waiting for the picker | "Waits while the device's own screen is a monitor." |
  | on, two monitors already | "Two monitors are on already. Turn one off to use this one." |
  | on, no monitor | "No monitor on the device now. Plug one in: the Mac display comes back by itself." |
  | on, DeX | "Samsung DeX is on. Turn DeX off on the phone; the display then starts by itself." |
  | on, Screen Recording | "Screen Recording is needed to send the display." plus an [Open Settings] button |
  | on, starting | the session's phases ("Installing the receiver on the device…", "Connecting…", "Creating the display…") |
  | on, running | "Showing a Mac display · W × H · USB/Wi‑Fi" |
  | on, running, locked | "The phone is locked: the monitor is dark until you unlock it." |
  | on, failed | the error, then "Tries again in 30 s." or "Turn the switch off and on to try again." |

- **Status is never color alone:** warnings get an SF Symbol (`exclamationmark.triangle`, `lock.fill`) and words. Orange is only an extra.
- **Strings:** the existing session phases are reused. The new strings go into all 10 languages; en and ru are checked by hand.

### D11. Transport

`MotionCameras.transport(peer)` gives the adb transport, the cable first. A phone on a USB-C hub has its only port on the hub, so in practice the monitor runs over adb Wi‑Fi. That is also why the Wi‑Fi switch and its restore matter here. The running line names the link, and the bitrate follows it (D7).

## Risks / Trade-offs

- [Android refuses a shell-started foreground service of a stopped app] → the spike decides; route R2 (trampoline activity) is the fallback, at the cost of a short flash on the phone screen.
- [Samsung keeps DeX on the monitor] → a start is refused with a clear line; the start is automatic after DeX is turned off (D4).
- [The `Presentation` takes focus anyway and the HID keyboard types into nothing] → the spike checks it with `FLAG_NOT_FOCUSABLE`; if it still takes focus, NO-GO for the keyboard-and-mouse plus monitor case, and the spec's coexistence requirement goes back to Roman.
- [`dumpsys display` text differs on another vendor or Android version] → the parser only needs `displayId`, the quoted name, `FLAG_PRESENTATION`, `real W x H` and the modes. Unknown text means no monitor (never a crash), and the fixture test protects the known format.
- [Video and HID share the phone's Wi‑Fi: keyboard and mouse lag while the monitor streams] → measured in the hardware check; the bitrate formula can be lowered for Wi‑Fi.
- [The phone's screen stays on at its brightness while the monitor is on (power group)] → documented. The phone is usually on a powered hub, and dimming it is a later change.
- [macOS moves windows off when the monitor or the connection goes away] → normal macOS behavior. The display's identity is stable, so macOS remembers its place.
- [Automatic restarts loop on a broken device] → at most 3 tries 30 s apart, then wait for a change (D4).
- [Two encoders on the Mac at once] → limit of two sessions; measured in the hardware check.

## Migration Plan

- New UserDefaults key `androidExternalMonitorOn`, empty by default: nothing turns on by itself after the update.
- Receiver v2 (versionCode 3) installs over v1 by itself on the first start, with the same signing key (`ukm-motion`).
- Rollback to 0.1.20: that app does not downgrade the receiver (3 ≥ 2), and its v1 check says "not compatible". Fix: `adb uninstall com.universalkm.display`, after which the old app installs its own receiver. The release notes mention it.
- Version: the app goes to **0.1.21** (`CFBundleShortVersionString`, `CFBundleVersion` 22) in a separate release branch after the change, with `docs/releases/v0.1.21.md` in English. The tag and the merge to `main` are Roman's steps.

## Open Questions

These do not change the approach or the tasks; the defaults below are in the specs.

- Resolution: the current monitor mode (2560 × 1600 on Roman's monitor) at 1:1. A "Resolution" menu with the monitor's modes may follow after the hardware check, if text is too small or Wi‑Fi too soft.
- Locked phone: the Mac display stays while the phone is locked (windows stay where they are; the line says why the monitor is dark). The alternative would remove it after some minutes.
- Phone screen: it stays on while the monitor runs (needed so the monitor stays on). Dimming it is a later change.

## Spike results

(Task 1.2, filled as the spike goes. Route R1, SM-G970F, Android 12, DeX off, 2026-11-30. "dumpsys/logcat" = read by the executor over adb; "seen" = Roman looked at the monitor.)

| Item | Result | Source |
|---|---|---|
| Shell starts the foreground service of the stopped app (R1) | yes: `am start-foreground-service -n com.universalkm.display/.MonitorService` returns no error; `isForeground=true`, type mediaPlayback | dumpsys activity services, 2026-11-30 |
| `Presentation` shows on the HDMI display | window `ty=PRESENTATION` on `mDisplayId=9`, logcat "presentation shown on display 9" | dumpsys window, logcat, 2026-11-30 |
| `TYPE_APPLICATION_OVERLAY` for the window | refused (`permission denied for window type 2038`, needs SYSTEM_ALERT_WINDOW); the default Presentation type works without a permission, so do not set a type | logcat, 2026-11-30 |
| Pattern visible on the monitor | pending Roman | seen |
| Phone's own screen keeps its app | focus stays on display 0 (`mCurrentFocus` = the foreground app on display 0; display 9 has no focus, no tasks) | dumpsys window displays, 2026-11-30 |
| Keys typed on the Mac reach the phone's app | pending | |
| Mouse pointer location | pending | |
| Phone locked, then unlocked | pending | |
| Screen timeout with the pattern on | pending (`screen_off_timeout` setting reads null, the system default applies) | |
| Monitor unplugged and replugged | pending | |
| DeX turned on while the pattern shows | pending | |
| DeX marker in the full `dumpsys display` with DeX off | none in the display records; the only "DeX" text is `Samsung DeX` among remembered Wi-Fi display entries (not a state); `sem_desktop_mode_enabled` secure setting reads null | dumpsys display, 2026-11-30 |
| `getSupportedModes()` vs dumpsys modes | pending; dumpsys modes of the HDMI display: 18 = 2560x1600@60.01, 19 = 720x480, 20 = 1280x720, 21 = 1920x1200, 22 = 640x480 | dumpsys display |
| `preferredDisplayModeId` honored | pending (note only) | |
| SM-X115 presentation display with a USB-C adapter | not checked (no adapter, tablet not connected to this task) | |

Fixture: `Tests/UniversalKMCoreTests/Fixtures/adb/dumpsys-display-hdmi.txt` holds the two `mBaseDisplayInfo` lines (DeX off): "Built-in Screen" id 0, and "HDMI Screen" id 9 with `FLAG_PRESENTATION`, 2560 x 1600, type EXTERNAL.
