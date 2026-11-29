# Proposal

## Why

Roman's Galaxy S10e (SM-G970F) sits on a USB-C hub with a big monitor on it, and the Mac already reaches the phone over adb Wi‑Fi. Today UniversalKM can make the phone's own small screen a Mac display (add-android-second-display), but not the monitor plugged into the phone. HubBridge proved on this phone (spike 2026-11-28) that an app can show its own picture on that monitor with a `Presentation` while Samsung DeX is off. UniversalKM already has every other piece: the virtual display, capture, H.264, the receiver APK and adb. Joining them turns any monitor on an Android phone into an extended Mac display. No dongle, driver or extra app is needed.

Checked read-only on 2026-11-30: the phone (Android 12, adb over Wi‑Fi) reports `"HDMI Screen"`, display id 9, `FLAG_PRESENTATION`, 2560 × 1600 @ 60, with modes 1920 × 1200, 1280 × 720 and lower. `dumpsys display | grep "mBaseDisplayInfo=DisplayInfo{"` returns it in 2 KB in about 0.1 s.

## What Changes

- **Spike first (go/no-go).** On the SM-G970F, find out whether a foreground service of `ukm-display.apk` started by adb can show a test pattern on the monitor while the phone's own screen stays usable (focus, keyboard and mouse from the Mac). Also check lock, unplug and replug, and the DeX marker in `dumpsys`. NO-GO stops the change.
- **External monitor of an Android device = an extended Mac display.** The Mac sees a monitor on the phone through a cheap adb poll. Once the user switches it on, the Mac creates a `CGVirtualDisplay` with the monitor's resolution (up to 2560 on the long side, 1:1 pixels). It captures and encodes that display and sends it to the phone. The receiver shows it full screen on the monitor. The Mac cursor and windows move onto it like onto any display; there is no touch input.
- **Receiver:** a new foreground service in `ukm-display.apk` with a non-focusable `Presentation` on the presentation display. It reuses the decoder of the screen receiver and listens on its own socket. It keeps the screen awake while it runs and reports the monitor's size, lock state and Samsung DeX. It ends with a reason when the monitor is unplugged or DeX goes on. Protocol version 2, receiver versionCode 3.
- **Panel:** an **External monitor** row in the device card with its own switch (recommended UI option A in design.md). The switch keeps the user's choice across unplugging, restarts and failures. While it is on, the Mac display comes back by itself whenever the monitor is there. A text line under it shows the state: no monitor, starting, showing at W × H over USB or Wi‑Fi, phone locked, DeX on, error. The "Keyboard and mouse | Monitor" picker stays for the phone's own screen. The phone can be a keyboard-and-mouse target and drive the monitor at the same time.
- **Layout view:** the monitor's virtual display is drawn like the Mac's other displays (read-only, placed by macOS Settings → Displays), with the device's name on it. Devices do not snap to it. Hand-off zones are cut where it touches a display edge, so the cursor goes onto the monitor and not into a device.
- **Two monitors at once:** the one-monitor limit of add-android-second-display becomes "at most two at once", for example the tablet's own screen plus the phone's HDMI monitor. The phone's own screen as a monitor and its HDMI monitor at the same time is out of scope. While the picker says Monitor, the HDMI switch stays on and waits.
- Translations of the new strings in all 10 app languages; README (en, ru) section; release notes.

Out of scope: touch or input on the monitor (it has none), choosing the monitor's resolution or scale (the current mode is used), several monitors on one phone, mirroring instead of extending, sound, Samsung DeX mode, keeping the monitor on while the phone is locked or its screen is off (Android turns the monitor off with the phone's screen), monitors on iPhone/iPad.

## Capabilities

### New Capabilities

- `android-external-monitor`: a monitor connected to an Android device (USB-C/HDMI, any Android presentation display) as an extended display of the Mac: discovery and hot-plug, the saved on/off choice and automatic start, the virtual display and its size, the picture on the monitor, phone lock and Samsung DeX, unplugging and lost connections, the panel row and its status text, the layout view, coexistence with keyboard and mouse and with other monitors. There is no main spec for `android-second-display` yet (that change is not archived), so this change only adds requirements under its own capability.

### Modified Capabilities

None (no related capability in `openspec/specs/`).

## Impact

- **Android receiver** `android/display/`: new `MonitorService` (foreground service, type `mediaPlayback`) and `MonitorPresentation`. The decoder session is moved out of `DisplayActivity` into a shared class. The manifest gets `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_MEDIA_PLAYBACK` (normal permissions, nothing for the user to grant). `core/Protocol.java` gets v2 and new messages, plus `MonitorRules` (pure, tested in `CoreTests`), strings in en/ru, `version.properties` 3 / 1.2, and a rebuilt `Resources/ukm-display.apk`.
- **Core** `Sources/UniversalKMCore`: `SecondDisplay.swift` (protocol v2, new messages, bitrate by pixel count); new `ExternalMonitor.swift` with the `dumpsys` parser, the start/retry rules, the status line and the stream size, plus tests and a `dumpsys` fixture. `ArrangementLayout`/`DisplayInfo` mark displays that devices cannot snap to.
- **Mac app** `Sources/UniversalKM`: `SecondDisplays` keyed by target (device screen or external monitor), at most two sessions. `SecondDisplaySession` gets an external target (service start/stop, socket, no touch, no layout rectangle, mode-change handling). `AndroidHIDTransport` polls displays and saves the choice (`androidExternalMonitorOn`). `MenuBarView` gets the row; `ArrangementView`/`DisplayLayoutProvider` draw the monitor display. `UKMVirtualDisplay` takes a product ID.
- `scripts/localization.py` and `Resources/*.lproj`, `README.md`, `README.ru.md`, `docs/releases/v0.1.21.md`, `Resources/Info.plist` (version at release).
- **Permissions:** none new on the Mac (Screen Recording is already asked for by the monitor). On the phone, only normal manifest permissions; `POST_NOTIFICATIONS` is granted by the Mac through `pm grant` where Android 13+ needs it for the notification to show.
- **Risk:** Samsung or another vendor may keep its own picture on the monitor (DeX) or refuse a service-started `Presentation`; the spike decides before any other code.
