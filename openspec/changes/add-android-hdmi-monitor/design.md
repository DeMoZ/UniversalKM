# Design

## Context

See proposal.md for why. What exists (code read on 2026-11-30):

- **Device screen as a monitor** (add-android-second-display, not archived). `SecondDisplays` keeps sessions by peer ID and allows one at a time (`guard sessions.isEmpty`). `SecondDisplaySession` checks Screen Recording, installs or updates `ukm-display.apk` by versionCode, and runs `am force-stop` and then `am start -n com.universalkm.display/.DisplayActivity` (`SecondDisplaySession.swift` line 107–108). It connects with `adb forward tcp:0 localabstract:ukm_display` and reads `HELLO`. It creates `UKMVirtualDisplay` (vendor `0x756B`, product `0x4B44`, serial = peer + 1, `hiDPI = 0`, so points = pixels), captures it with `DisplayCapture`, encodes it with `DisplayEncoder` in `SecondDisplayMedia.swift` (`SecondDisplay.bitrate(overUSB:)` = 12 / 6 Mbit/s for USB / Wi‑Fi, set once as `AverageBitRate` and `DataRateLimits`) and places it at the device's layout rectangle (`CGConfigureDisplayOrigin`). `ROTATED` changes the mode. `finish` removes the forward and runs `am force-stop` on the whole package (line 477). `ensureReceiver` runs `adb install -r` (line 314) when the bundled versionCode is newer; Android kills the package's process on that replace. `removeStaleForwards` removes old forwards whose remote is `SecondDisplay.socket`.
- **Receiver** `android/display` (Java, minSdk 31, targetSdk 34, permissions: foreground service, its notification): one `DisplayActivity` (`launchMode="singleTask"`, exported) with a `LocalServerSocket`, `MediaCodec` (`KEY_LOW_LATENCY`, `KEY_PRIORITY 0`), "Waiting for Mac…", and it closes 60 s after losing the Mac. Its accept loop runs one client at a time on the accept thread: a second client waits until the first one ends. `core/Protocol.java` mirrors `Sources/UniversalKMCore/SecondDisplay.swift` (v1, message kinds 1–7; the Mac's parser skips unknown kinds). Core Java tests run without the SDK (`scripts/build-display-apk.sh --test`).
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

**Goals:** plug a monitor into the phone and it becomes a Mac display without further clicks once the switch is on. The phone's own screen and its monitor work independently (Roman, 2026-11-30): while the monitor is a Mac display, the phone's screen is a normal phone, a keyboard-and-mouse target, or a second Mac display through the picker, and changing one never stops or restarts the other. Reuse the existing virtual display, capture, encoder and receiver: one new Android component, no new Mac pipeline. Every rule (parser, start/retry, sizes, status text) is a pure function with unit tests.

**Non-Goals:** a resolution or scale picker, several external monitors on one phone, touch or input from the monitor, DeX mode, a picture while the phone is locked, Wi‑Fi Display / Smart View casting (it may appear as a presentation display; it is not tested or promised).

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
- whether a `preferredDisplayModeId` request is honored (only noted; no resolution choice in this change);
- the service and `DisplayActivity` (picker Monitor) in one process at once: both windows shown, and neither ends the other;
- two H.264 decoders at once (D5 "Decoders"): the activity decoding the Mac's 1080 × 2280 stream and a second decoder of 2560 × 1600 created, configured and started by the service, with `getMaxSupportedInstances()` and `getSupportedPerformancePoints()` of the decoder logged; if the second one fails, the largest of 1920 × 1200 and 1280 × 800 that works.

The executor can check that the monitor shows our window without asking Roman: the HDMI `DisplayDeviceInfo` in `dumpsys display` has `mCurrentLayerStack` equal to the logical display's layer stack (10 on 2026-11-30) while a `Presentation` is shown, and `0` (Samsung mirrors the phone screen) when none is. Roman still confirms the picture once per route.

Also note whether the tablet SM-X115 lists any presentation display with a USB-C adapter. It is not expected to.

**Gate:** GO when R1 or R2 shows the pattern with DeX off, the phone unlocked, and the phone's own screen and HID keyboard still working. R3 alone, or nothing, means NO-GO: stop and report to Roman.

### D2. What an Android device can offer, and what runs at once

A device has two independent **targets**: its own screen (`.screen`, chosen with the existing picker: Keyboard and mouse | Monitor) and at most one external monitor (`.external`, the first presentation display that is not built in, in `dumpsys` order, with its own saved switch). Roman's rule (2026-11-30): the two work independently of each other and of what the phone's screen shows.

- **Phone screen in normal use or Keyboard and mouse mode + HDMI monitor:** supported. The phone is on the hub, and the Mac drives both the monitor and the phone's input. The external session never adds the peer to `AppStateManager.monitorPeers`, so the HID zone and binding stay.
- **Phone screen as Monitor + HDMI monitor:** supported. Two virtual displays, two Mac sessions, two receiver components in one process (D5), two sockets, two decoders. The spike showed both windows at once in one process (2026-11-30 15:34).
- **Independence:** choosing Monitor or Keyboard and mouse in the picker never stops, restarts or reconfigures the external session, and turning the External monitor switch on or off never touches the screen session. The only shared things are the adb transport, the Wi‑Fi bitrate budget of the device (D7, a live bitrate change, no restart) and the receiver's version: an APK update ends both and starts both again (D8). Nothing on the Mac side runs `am force-stop` outside that update.
- **Across devices:** one screen session and one external session per device, and at most **four** sessions in all (`SecondDisplays.maxSessions = 4`). macOS documents no small limit on `CGVirtualDisplay`, and each session is one VideoToolbox encoder and one virtual display, which Apple Silicon handles several of. Four covers Roman's largest real case (tablet screen + phone screen + phone HDMI = three) with one spare. The cap exists because nothing above three is tested; raising it is a one-constant change after a hardware check. A start beyond the cap is refused with a text and waits; the switch stays on. The picker shows the same text when it would be the fifth.

*Alternatives:*
- At most two sessions, and the picker's Monitor pausing the HDMI monitor (the plan before 2026-11-30). Rejected by Roman: the phone screen and the monitor must not depend on each other.
- No cap at all. Rejected for now: an untested fifth encoder could make every display stutter; the cap gives a clear line instead.

### D3. Discovery: a cheap adb poll, the receiver only while running

`AndroidHIDTransport` runs `adb -s <transport> shell 'dumpsys display | grep -E "mBaseDisplayInfo=DisplayInfo\{|DisplayDeviceInfo\{|mCurrentLayerStack="'` on each device adb reaches: every 5 s while that device's switch is on, every 15 s otherwise (about 5 KB). A pure parser in Core (`ExternalMonitors.parse`) keeps logical displays with `FLAG_PRESENTATION` and returns `ExternalMonitor {displayId, name, width, height, refreshHz, modes, showsMirror}`. `showsMirror` comes from the matching `DisplayDeviceInfo{"<name>"…}` and the `mCurrentLayerStack=` line after it: `0` means the monitor mirrors the phone screen (no `Presentation` of ours on it), any other value means it shows its own logical display. A device without these lines gives `showsMirror = nil` (unknown), never an error.

Display ids and mode ids are not stable: a replug on 2026-11-30 moved the HDMI display from id 9 to 10 and its modes from 18–22 to 23–27. The parser and the Mac never keep an id across polls; a monitor is the same one when its name and size match, and any change of id, size or name is "the monitor line changed" for D4. The parser is tested on fixtures copied from the phone (id 9 with layer stack 0; id 10 with layer stack 10) and on synthetic lines: no presentation display, two displays, malformed text. The result goes into `AndroidDeviceStatus.externalMonitor` (the first one). If the spike finds a stable DeX marker in `dumpsys display` (D1), the same command greps it too, and `ExternalMonitor.dexOn` is set from it. Without a marker, DeX is known only once the receiver answers (D5).

While a session runs, the receiver's `DisplayListener` is the fast path (unplug, mode change). The poll starts sessions and has one health check: when an external session is running and two polls in a row say `showsMirror = true` (only polls that started after the session reached running count; `AndroidDeviceStatus.monitorPolledAt` carries the start time of the poll behind the data, and a poll that changes nothing is still published while the monitor shows the mirror; a locked phone resets the count), our picture is gone from the monitor although the receiver did not say so; the Mac ends the session with "The monitor went back to the phone's picture." and D4 counts it as a failure (try again after 30 s).

*Alternatives:*
- The receiver always running with a `DisplayListener`: a process kept on the phone all the time, which Samsung's battery manager kills and the user never asked for.
- `am broadcast` to a receiver that answers with the list: it spawns the app process on every poll.
- The full `dumpsys display`: 30–60 KB instead of 2 KB.

### D4. The switch is a saved choice; the Mac starts and restarts by itself

`androidExternalMonitorOn`: a set of device serials in UserDefaults (like `androidWifiOn`). A click is the only thing that changes it. A pure Core function `ExternalMonitorStart.decide(…)` turns (choice, monitor seen, adb transport, DeX known on, sessions running in all, last failure and its time, failures in a row, Screen Recording state) into `start`, `wait(reason)` or `idle`. `SecondDisplays` asks it on every status change and every 5 s.

- Start when: the choice is on, a monitor is seen, adb reaches the device, no session for this target, fewer than `maxSessions` (4) sessions in all, and not blocked. The picker and the device's screen session are not inputs: they never make the external target wait.
- After a failure: try again after 30 s, at most 3 times in a row. After that, wait for a change: a different monitor line from the poll, the adb transport coming back, or a click off and on. The line says which.
- DeX on (from the receiver's `ENDED(dexOn)` or the poll marker): no new start until the monitor line changes. Turning DeX off changes the display id and mode, which brings it back.
- Screen Recording missing: no start until a click or an app restart. The system alert (`askForScreenRecording`) is shown only when the start came from a click. Automatic attempts show the line and an "Open Settings" button in the row.
- The monitor is unplugged: the session ends (D5); the choice stays; the poll starts the session again when the monitor is back.

*Alternative:* a button "Show the Mac on the monitor" with no saved state, like the old picker. This is rejected by the project's rule that switches keep the user's choice (fix-wifi-toggle-keeps-choice), and because plugging the monitor in again should be enough.

### D5. Receiver: a foreground service with a non-focusable Presentation

- **Two independent components in one process.** `DisplayActivity` (the device's screen, socket `ukm_display`) and `MonitorService` (the external monitor, socket `ukm_display_monitor`) each own their `LocalServerSocket`, their `StreamSession`, their `MediaCodec` and their lifetime. They share code and no state, except one read-only flag (`DisplayActivity.decoding`, for the decoder reserve below). The activity finishing never stops the service, and the service stopping never finishes the activity. The foreground service keeps the process alive on its own when the activity is gone; the spike ran both in one process (2026-11-30 15:34).
- **`MonitorService`** (`foregroundServiceType="mediaPlayback"`, permissions `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, both normal):
  - The Mac starts it with extras `width`, `height` and `name` (the monitor it saw, used to pick the same display when there are several).
  - It calls `startForeground` at once with a notification: "Showing the Mac on <monitor name>" (en, ru).
  - It listens on `localabstract:ukm_display_monitor` (the screen activity keeps `ukm_display`).
  - It stops itself on `STOP` from the Mac (D6), 60 s after losing the Mac, when its display is removed, and when DeX goes on. A second `am start-foreground-service` while it runs (a cut-short earlier Mac run) is delivered to `onStartCommand` and keeps the running `Presentation`.
  - It follows its display by name and size, never by a kept id: after a replug the display comes back with a new id (9 → 10 on 2026-11-30), and a new Mac start picks it.
  - The Mac grants `POST_NOTIFICATIONS` with `pm grant` (shell may do that) before it starts the service, so the notification shows on Android 13+ from the first start. A refusal is ignored; the service still runs.
- **`MonitorPresentation`** on that display:
  - a black `FrameLayout` with a `SurfaceView` centered at the stream's aspect ratio (bars only if the stream was reduced, D7), and "Waiting for the Mac…" while there is no picture;
  - window flags `FLAG_KEEP_SCREEN_ON | FLAG_NOT_FOCUSABLE | FLAG_NOT_TOUCHABLE`, so the phone's app keeps the focus and the HID keyboard keeps typing there.
- **The decoding session** (socket, `HELLO`, `CONFIG`/`FRAME` into `MediaCodec`, output thread, `STATS`, key frame requests, pause/resume on surface loss) moves out of `DisplayActivity` into `StreamSession`, one instance per component. Touches stay in the activity only.
  - The accept loop runs each client on its own thread, and a new client closes the current one: a session left over from a cut-short Mac run (the Mac quit or lost Wi‑Fi without `STOP`) never blocks the next start.
  - `STOP` (D6) ends the component at once: the activity calls `finish()`, the service `stopSelf()`. A lost connection without `STOP` keeps today's 60 s wait for the Mac.
  - The activity also finishes on an intent with `--ez stop true` (`onNewIntent`, or in `onCreate` before any content). The Mac uses it only when `STOP` could not be sent and `dumpsys activity activities` still lists the activity, so it never starts the activity just to stop it.
- **Decoders.** Each component creates, configures and starts its `MediaCodec` for the announced size before it sends `HELLO`, so a decoder that cannot be created is known before the Mac builds a display.
  - The service: when the activity is not decoding, it also creates a probe decoder at the device's screen size and releases it, so the screen can still become a monitor later. It steps the stream size down (2560 × 1600 → 1920 × 1200 → 1280 × 800, same proportions, even sides) until both fit, or only its own when the activity is already decoding. None fits → `ENDED(decoder)`.
  - The activity: when its decoder cannot be created, it sends `ENDED(decoder)` after `HELLO`. The Mac's picker line then says that the device cannot decode another picture now, and the HDMI monitor is not touched (independence wins over the screen; the reserve above makes this rare).
  - The spike (D1) records whether the Exynos S10e takes 1080 × 2280 and 2560 × 1600 at once. Throughput at 60 fps on both is measured in the hardware check; if frames drop, the first step of the HDMI size list is lowered.
- **Pure rules** in `core/MonitorRules.java` (JVM tests in `CoreTests`):
  - which display to use: the presentation display matching the size and name, else the first one;
  - the stream size and its step-down list when decoders cannot be created (D5 "Decoders", D7);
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
| `ENDED` | 9 | receiver → Mac | `u8 reason`: 1 displayRemoved, 2 dexOn, 3 noDisplay, 4 decoder, 5 surfaceLost. The Mac words the reason in its own language. The screen activity sends it too (`decoder`, D5) |
| `STOP` | 10 | Mac → receiver | empty. The component on this socket ends at once (activity `finish()`, service `stopSelf()`); the other component is not touched |

Encode/parse in both languages with tests for every cut of the stream, an unknown reason, and a name of 0 and 300 bytes.

### D7. Size of the display and bitrate

- The receiver puts the monitor's current mode into `HELLO`, reduced with the same proportions (even sides) when the long side exceeds 2560 (`SecondDisplay.maxLongSide`) or `VideoCapabilities.areSizeAndRateSupported(w, h, 60)` is false for the decoder. It then halves until supported, and steps further down when the decoder cannot be created next to the screen's (D5 "Decoders").
- The Mac creates the virtual display at exactly that size, 1:1 (points = pixels, as in add-android-second-display D9), 60 Hz. When the stream is smaller than the mode, the monitor's hardware scales it up.
- A mode change (`ROTATED`) goes through the existing `retarget()`: new mode, capture and encoder restart, and the display and its windows stay.
- Bitrate of one session: `SecondDisplay.bitrate(overUSB:pixels:)` = the existing 12 / 6 Mbit/s × max(1, pixels / 2 400 000), at most 20 Mbit/s. The tablet's 2000 × 1200 stays the same; 2560 × 1600 gets 10.2 Mbit/s over Wi‑Fi.
- Two sessions of one device share its link (the same adb transport, D11). `SecondDisplay.bitrates(overUSB:pixels:[…])` gives each session its own bitrate, and when their sum exceeds the device's budget, it scales all of them by the same factor to fit. The budget is **14 Mbit/s over Wi‑Fi** and **30 Mbit/s over USB**, which leaves room for HID and adb on the same link. Example over Wi‑Fi: phone screen 1080 × 2280 (6.2 alone) + HDMI 2560 × 1600 (10.2 alone) = 16.4 → scaled to 5.3 + 8.7. A single session always fits its budget (at most 10.2 Mbit/s over Wi‑Fi at 2560 × 1600, at most 20 over USB), so it is never scaled. Sessions of different devices do not share a budget.
- When the device's second session starts or ends, `SecondDisplays` sets the new bitrate on the running session's encoder live (`DisplayEncoder.setBitrate`, `VTSessionSetProperty` of `AverageBitRate` and `DataRateLimits`): no restart, no new key frame needed. Both rules are tested; the budget is tuned in the hardware check if text smears or HID lags.
- The virtual display: name `UniversalKM · <device> · HDMI`, product `0x4844`, serial = peer + 1. Vendor, product and serial make it a distinct display to macOS, which remembers where the user put it. No `CGConfigureDisplayOrigin`: the monitor is placed in macOS Settings → Displays like any monitor.

*Alternatives:*
- Always 1920 × 1080: blurry on a 2560 × 1600 monitor, and 1080p on a 16:10 monitor gives bars.
- Switch the monitor's mode with `preferredDisplayModeId`: Android 12 cancels the `Presentation` on a size change, so it is noted by the spike for a later change.

### D8. Mac session structure

- **Keys.** `MonitorTarget { peer, kind: .screen | .external }` keys `SecondDisplays.sessions`, `states` and `errors`. The peer is the device (one adb serial; the saved choice is by serial, D4), so a device has up to two sessions side by side. `isOn(peer)` keeps meaning the screen (picker). New `externalState(peer)` / `externalNote(peer)` feed the row. The two sessions of a device have their own virtual display (product `0x4B44` / `0x4844`, the same serial), their own adb forward, their own socket and their own end.
- **`SecondDisplaySession` gets `target`.** For `.external` it:
  - starts with `am start-foreground-service -n …/.MonitorService --ei width … --ei height … --es name …`;
  - forwards `localabstract:ukm_display_monitor`;
  - uses a `Host` without a layout rectangle (no `place()`, no `deviceScreen`), and no touch injector;
  - handles `MONITOR_STATE` and `ENDED`;
  - stops with `STOP` on its socket, a forward removal and `am stopservice -n …/.MonitorService`.

  `.screen` keeps today's behavior except how it starts and stops (below). Its `ENDED(decoder)` gives the picker line from D5.
- **No `am force-stop` per session.** It kills the whole package, so the other target's session would die with it. Every command the Mac sends to `com.universalkm.display` today and what it becomes:

  | Where (today) | Command | Becomes |
  |---|---|---|
  | `SecondDisplaySession.run`, line 107 | `am force-stop com.universalkm.display` before the start | removed |
  | `SecondDisplaySession.run`, line 108 | `am start -n …/.DisplayActivity` | kept for `.screen`; `singleTask` brings a running activity to the front, and its new-client rule (D5) takes the new connection |
  | `SecondDisplaySession.finish`, line 477 | `am force-stop com.universalkm.display` | per target: `STOP` on the session's socket; then `.screen`: `am start -n …/.DisplayActivity --ez stop true` only if `STOP` could not be sent and `dumpsys activity activities` lists the activity; `.external`: `am stopservice -n …/.MonitorService` |
  | `SecondDisplaySession.ensureReceiver`, line 314 | `adb install -r ukm-display.apk` | kept, inside the device's update step below |
  | `SecondDisplaySession.removeStaleForwards` | removes forwards to `SecondDisplay.socket` | per target: only forwards to its own socket name, so it never removes the other session's forward |
  | (new) | `am start-foreground-service`, `am stopservice`, `pm grant … POST_NOTIFICATIONS` | `.external` only |

  `SecondDisplay` gets `monitorSocketName`, `monitorSocket` and `monitorService` next to the existing constants. `MotionCameras` and `MotionLive` drive `com.universalkm.motion` and are not affected.
- **Receiver update while the other session runs.** `ensureReceiver` runs one device at a time (a per-serial lock in `SecondDisplays`; the second session waits and checks the version again). When an install is needed and the device's other target runs, `SecondDisplays` ends that session first with the reason "updated", then the session that needs it runs `am force-stop` (the only one left, so the install starts from a clean state) and `adb install -r`. After a successful install, the starting session goes on, and the ended one is started again once with the same target, without a click; its line says "The receiver on the device was updated; the display starts again." Reason: Android kills every process of a package it replaces, so both sessions end anyway; ending the other one on purpose gives a clean end on the Mac and a reason line instead of a lost-connection error. In normal use it is not reached: both sessions of one app run the same bundled receiver, which the first start installs. It is reached when the bundled receiver is newer than the one a running session uses (a dev build whose `Resources/ukm-display.apk` was rebuilt while the app runs, since `bundled` is read on every start); the rule keeps that case clean.
- **`SecondDisplays`** asks `ExternalMonitorStart.decide` (D4) and enforces one session per target and `maxSessions` (D2). The picker and the switch never end, restart or wait for each other's session; the only cross-target actions are the update step above and the live bitrate change (D7).
- `UKMVirtualDisplay` gets a `productID` argument (`0x4B44` screen, `0x4844` external) and `+isExternalMonitorDisplayID:`.

**Review round 1 (2026-11-30), decisions that refine D3, D5 and D8:**

- **Stopping during a start.** `SecondDisplaySession.run` checks `stopped` after every await and throws a private cancellation; whatever the run already did on the device (`startedOnDevice`, the forward's port) is released by the session itself: by `finish`'s cleanup when it comes later, or by the run task after it unwinds when `finish` was first. The service or activity never stays for 60 s and no forward leaks, also when a session is ended by the receiver update while it waits for the per-device lock.
- **Update restarts** are the pure `UpdateRestarts` (Core): a restart mark is dropped by a user click on that display, and when the installing session ends without reaching running. A session's `onEnd` and `onPhase` are ignored when it is not the target's current session, and `startScreen` never starts a second session for a target.
- **Marks that block a restart** (`removed`, `dexBlocked`) are dropped by the next poll that reports no monitor or another monitor line (`ExternalMonitorStart.retained`). The "updated" mark of a target is dropped by any later end that is not an update and by a user click on that target.
- **A refused external start never makes a Mac display.** After `HELLO` the Mac waits (up to 3 s) for the first `MONITOR_STATE`, which the service sends right after a good `HELLO`; an `ENDED` in the meantime ends the start with its reason. Without either, the start fails with "The receiver on the device does not answer."
- **Lost Wi‑Fi.** The receiver sends `STATS(0, 0)` as a heartbeat when it has sent nothing for 0.9 s (checked every 0.5 s), in every state including locked and paused; real `STATS` still go about once a second while decoding. The Mac ends a running session when nothing at all came from the receiver for 3 s (`SecondDisplay.receiverSilent`) with "The connection to the device was lost." `STATS(0, 0)` is not logged.
- **Security.** `MonitorService` needs `android.permission.DUMP` to be started or stopped, which the adb shell holds and apps normally do not. Both sockets accept only a peer with uid 2000 (shell) or 0 (what `adb forward` shows), checked with `LocalSocket.getPeerCredentials` (`MonitorRules.peerAllowed`).
- **Decoder waits for the surface.** When `CONFIG` arrives while the `Presentation` has no surface (it is being recreated), the receiver keeps the size and parameter sets and starts the decoder in `resume()` when the surface is back, then asks for a key frame, instead of closing the connection.
- **Resize.** After the capture and encoder restart for a new size, the session's `streamSize` is the new size, `SecondDisplays` splits the bitrates again, and the row is redrawn. The split is per link: sessions of one device that run over USB and over Wi‑Fi at once each get their own link's budget.
- **Screen Recording.** Only a user click on the switch or the picker calls `CGRequestScreenCaptureAccess()`; the app shows no alert of its own, the row's line "Screen Recording is needed to send the display." with "Open Settings" is the path. An automatic start, including the restart after an update, asks for nothing.
- **Quit.** `applicationWillTerminate` sends `STOP` and then runs the forward removals and `am stopservice` / the activity stop in parallel, with at most about 1.3 s in all.
- **Phone state.** `locked` is `!PowerManager.isInteractive() || KeyguardManager.isKeyguardLocked()`, so a screen turned off counts as locked before the keyguard shows.

**Review round 2 (2026-11-30), decisions that refine D3, D5 and D8:**

- **Wake lock.** The receiver heartbeat is a thread, and a thread stops while the CPU sleeps, so a locked phone looked silent and the Mac's watchdog ended the display. `StreamSession` now holds a `PARTIAL_WAKE_LOCK` (`android.permission.WAKE_LOCK`) from the moment a Mac client connects until that client ends, `close()` is called or the component is destroyed; both `DisplayActivity` and `MonitorService` use `StreamSession`, so both components hold it. Battery cost: while a Mac display is connected the CPU of the phone cannot sleep (the screen may). Nothing is held while the receiver only waits. Receiver versionCode 4.
- **Watchdog.** The silence limit is 3 s and the session ends only after two silent ticks in a row (`SecondDisplay.ReceiverWatchdog`), so one tick after a stalled main thread never ends it. Round 3 removed the longer limit for a locked phone and set the tick to 0.5 s.
- **Picker and Screen Recording.** The device picker shows an "Open Settings" button (Screen Recording pane) while the last screen session ended with `needsScreenRecording` and the monitor is off. The extra alert stays removed; the two alert strings are gone from the localization.
- **"Updated" line.** `UpdateRestarts.installerEnded` returns the kinds it dropped, and `SecondDisplays` removes `updated` for them, so a failed or stopped installing session leaves no stale line.
- **Stop during a start.** The start task holds the session strongly; `finish` calls `onEnd` at once, and the device release (`forward --remove`, `stopservice` / activity stop) waits until the run task has unwound, so it sees the final `port` and `startedOnDevice`.
- **Marks and polls.** `removed` and `dexBlocked` are judged only by a poll adb really answered (`adbReachable` and `monitorPolledAt` moved forward, `ExternalMonitorStart.retained(…polledAt:previousPolledAt:)`). A poll with an unchanged mirror monitor re-publishes only while the device's switch is on.
- **Cleanups.** `MonitorRules.canStartCodec` takes only the surface. `pm grant … POST_NOTIFICATIONS` runs before `am start-foreground-service`.

**Review round 3 (2026-11-30), decisions that refine D3, D5 and D8:**

- **One silence limit.** The 30 s limit for a locked phone is gone (it broke "connection lost, display removed within 5 s"); the receiver's `PARTIAL_WAKE_LOCK` keeps heartbeats going while locked. The Mac ticks the watchdog every 0.5 s with a 3 s silence limit and two silent ticks, so the worst case is at most 4.5 s after the last data (tested in the pure part), plus teardown.
- **Wake lock races.** `StreamSession` installs a client under the lock that holds the wake lock and refuses it when closing; an ending client drops itself and releases the lock only if it is still the current client, so a late old client never releases or clears the new one's. `close()` closes the last client again after the acceptor has joined.
- **Stop during the handshake.** The in-flight attempt connection is kept and cancelled by `finish` and by quit; each attempt is also cancelled when the 12 s deadline passes.
- **Screen Recording mark** is cleared at the top of `startScreen`, before the cap and no-adb exits.
- `MonitorRules.canStartCodec` is inlined as a null check.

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

With the picker on Monitor the card keeps the same row; only the Keyboard and mouse switch is hidden, as today. Both run at once:

```
│      [ Keyboard and mouse | Monitor ]                 │
│      Monitor on                                       │
│      Shared clipboard                         [ on ]  │
│      Wi‑Fi                                    [ on ]  │
│      External monitor                         [ on ]  │
│      Showing a Mac display · 2560 × 1600 · Wi‑Fi      │
```

The layout view with option A: the monitor is one more Mac display, drawn like the others. The phone keeps its own rectangle and zone (or, with the picker on Monitor, its screen display at that rectangle).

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
  - The phone can stay a keyboard-and-mouse target, or be a second Mac display, while it drives the monitor: the picker and the switch are independent.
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
  - It makes keyboard-and-mouse, the phone screen as a monitor and the HDMI monitor exclusive, which breaks Roman's rule that they work independently.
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
  | on, cap reached | "Four Mac displays run on devices already. Turn one off to use this one." |
  | on, no monitor | "No monitor on the device now. Plug one in: the Mac display comes back by itself." |
  | on, DeX | "Samsung DeX is on. Turn DeX off on the phone; the display then starts by itself." |
  | on, Screen Recording | "Screen Recording is needed to send the display." plus an [Open Settings] button |
  | on, starting | the session's phases ("Installing the receiver on the device…", "Connecting…", "Creating the display…"); after an update started by the other target: "The receiver on the device was updated; the display starts again." |
  | on, running | "Showing a Mac display · W × H · USB/Wi‑Fi"; when the stream is smaller than the monitor's mode (D5 "Decoders", D7), "· reduced" is added |
  | on, running, locked | "The phone is locked: the monitor is dark until you unlock it." |
  | on, failed | the error (including "The monitor went back to the phone's picture.", D3), then "Tries again in 30 s." or "Turn the switch off and on to try again." |

  The picker's line (today's `SecondDisplays.status`) gets the same cap text instead of "Turn the other monitor off first.", the update line, and "The device cannot decode another picture now. Turn its external monitor off to use the screen." for the screen's `ENDED(decoder)`.

- **Status is never color alone:** warnings get an SF Symbol (`exclamationmark.triangle`, `lock.fill`) and words. Orange is only an extra.
- **Strings:** the existing session phases are reused. The new strings go into all 10 languages; en and ru are checked by hand.

### D11. Transport

`MotionCameras.transport(peer)` gives the adb transport, the cable first. A phone on a USB-C hub has its only port on the hub, so in practice the monitor runs over adb Wi‑Fi. That is also why the Wi‑Fi switch and its restore matter here. The running line names the link, and the bitrate follows it (D7). Both sessions of one device take the same transport, so they share its link and its budget.

## Risks / Trade-offs

- [Android refuses a shell-started foreground service of a stopped app] → the spike decides; route R2 (trampoline activity) is the fallback, at the cost of a short flash on the phone screen.
- [Samsung keeps DeX on the monitor] → a start is refused with a clear line; the start is automatic after DeX is turned off (D4).
- [The `Presentation` takes focus anyway and the HID keyboard types into nothing] → the spike checks it with `FLAG_NOT_FOCUSABLE`; if it still takes focus, NO-GO for the keyboard-and-mouse plus monitor case, and the spec's coexistence requirement goes back to Roman.
- [`dumpsys display` text differs on another vendor or Android version] → the parser only needs `displayId`, the quoted name, `FLAG_PRESENTATION`, `real W x H` and the modes. Unknown text means no monitor (never a crash), and the fixture test protects the known format.
- [Video and HID share the phone's Wi‑Fi: keyboard and mouse lag while the monitor streams] → measured in the hardware check; the bitrate formula can be lowered for Wi‑Fi.
- [The phone's screen stays on at its brightness while the monitor is on (power group)] → documented. The phone is usually on a powered hub, and dimming it is a later change.
- [macOS moves windows off when the monitor or the connection goes away] → normal macOS behavior. The display's identity is stable, so macOS remembers its place.
- [Automatic restarts loop on a broken device] → at most 3 tries 30 s apart, then wait for a change (D4).
- [Several encoders on the Mac at once] → cap of four sessions (D2); three at once are measured in the hardware check.
- [The Exynos S10e cannot run two H.264 decoders (1080 × 2280 and 2560 × 1600) at once, or not both at 60 fps] → the spike checks creation; the service reserves room for the screen and steps the HDMI stream down (D5); the hardware check measures frame drops and lowers the first HDMI step if needed.
- [Two streams over one phone Wi‑Fi link smear or make HID lag] → a per-device budget of 14 Mbit/s over Wi‑Fi, shared by pixel count (D7); measured and tuned in the hardware check.
- [Without `force-stop`, a component from a cut-short Mac run stays on the phone] → the new-client rule and `STOP` (D5); a component without a Mac closes itself after 60 s, as the activity does today.
- [Samsung or the system ends our `Presentation` without telling us, and the monitor falls back to the phone mirror] → the poll's `showsMirror` check restarts the session (D3). On 2026-11-30 logcat showed `SEM_PRESENTATION_STOP displayID : 9, PackageName : com.android.systemui` 30 s after our start while our window stayed; its meaning is not known.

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

## Decided (Roman, 2026-11-30)

- Session cap: four Mac displays on devices at once (D2) is accepted. Raise it after a hardware check with more devices, if wanted.
- If the S10e cannot decode both pictures at full size, the HDMI picture is reduced (D5); the phone screen is never reduced for the monitor's sake. Accepted.
- The HDMI signal drop at 14:42:10 was Roman pulling the cable, not a hub or monitor fault.

## Spike results

(Task 1.2, filled as the spike goes. Route R1, SM-G970F, Android 12, DeX off, 2026-11-30. "dumpsys/logcat" = read by the executor over adb; "seen" = Roman looked at the monitor.)

| Item | Result | Source |
|---|---|---|
| Shell starts the foreground service of the stopped app (R1) | yes: `am start-foreground-service -n com.universalkm.display/.MonitorService` returns no error; `isForeground=true`, type mediaPlayback | dumpsys activity services, 2026-11-30 |
| `Presentation` shows on the HDMI display | window `ty=PRESENTATION` on `mDisplayId=9`, logcat "presentation shown on display 9" | dumpsys window, logcat, 2026-11-30 |
| `TYPE_APPLICATION_OVERLAY` for the window | refused (`permission denied for window type 2038`, needs SYSTEM_ALERT_WINDOW); the default Presentation type works without a permission, so do not set a type | logcat, 2026-11-30 |
| Pattern visible on the monitor | yes: blue bar and frame counter on display 10 at 15:34, with `DisplayActivity` (picker Monitor) running in the same process | seen by Roman, 2026-11-30 15:34 |
| Phone's own screen keeps its app | focus stays on display 0 (`mCurrentFocus` = the foreground app on display 0; display 9 has no focus, no tasks) | dumpsys window displays, 2026-11-30 |
| Keys typed on the Mac reach the phone's app | yes: Keyboard and mouse mode with the service running on HDMI: focus stays on display 0 (Samsung Notes), display 11 has no focus; the cursor passes to the phone and letters type into the phone's app (the first try failed only because the phone's Keyboard and mouse switch was off) | seen by Roman, dumpsys window displays, 2026-11-30 ~16:00 |
| Mouse pointer location | on the phone's screen: the cursor passes to the phone through the HID zone and nothing moves on the monitor | seen by Roman, 2026-11-30 ~16:00 |
| Phone locked, then unlocked | while locked the monitor shows nothing of ours: Samsung's keyguard presentation from `com.android.systemui` takes the HDMI display (`KeyguardDisplayManager`, then `SEM_PRESENTATION_STOP displayID : 11, PackageName : com.android.systemui` at unlock). After unlock our picture comes back by itself, the service stays alive, `mCurrentLayerStack=11` | Roman, logcat-checks.txt, 2026-11-30 16:02 |
| Screen timeout with the pattern on | 10 minutes idle: the monitor and the phone stay on (`screen_off_timeout` reads null, the system default applies; `FLAG_KEEP_SCREEN_ON` holds) | Roman, 2026-11-30 |
| Monitor unplugged and replugged | partly. 14:42:10.507 `HPD Status(previous :1, current : 0)`, `Display device removed: "HDMI Screen"`, the service got `onDisplayRemoved 9` and its `Presentation` ended (`SEM_PRESENTATION_STOP displayID : 9`, 46 s after the start); the spike code then stops itself. 14:46:44 HPD 0 → 1, the display came back as **id 10** with mode ids 23–27 (was 18–22). The spike service does not follow id changes (the real one must, D5). The 14:42:10 drop was Roman pulling the cable. 15:48 on 2026-11-30: the display was id 11, mode ids 28–, layer stack 11 with ours shown (ids go 9, 10, 11 over replugs). Replug while the real service runs is still pending (task 6.2). Not repeated on 2026-11-30 after the first replug; HubBridge measured the same on the same model: the display returns under a new id after a replug or DeX off (`/Users/roman/Git/HubBridge/docs/LIMITATIONS.md` §2, `openspec/changes/mac-screen-to-monitor/design.md` "Spike results") | logcat, dumpsys display, 2026-11-30 |
| Why the first service run ended | the HDMI hotplug at 14:42:10 above, not a kill: process 32511 lived on without a window. Roman confirmed on 2026-11-30 that he pulled the cable himself: not a hub or monitor fault | logcat, Roman, 2026-11-30 |
| Mac's Monitor start and the receiver process | the Mac's start force-stops the whole package: 14:42:45 `Force stopping com.universalkm.display … Killing 32511` then `START … DisplayActivity from uid 2000`; 15:31:41 and 15:31:44 two force-stops (the previous session's `finish` and the new `run`) then the activity start. The service was not running at those times (it had ended at 14:42:10), so it was not killed by them; a running service would have been. Hence D8 removes per-session `force-stop` | logcat, 2026-11-30 |
| Phone mirror vs our window on the monitor | with no `Presentation` the HDMI `DisplayDeviceInfo` has `mCurrentLayerStack=0` and Roman saw a copy of the phone screen on the monitor; with ours shown it is `mCurrentLayerStack=10` (the logical HDMI display's stack). Used for the D3 health check and for the executor's checks | dumpsys display, seen, 2026-11-30 |
| Service and `DisplayActivity` at once (combination 2) | yes at the window level: 15:34:07 `am start-foreground-service` while the activity showed the Mac display on the phone; the service ran in the activity's process 19911, `presentation shown on display 10`, foreground. Decoders: see the next row | logcat, dumpsys activity services, seen, 2026-11-30 |
| The systemui `SEM_PRESENTATION_STOP` at 14:41:54 | explained by the lock check: it is Samsung's keyguard presentation from `com.android.systemui` on the HDMI display being stopped at a screen state change (14:41:52); the same line appears at every unlock (16:02, displayID 11). It is not our window ending, which stayed until 14:42:10 | logcat, 2026-11-30 |
| Two H.264 decoders at once (1080 × 2280 + 2560 × 1600) | Half of task 1.3 done, with the activity NOT decoding (no Mac session on the phone's screen): the service's decoder `video/avc` 2560 × 1600 with `KEY_LOW_LATENCY` on the Presentation's surface created, configured and started (`OMX.Exynos.avc.dec`), and a probe decoder 1080 × 2280 next to it also started, no `CodecException`, so no fallback to 1920 × 1200 / 1280 × 800 was needed. A third and fourth probe of 1080 × 2280 also started (2560 × 1600 + three 1080 × 2280 at once). With the Mac's phone-screen session really running as a Mac display (picker Monitor, 15:51, display 11): probe 2560 × 1600 OK, `OMX.Exynos.avc.dec`, hardware, no fallback needed. `OMX.Exynos.avc.dec`: `getMaxSupportedInstances()` = 16, hardware, performance points 3840x2160@120 and 1920x1088@240 (the software decoders `c2.android.avc.decoder` and `OMX.google.h264.decoder`: 32, none). Creation and start only: no frames were decoded, so frame drops at 60 fps are not measured (task 6.4). | logcat UKMMonitor, 2026-11-30 15:49 |
| DeX turned on while the pattern shows | not repeated today; taken from HubBridge on the same SM-G970F, Android 12: with DeX on the monitor keeps the DeX desktop although our window draws, and nothing reports an error; DeX off or a replug brings the display back under a new id (`/Users/roman/Git/HubBridge/docs/LIMITATIONS.md` §2). Receiver-side candidate signal, unverified with DeX on: `SemDesktopModeManager.getDesktopModeState()` / `Configuration.semDesktopModeEnabled` (today's logcat has `SemDesktopModeState(DISABLED, STATE_UNDEFINED, DISPLAY_TYPE_NONE)` from SystemUI's `AODCommonUtils: isStandAloneDesktopMode`). The plan's fallback stays: DeX known from the receiver's `ENDED(dexOn)` | |
| DeX marker in the full `dumpsys display` with DeX off (re-read 2026-11-30 15:49) | none usable for D3, so no DeX marker in the poll (the D3 fallback holds); none in the display records; the only "DeX" text is `Samsung DeX` among remembered Wi-Fi display entries (not a state); `sem_desktop_mode_enabled` secure setting reads null | dumpsys display, 2026-11-30 |
| `getSupportedModes()` vs dumpsys modes | pending; dumpsys modes of the HDMI display: 18 = 2560x1600@60.01, 19 = 720x480, 20 = 1280x720, 21 = 1920x1200, 22 = 640x480 | dumpsys display |
| `preferredDisplayModeId` honored | pending (note only) | |
| SM-X115 presentation display with a USB-C adapter | not checked (no adapter, tablet not connected to this task) | |

Fixture: `Tests/UniversalKMCoreTests/Fixtures/adb/dumpsys-display-hdmi.txt` holds the two `mBaseDisplayInfo` lines (DeX off): "Built-in Screen" id 0, and "HDMI Screen" id 9 with `FLAG_PRESENTATION`, 2560 x 1600, type EXTERNAL.

Fixtures still to save (task 2.2), as the output of the D3 grep: `dumpsys-display-hdmi-mirror.txt` (no `Presentation`: HDMI id 9 or 10, `mCurrentLayerStack=0`) and `dumpsys-display-hdmi-presentation.txt` (ours shown: id 10, modes 23–27, `mCurrentLayerStack=10`).

## Gate decision (task 1.4)

GO with route R1 (2026-11-30, Roman has seen the decision in chat). R1 shows the pattern on the HDMI display with DeX off and the phone unlocked, the phone's own screen and the HID keyboard keep working, and two decoders fit (task 1.3). The route is R1, so D5 and D8 stay as written; no DeX marker for D3 was found in `dumpsys display` (the receiver's `semDesktopModeEnabled` check and `ENDED(dexOn)` carry DeX); the first step of the HDMI size list stays 2560 × 1600, as two full-size decoders fit.
