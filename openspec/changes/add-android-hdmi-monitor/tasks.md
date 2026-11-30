# Tasks

Devices: phone Galaxy S10e **SM-G970F** (Android 12, adb over Wi‑Fi `192.168.1.108:5555`, monitor 2560 × 1600 on its USB-C hub); tablet **SM-X115** (own screen as a monitor). Tasks marked **[Roman]** need Roman to look at the monitor or press a phone button. Rule for every task (Roman, 2026-11-30): the phone's screen and its monitor are independent; nothing may stop, restart or pause one of them because of the other. "Without a gap" in a Verify step means the same `CGDirectDisplayID` before and after, no `onEnd` for that session in the log, and on the phone the same service or activity instance (`dumpsys activity services` / `dumpsys activity activities`) and, for the monitor, `mCurrentLayerStack` not 0 throughout. Everything else, including panel screenshots (System Events + `screencapture`, see the project memory), is done by the executor. Close the installed `/Applications/UniversalKM.app` before running a dev build, and open it again after.

## 1. Spike: the route on the phone (design D1) — gate

- [x] 1.1 Minimal `MonitorService` in `android/display` (spike flag in the intent; test pattern: moving bar, frame counter, display size, on the first presentation display; `Presentation` with `FLAG_KEEP_SCREEN_ON | FLAG_NOT_FOCUSABLE | FLAG_NOT_TOUCHABLE`; foreground notification; manifest permissions `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, type `mediaPlayback`), `versionCode` 3. Build with `scripts/build-display-apk.sh`, install with `adb -s 192.168.1.108:5555 install -r Resources/ukm-display.apk`. Verify: `am start-foreground-service -n com.universalkm.display/.MonitorService` returns no error and `dumpsys activity services com.universalkm.display` lists the service as foreground.
- [x] 1.2 **[Roman]** Run the checklist of design D1 with route R1 (R2, then R3, only if R1 fails). Roman watches the monitor; the executor types on the Mac with the phone in Keyboard and mouse mode, and reads `dumpsys display` (including `mCurrentLayerStack` of the HDMI device: not 0 = our window is on the monitor), `dumpsys window displays` (focused display and window) and logcat. Done on 2026-11-30: R1 start, `Presentation` on the HDMI display, focus on display 0, pattern seen, the service next to `DisplayActivity` in one process, unplug ends the `Presentation` (`onDisplayRemoved`) and replug brings the display back with a new id (9 → 10). Still to do, DeX off unless said: keys typed on the Mac reach the phone's app (Keyboard and mouse mode, service running); the mouse pointer location; lock and unlock; 10 minutes idle; unplug and replug with the service running (does it get `onDisplayRemoved` / `onDisplayAdded`, and the new id); DeX turned on while the pattern shows. Save the D3 grep output with DeX on and with DeX off, and look for a DeX marker in the full `dumpsys display`. The 14:42:10 drop was Roman pulling the cable (his answer, 2026-11-30). Note whether the SM-X115 lists a presentation display with a USB-C adapter (if Roman has one). Verify: the table in design.md "Spike results" is filled in with dates and sources (seen / dumpsys / logcat).
- [x] 1.3 (half done 2026-11-30: the service-side probe with the activity not running passed; the run with the Mac's phone-screen session decoding still needs Roman) Two decoders at once (design D5 "Decoders"), spike code only: with the phone's screen a Mac display through the picker (started from the Mac app; it shows on the phone, so tell Roman first), start the spike service with an extra that makes it create, configure and start a `video/avc` decoder of 2560 × 1600 with `KEY_LOW_LATENCY` on the `Presentation`'s surface (no stream needed). Log success or the `CodecException` (`isRecoverable`, `getErrorCode`, `ERROR_INSUFFICIENT_RESOURCE`), `getMaxSupportedInstances()` and `getSupportedPerformancePoints()` of the decoder, and on failure try 1920 × 1200 and 1280 × 800. Do the same with the activity not running and a probe decoder of 1080 × 2280 next to the 2560 × 1600 one. Verify: a row "Two H.264 decoders at once" in "Spike results" with the sizes that worked, from logcat; the phone's screen display kept running throughout (it is not restarted by the service).
- [x] 1.4 Gate decision in design.md (GO with the route, or NO-GO). On NO-GO, stop the change and report to Roman. On GO, carry the route into D5 and D8 if it is not R1, note a DeX marker for D3 if found, and set the first step of the HDMI size list in D5 from 1.3 (if two full-size decoders did not fit). 1.3 does not decide GO. Verify: the decision line is written and Roman has seen it.

## 2. Core on the Mac: rules and protocol (design D3, D4, D6, D7, D9, D10)

- [ ] 2.1 `SecondDisplay.swift`: protocol version 2, `.monitorState(locked:dexOn:name:)` (kind 8), `.ended(reason)` (kind 9) with `EndReason` 1–5 and an unknown value kept as `.other(UInt8)`, `.stop` (kind 10, Mac → receiver, empty), `monitorSocketName` (`ukm_display_monitor`), `monitorSocket`, `monitorService`, `maxSessions = 4` (or in `ExternalMonitor.swift`), `bitrate(overUSB:pixels:)` and `bitrates(overUSB:pixels:)` with the per-device budget (D7). Tests in `SecondDisplayTests.swift`: round trip of the new messages; every byte cut of a stream holding them; a name of 0 and 300 bytes; an unknown reason; `STOP` encodes to a header with an empty body; bitrate for 2000 × 1200 (unchanged 12 / 6 Mbit/s), 2560 × 1600 (20 / 10.2), 3840 × 2160 (capped at 20); `bitrates` for one session equals `bitrate`; 1080 × 2280 + 2560 × 1600 over Wi‑Fi gives about 5.3 + 8.7 (sum ≤ 14); the same over USB is not scaled when the sum ≤ 30. Verify: `swift test --filter SecondDisplayTests` is green.
- [ ] 2.2 `Sources/UniversalKMCore/ExternalMonitor.swift`: `ExternalMonitors.parse(_:)` (D3) with `showsMirror` from `DisplayDeviceInfo` + `mCurrentLayerStack`. Fixtures in `Tests/UniversalKMCoreTests/Fixtures/adb/`: the existing `dumpsys-display-hdmi.txt`, plus `dumpsys-display-hdmi-mirror.txt` (no `Presentation`, layer stack 0) and `dumpsys-display-hdmi-presentation.txt` (ours shown, id 10, modes 23–27, layer stack 10), saved by the executor with the D3 grep (read-only, nothing secret in it). Also lines with DeX if 1.2 found a marker. Tests in `ExternalMonitorTests.swift`: the old fixture gives one monitor, "HDMI Screen", id 9, 2560 × 1600, 60 Hz, with its modes, `showsMirror = nil`; the mirror fixture gives `showsMirror = true`, the presentation one `false` and id 10; the id 9 and id 10 results are "the same monitor" by name and size but "the monitor line changed" for D4; the built-in screen is never a monitor; no presentation line → none; two presentation lines → the first; garbage and empty text → none, no crash. Verify: `swift test --filter ExternalMonitorTests` is green.
- [ ] 2.3 `ExternalMonitorStart.decide(…)` (D4) in the same file. Tests:
  - start only when every start condition holds; each missing condition gives its own `wait` reason;
  - the device's screen session running (picker Monitor) does not change the result: the same inputs with and without it give the same decision;
  - four sessions running → wait, and start when three are left;
  - a session ended by the mirror check (D3) counts as a failure (try again after 30 s);
  - after a failure: no start before 30 s, a start after 30 s, no start after the third failure in a row until the monitor line changes, adb comes back or there is a click;
  - DeX → no start until the monitor line changes;
  - Screen Recording missing → no automatic start; a click starts, and `showAlert` is true only then.

  Verify: `swift test --filter ExternalMonitorTests` is green.
- [ ] 2.4 `ExternalMonitorNote.make(…)` (D10 table): one value per row of the table, with priority (no adb > cap reached > no monitor > DeX > Screen Recording > starting > locked > running > failed), the running line with W × H, USB/Wi‑Fi and "reduced" when the stream is smaller than the mode, the update line, and the mirror failure. Also the picker's lines from D10 (cap, update, `ENDED(decoder)`) as a small function next to it. No input of the function is the picker's value. Tests: every branch and every priority pair that can occur together. Verify: `swift test --filter ExternalMonitorTests` is green.
- [ ] 2.5 `DisplayInfo.acceptsDevices` (default `true`). `ArrangementLayout` skips such displays for snapping, anchors and the default place, and still cuts zones by them (D9). Tests in `ArrangementTests.swift`: snap next to a monitor display lands on a Mac display; a temporary device is never placed on it; a zone on the main display's right edge is cut where a monitor display touches; existing layouts with no such display are unchanged. Verify: `swift test` is green (all suites).

## 3. Receiver on Android (design D5, D6, D7)

- [ ] 3.1 `core/Protocol.java`: version 2, `SOCKET_MONITOR = "ukm_display_monitor"`, `monitorState(...)`, `ended(reason)`, `STOP` (kind 10) parsed, reasons as constants; `core/MonitorRules.java`: choose the display (size and name match, else the first presentation display; never by a kept id), stream size (cap 2560, same proportions, even sides, halve while the decoder refuses, then the step-down list 2560 × 1600 → 1920 × 1200 → 1280 × 800 while the decoder or the screen's reserve probe cannot be created, with both checks passed in as functions, and `ENDED(decoder)` when none fits), and what to do when the `Presentation` is dismissed (display gone / DeX / recreate after 300 ms, at most 5 in 30 s / `surfaceLost`). Tests in `test/.../CoreTests.java`: bytes equal to the Swift encoder's for the same messages (fixed vectors in both test suites), every rule branch. Verify: `scripts/build-display-apk.sh --test` passes.
- [ ] 3.2 Move the decoding session out of `DisplayActivity` into `StreamSession`, one instance per component (socket name passed in, HELLO, CONFIG/FRAME, output thread, STATS, key frame requests, pause/resume), with no static state shared between instances (D5):
  - each client on its own thread; a new client closes the current one;
  - `STOP` ends the component (the activity `finish()`es);
  - the decoder created, configured and started before `HELLO`; on failure the activity sends `ENDED(decoder)`; `DisplayActivity.decoding` set while its decoder lives;
  - the activity finishes on an intent with `--ez stop true` (`onNewIntent`, and in `onCreate` before `setContentView`).

  The activity keeps touches and rotation and otherwise behaves as before. Verify: the APK builds; on SM-X115 the picker's Monitor still shows the Mac display, rotation and touches work as in 0.1.20 (executor: screenshots of the tablet with `adb exec-out screencap -p`, touches with `adb shell input tap`); a second client to `ukm_display` replaces the first (two `nc` clients through `adb forward`); `STOP` closes the activity at once.
- [ ] 3.3 `MonitorService` + `MonitorPresentation` for real (replacing the spike pattern):
  - socket `ukm_display_monitor`, display chosen by the extras, HELLO with the stream size, "Waiting for the Mac…", stop 60 s after the Mac is lost;
  - lock and DeX → `MONITOR_STATE`, a mode change → `ROTATED`, removal → `ENDED(displayRemoved)` and stop;
  - refusals at start as `ENDED`, the Presentation rebuilt by the rules of 3.1, and the notification "Showing the Mac on <name>" (en, ru strings);
  - its own `StreamSession` and decoder, the reserve probe and step-down of 3.1 when `DisplayActivity.decoding` is false, `STOP` → `stopSelf()`; a repeated `am start-foreground-service` keeps the running `Presentation`;
  - it never finishes or touches `DisplayActivity`, and the activity's `onDestroy` never stops it.

  Verify: the APK builds. With a test client (`adb forward` + `nc`, or a debug option of the Mac app), the service answers HELLO with 2560 × 1600 and MONITOR_STATE; `STOP` and `am stopservice` each remove the Presentation and the notification. With `DisplayActivity` running a session, starting and stopping the service leaves the activity's session running without a gap, and finishing the activity leaves the service running (`dumpsys activity services`, `mCurrentLayerStack` not 0). Tell Roman before anything shows on the phone's screen.
- [ ] 3.4 `android/display/version.properties` 3 / 1.2, rebuild `Resources/ukm-display.apk` and `Resources/ukm-display.version`. Verify: `apksigner verify` passes in the script, versionCode in `aapt2 dump badging` is 3.

## 4. Mac app: sessions, discovery, choice (design D3, D4, D7, D8)

- [ ] 4.1 `UKMVirtualDisplay`: `productID` argument (screen `0x4B44`, external `0x4844`) and `+isExternalMonitorDisplayID:`. `DisplayLayoutProvider` drops only screen virtual displays and keeps external ones with `acceptsDevices = false` (D9). Verify: `swift build`; a debug run creates an external display that shows in the layout view and in `system_profiler SPDisplaysDataType`, and a device cannot snap to it.
- [ ] 4.2 `AndroidHIDTransport`: the display poll (5 s while the device's choice is on, 15 s otherwise, only on devices adb reaches), `AndroidDeviceStatus.externalMonitor`, and the saved choice `androidExternalMonitorOn` (set of serials, written on click only) with `isExternalMonitorOn`. Log a line when the monitor appears or goes. Verify: `swift build`; with the phone on Wi‑Fi the log shows "HDMI Screen 2560×1600" within 15 s of app start; `grep` shows no write to the key outside the click handler.
- [ ] 4.3 `SecondDisplaySession` with `target: .screen | .external` (D8):
  - external start with `am start-foreground-service … --ei width --ei height --es name`, then `pm grant … POST_NOTIFICATIONS` (errors ignored);
  - forward to `ukm_display_monitor`, a host without a layout rectangle or touch, and `MONITOR_STATE` / `ENDED` / `ROTATED` handled;
  - stop with `STOP`, forward removal and `am stopservice`; product `0x4844`, name `UniversalKM · <device> · HDMI`, and the bitrate by pixels.

  Every Mac-side command to `com.universalkm.display` changes as in the D8 table (checked in the code on 2026-11-30):
  - `SecondDisplaySession.run`, `am force-stop` before the start (line 107): removed;
  - `SecondDisplaySession.run`, `am start -n …/.DisplayActivity` (line 108): kept for `.screen` only;
  - `SecondDisplaySession.finish`, `am force-stop` (line 477): replaced by `STOP` and, for `.screen`, the `--ez stop true` intent only when `STOP` failed and `dumpsys activity activities` lists the activity; for `.external`, `am stopservice`;
  - `SecondDisplaySession.ensureReceiver`, `adb install -r` (line 314): kept, run through the per-device update step of 4.4, which is the only place left with `am force-stop`;
  - `SecondDisplaySession.removeStaleForwards`: matches the session's own socket name only;
  - `DisplayEncoder` (`SecondDisplayMedia.swift`): `setBitrate(_:)` that changes `AverageBitRate` and `DataRateLimits` on the running session.

  Verify: `swift build`; `grep -rn "force-stop" Sources` shows only the update step; on SM-G970F over Wi‑Fi a debug start shows the Mac display on the monitor (**[Roman]** looks once), and stopping leaves no forward (`adb forward --list`) and no service (`dumpsys activity services com.universalkm.display`).
- [ ] 4.4 `SecondDisplays` keyed by `MonitorTarget` (D8):
  - one session per target, `maxSessions` in all; the picker and the switch never end, restart or wait for each other's session; the picker's "Turn the other monitor off first." becomes the cap line of 2.4;
  - `ExternalMonitorStart.decide` run on every status change and every 5 s, and the mirror health check of D3 on the poll while an external session runs;
  - the per-device update step: one `ensureReceiver` at a time per serial; when an install is needed and the other target runs, end it with the reason "updated", `am force-stop`, `adb install -r`, then start the ended one again once;
  - when a device's second session starts or ends, `SecondDisplay.bitrates` is applied to both through `setBitrate` (D7);
  - the Screen Recording alert only after a click; `monitorPeers` changed only by screen sessions.

  Verify: `swift test` and `swift build` are green; with the phone's switch on and the monitor running, choosing Monitor in the phone's picker adds the phone's screen display and the monitor's display runs on without a gap; back to Keyboard and mouse, the same; the log shows the bitrate change and no restart.

## 5. Panel and layout view (design D9, D10)

- [ ] 5.1 `MenuBarView`: the External monitor row in `deviceSwitches` after Wi‑Fi (shown by the D10 rule, also while the picker says Monitor): switch bound to the saved choice, help text, line from `ExternalMonitorNote` with symbols for warnings, "Open Settings" button for Screen Recording. The picker's help now says "the device's own screen"; its line uses the picker lines of 2.4. Verify: `swift build`; executor screenshots of the panel with the switch off (monitor seen), on and running, on with no monitor, and on and running with the picker on Monitor.
- [ ] 5.2 `ArrangementView`: external monitor displays drawn like Mac displays with the `display` symbol, the device name and the tooltip from D9; no gestures. Verify: executor screenshot of the layout with the monitor running; dragging the phone next to it snaps to a Mac display.
- [ ] 5.3 `scripts/localization.py`: every new string in all 10 languages (en, ru by hand; the others in the style of the existing monitor strings), then regenerate `Resources/*.lproj`. Verify: `python3 scripts/localization.py` from the repo root; `plutil -lint Resources/*.lproj/Localizable.strings`; every new key is present in all 10; a dev build started with `-AppleLanguages "(ru)"` shows the row in Russian (screenshot; say beforehand why that copy runs in Russian).
- [ ] 5.4 `README.md` and `README.ru.md`, section "Android as a second display": a subsection on a monitor plugged into the phone. It covers DeX off, the phone unlocked with its screen on, Wi‑Fi through a hub, the saved switch, the phone's own screen and its monitor used independently (both can be Mac displays), at most four Mac displays on devices, arranging it in macOS Settings → Displays, and the rollback note (D Migration). Add the feature line in the table. Verify: both files say the same; links work.

## 6. Checks on real hardware (all specs)

- [ ] 6.1 `swift test` and `scripts/build-app.sh`; `scripts/build-display-apk.sh --test`. Verify: all green; `ukm-display.apk` (versionCode 3) is inside the built `.app`.
- [ ] 6.2 **[Roman]** SM-G970F over Wi‑Fi, monitor on the hub, DeX off, with a dated note for each spec scenario in this file:
  - switch on → display within 15 s (spec "Automatic start");
  - a window on it, typing into a phone app through the phone's zone (spec "Keyboard and mouse to the same phone");
  - 10 minutes idle;
  - lock and unlock;
  - DeX on, then off;
  - unplug and replug;
  - Wi‑Fi off and on, on the phone;
  - app restart with the switch on;
  - switch off → nothing left on the phone (`dumpsys activity services`, `adb forward --list`);
  - the mirror check (spec "The monitor falls back to the phone's picture") is covered by the tests of 2.2 and 2.3, as it cannot be caused on purpose without the receiver noticing; note here whether it fired during these checks, with the log line.
- [ ] 6.3 **[Roman]** Latency photo with a millisecond stopwatch on the monitor display, over Wi‑Fi (goal ≤ 120 ms), and the log line "capture to socket". Also the HID keyboard and mouse delay with and without the stream (subjective plus `adb shell getevent -lt` timing if possible). Write the numbers here; if text smears, tune the Wi‑Fi bitrate formula (2.1) and record the new value.
- [ ] 6.4 **[Roman]** Independence and several displays (spec "The device's own screen and its monitor are independent", "Several monitors at once", "Two pictures over one phone's Wi‑Fi"):
  - phone in Keyboard and mouse mode, a normal app on its screen, HDMI running: typing reaches the app, the monitor runs;
  - HDMI running, picker → Monitor → Keyboard and mouse → Monitor: the HDMI display runs on without a gap each time;
  - picker on Monitor, HDMI switch off and on: the phone's screen display runs on without a gap;
  - both of the phone's displays and the tablet SM-X115 as a monitor at once: three displays, frame rate and dropped frames of each from the log, Mac CPU, HID delay to the phone, and whether text smears on the monitor (tune the budget of 2.1 if needed and record the value);
  - two decoders at 60 fps on the S10e: if the monitor drops frames with both running, lower the first HDMI step (3.1) and record it.

  The cap of four is checked by the unit tests of 2.3 (Roman has three targets). Verify: dated notes here, executor screenshots of the panel and `system_profiler SPDisplaysDataType` with the three displays; Roman confirms the pictures.
- [ ] 6.5 Receiver update and permissions: install the 0.1.20 receiver (versionCode 2) on the phone, then turn the switch on → "Installing the receiver…" and the display starts. Update while the other display runs (spec "Update while the device's other display runs"): with a dev build, run the phone's screen display, then bump the bundled receiver's versionCode (a local test build, not committed) and turn the HDMI switch on → the screen display ends, the receiver is updated, both come back by themselves, and the screen's line shows the update text. Run `tccutil reset ScreenCapture com.universalkm.UniversalKM` on the dev build (with Roman's OK, as it resets the grant), then an automatic start gives no dialog plus the line and button, and a click gives the dialog. Verify: dated notes and screenshots.

## Workflow follow-up

- Review per the OpsX workflow (Opus review of the diff against this change's specs), fixes, re-review until clean.
- Release in a separate branch `release-0.1.21`: `Resources/Info.plist` 0.1.21 / 22, `docs/releases/v0.1.21.md` in English. The notes name the external monitor (DeX off, phone unlocked, Wi‑Fi through the hub), the phone's screen and its monitor working independently, "up to four Mac displays on devices", and the rollback note. Merge to `main` and the tag `v0.1.21` are Roman's steps.
- Archive the change after 6.2–6.5 are checked; archiving creates `openspec/specs/android-external-monitor/spec.md`.
