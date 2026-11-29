# Tasks

Devices: phone Galaxy S10e **SM-G970F** (Android 12, adb over Wi‑Fi `192.168.1.108:5555`, monitor 2560 × 1600 on its USB-C hub); tablet **SM-X115** (own screen as a monitor). Tasks marked **[Roman]** need Roman to look at the monitor or press a phone button. Everything else, including panel screenshots (System Events + `screencapture`, see the project memory), is done by the executor. Close the installed `/Applications/UniversalKM.app` before running a dev build, and open it again after.

## 1. Spike: the route on the phone (design D1) — gate

- [x] 1.1 Minimal `MonitorService` in `android/display` (spike flag in the intent; test pattern: moving bar, frame counter, display size, on the first presentation display; `Presentation` with `FLAG_KEEP_SCREEN_ON | FLAG_NOT_FOCUSABLE | FLAG_NOT_TOUCHABLE`; foreground notification; manifest permissions `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, type `mediaPlayback`), `versionCode` 3. Build with `scripts/build-display-apk.sh`, install with `adb -s 192.168.1.108:5555 install -r Resources/ukm-display.apk`. Verify: `am start-foreground-service -n com.universalkm.display/.MonitorService` returns no error and `dumpsys activity services com.universalkm.display` lists the service as foreground.
- [ ] 1.2 **[Roman]** Run the checklist of design D1 with route R1 (R2, then R3, only if R1 fails). Roman watches the monitor; the executor types on the Mac with the phone in Keyboard and mouse mode, and reads `dumpsys display`, `dumpsys window displays` (focused display and window) and logcat. Also save `dumpsys display | grep "mBaseDisplayInfo=DisplayInfo{"` with DeX on and with DeX off, and look for a DeX marker in the full `dumpsys display`. Note whether the SM-X115 lists a presentation display with a USB-C adapter (if Roman has one). Verify: the table in design.md "Spike results" is filled in with dates and sources (seen / dumpsys / logcat).
- [ ] 1.3 Gate decision in design.md (GO with the route, or NO-GO). On NO-GO, stop the change and report to Roman. On GO, carry the route into D5 and D8 if it is not R1, and note a DeX marker for D3 if found. Verify: the decision line is written and Roman has seen it.

## 2. Core on the Mac: rules and protocol (design D3, D4, D6, D7, D9, D10)

- [ ] 2.1 `SecondDisplay.swift`: protocol version 2, `.monitorState(locked:dexOn:name:)` (kind 8), `.ended(reason)` (kind 9) with `EndReason` 1–5 and an unknown value kept as `.other(UInt8)`, `bitrate(overUSB:pixels:)` (D7). Tests in `SecondDisplayTests.swift`: round trip of the new messages; every byte cut of a stream holding them; a name of 0 and 300 bytes; an unknown reason; bitrate for 2000 × 1200 (unchanged 12 / 6 Mbit/s), 2560 × 1600 (20 / 10), 3840 × 2160 (capped at 20). Verify: `swift test --filter SecondDisplayTests` is green.
- [ ] 2.2 `Sources/UniversalKMCore/ExternalMonitor.swift`: `ExternalMonitors.parse(_:)` (D3) and the fixture `Tests/UniversalKMCoreTests/Fixtures/adb/dumpsys-display-hdmi.txt` (the lines from the phone, saved by the executor: nothing secret in it). Also lines with DeX if 1.2 found a marker. Tests in `ExternalMonitorTests.swift`: the fixture gives one monitor, "HDMI Screen", id 9, 2560 × 1600, 60 Hz, with its modes; the built-in screen is never a monitor; no presentation line → none; two presentation lines → the first; garbage and empty text → none, no crash. Verify: `swift test --filter ExternalMonitorTests` is green.
- [ ] 2.3 `ExternalMonitorStart.decide(…)` (D4) in the same file. Tests:
  - start only when every start condition holds; each missing condition gives its own `wait` reason;
  - the picker set to Monitor → wait;
  - two sessions running → wait, and start when one is left;
  - after a failure: no start before 30 s, a start after 30 s, no start after the third failure in a row until the monitor line changes, adb comes back or there is a click;
  - DeX → no start until the monitor line changes;
  - Screen Recording missing → no automatic start; a click starts, and `showAlert` is true only then.

  Verify: `swift test --filter ExternalMonitorTests` is green.
- [ ] 2.4 `ExternalMonitorNote.make(…)` (D10 table): one value per row of the table, with priority (no adb > picker waits > two monitors > no monitor > DeX > Screen Recording > starting > locked > running > failed), and the running line with W × H and USB/Wi‑Fi. Tests: every branch and every priority pair that can occur together. Verify: `swift test --filter ExternalMonitorTests` is green.
- [ ] 2.5 `DisplayInfo.acceptsDevices` (default `true`). `ArrangementLayout` skips such displays for snapping, anchors and the default place, and still cuts zones by them (D9). Tests in `ArrangementTests.swift`: snap next to a monitor display lands on a Mac display; a temporary device is never placed on it; a zone on the main display's right edge is cut where a monitor display touches; existing layouts with no such display are unchanged. Verify: `swift test` is green (all suites).

## 3. Receiver on Android (design D5, D6, D7)

- [ ] 3.1 `core/Protocol.java`: version 2, `monitorState(...)`, `ended(reason)`, reasons as constants; `core/MonitorRules.java`: choose the display (size and name match, else the first presentation display), stream size (cap 2560, same proportions, even sides, halve while the decoder refuses, with the decoder check passed in as a function), and what to do when the `Presentation` is dismissed (display gone / DeX / recreate after 300 ms, at most 5 in 30 s / `surfaceLost`). Tests in `test/.../CoreTests.java`: bytes equal to the Swift encoder's for the same messages (fixed vectors in both test suites), every rule branch. Verify: `scripts/build-display-apk.sh --test` passes.
- [ ] 3.2 Move the decoding session out of `DisplayActivity` into `StreamSession` (socket, HELLO, CONFIG/FRAME, output thread, STATS, key frame requests, pause/resume). The activity keeps touches and rotation and behaves as before. Verify: the APK builds; on SM-X115 the picker's Monitor still shows the Mac display, rotation and touches work as in 0.1.20 (executor: screenshots of the tablet with `adb exec-out screencap -p`, touches with `adb shell input tap`).
- [ ] 3.3 `MonitorService` + `MonitorPresentation` for real (replacing the spike pattern):
  - socket `ukm_display_monitor`, display chosen by the extras, HELLO with the stream size, "Waiting for the Mac…", stop 60 s after the Mac is lost;
  - lock and DeX → `MONITOR_STATE`, a mode change → `ROTATED`, removal → `ENDED(displayRemoved)` and stop;
  - refusals at start as `ENDED`, the Presentation rebuilt by the rules of 3.1, and the notification "Showing the Mac on <name>" (en, ru strings).

  Verify: the APK builds. With a test client (`adb forward` + `nc`, or a debug option of the Mac app), the service answers HELLO with 2560 × 1600 and MONITOR_STATE; `am stopservice` removes the Presentation and the notification.
- [ ] 3.4 `android/display/version.properties` 3 / 1.2, rebuild `Resources/ukm-display.apk` and `Resources/ukm-display.version`. Verify: `apksigner verify` passes in the script, versionCode in `aapt2 dump badging` is 3.

## 4. Mac app: sessions, discovery, choice (design D3, D4, D7, D8)

- [ ] 4.1 `UKMVirtualDisplay`: `productID` argument (screen `0x4B44`, external `0x4844`) and `+isExternalMonitorDisplayID:`. `DisplayLayoutProvider` drops only screen virtual displays and keeps external ones with `acceptsDevices = false` (D9). Verify: `swift build`; a debug run creates an external display that shows in the layout view and in `system_profiler SPDisplaysDataType`, and a device cannot snap to it.
- [ ] 4.2 `AndroidHIDTransport`: the display poll (5 s while the device's choice is on, 15 s otherwise, only on devices adb reaches), `AndroidDeviceStatus.externalMonitor`, and the saved choice `androidExternalMonitorOn` (set of serials, written on click only) with `isExternalMonitorOn`. Log a line when the monitor appears or goes. Verify: `swift build`; with the phone on Wi‑Fi the log shows "HDMI Screen 2560×1600" within 15 s of app start; `grep` shows no write to the key outside the click handler.
- [ ] 4.3 `SecondDisplaySession` with `target: .screen | .external` (D8):
  - external start with `am start-foreground-service … --ei width --ei height --es name`, then `pm grant … POST_NOTIFICATIONS` (errors ignored);
  - forward to `ukm_display_monitor`, a host without a layout rectangle or touch, and `MONITOR_STATE` / `ENDED` / `ROTATED` handled;
  - stop with forward removal and `am stopservice`; product `0x4844`, name `UniversalKM · <device> · HDMI`, and the bitrate by pixels.

  Verify: `swift build`; on SM-G970F over Wi‑Fi a debug start shows the Mac display on the monitor (**[Roman]** looks once), and stopping leaves no forward (`adb forward --list`) and no service (`dumpsys activity services com.universalkm.display`).
- [ ] 4.4 `SecondDisplays` keyed by `MonitorTarget`, at most two sessions, `ExternalMonitorStart.decide` run on every status change and every 5 s, the picker's Monitor ending the device's external session first and the external one waiting meanwhile. The Screen Recording alert only after a click. `monitorPeers` changed only by screen sessions. Verify: `swift test` and `swift build` are green; with the tablet as a monitor and the phone's switch on, both displays run; a third start is refused with the line from 2.4.

## 5. Panel and layout view (design D9, D10)

- [ ] 5.1 `MenuBarView`: the External monitor row in `deviceSwitches` after Wi‑Fi (shown by the D10 rule): switch bound to the saved choice, help text, line from `ExternalMonitorNote` with symbols for warnings, "Open Settings" button for Screen Recording. The picker's help now says "the device's own screen". Verify: `swift build`; executor screenshots of the panel with the switch off (monitor seen), on and running, on with no monitor.
- [ ] 5.2 `ArrangementView`: external monitor displays drawn like Mac displays with the `display` symbol, the device name and the tooltip from D9; no gestures. Verify: executor screenshot of the layout with the monitor running; dragging the phone next to it snaps to a Mac display.
- [ ] 5.3 `scripts/localization.py`: every new string in all 10 languages (en, ru by hand; the others in the style of the existing monitor strings), then regenerate `Resources/*.lproj`. Verify: `python3 scripts/localization.py` from the repo root; `plutil -lint Resources/*.lproj/Localizable.strings`; every new key is present in all 10; a dev build started with `-AppleLanguages "(ru)"` shows the row in Russian (screenshot; say beforehand why that copy runs in Russian).
- [ ] 5.4 `README.md` and `README.ru.md`, section "Android as a second display": a subsection on a monitor plugged into the phone. It covers DeX off, the phone unlocked with its screen on, Wi‑Fi through a hub, the saved switch, at most two monitors, arranging it in macOS Settings → Displays, and the rollback note (D Migration). Add the feature line in the table. Verify: both files say the same; links work.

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
  - switch off → nothing left on the phone (`dumpsys activity services`, `adb forward --list`).
- [ ] 6.3 **[Roman]** Latency photo with a millisecond stopwatch on the monitor display, over Wi‑Fi (goal ≤ 120 ms), and the log line "capture to socket". Also the HID keyboard and mouse delay with and without the stream (subjective plus `adb shell getevent -lt` timing if possible). Write the numbers here; if text smears, tune the Wi‑Fi bitrate formula (2.1) and record the new value.
- [ ] 6.4 Tablet SM-X115 as a monitor (picker) together with the phone's monitor: both run, the third start refused (a phone screen as the third), the picker on the phone pausing its HDMI monitor and the monitor coming back after Keyboard and mouse. Verify: executor screenshots of the panel and `system_profiler SPDisplaysDataType` with both displays; **[Roman]** confirms both pictures.
- [ ] 6.5 Receiver update and permissions: install the 0.1.20 receiver (versionCode 2) on the phone, then turn the switch on → "Installing the receiver…" and the display starts. Run `tccutil reset ScreenCapture com.universalkm.UniversalKM` on the dev build (with Roman's OK, as it resets the grant), then an automatic start gives no dialog plus the line and button, and a click gives the dialog. Verify: dated notes and screenshots.

## Workflow follow-up

- Review per the OpsX workflow (Opus review of the diff against this change's specs), fixes, re-review until clean.
- Release in a separate branch `release-0.1.21`: `Resources/Info.plist` 0.1.21 / 22, `docs/releases/v0.1.21.md` in English. The notes name the external monitor (DeX off, phone unlocked, Wi‑Fi through the hub), "two monitors at once", and the rollback note. Merge to `main` and the tag `v0.1.21` are Roman's steps.
- Archive the change after 6.2–6.5 are checked; archiving creates `openspec/specs/android-external-monitor/spec.md`.
