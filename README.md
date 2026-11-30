<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="UniversalKM">
</p>

<h1 align="center">UniversalKM</h1>

<p align="center"><b>English</b> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <b>Your Mac's mouse and keyboard for any phone or tablet.</b><br>
  Push the cursor against a screen edge and input moves to Android, iPad or iPhone, like Universal Control, but not limited to Apple devices. Android needs nothing but a cable or Wi‑Fi.<br>
  <b>Or use an Android phone or tablet as a second monitor of the Mac</b>, like Sidecar for iPad: drag windows onto it and touch it like a mouse.<br>
  Plus files: Android storage and iPhone photos straight in Finder.
</p>

<p align="center">
  <a href="https://github.com/DeMoZ/UniversalKM/releases/latest"><img src="https://img.shields.io/github/v/release/DeMoZ/UniversalKM?color=3b4cc0" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-2b3245?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-6-f05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/Android-USB%20%7C%20Wi--Fi-3ddc84?logo=android&logoColor=white" alt="Android over USB or Wi-Fi">
  <img src="https://img.shields.io/badge/BLE%20HID-ChameleonUltra-1f9d8a" alt="ChameleonUltra">
</p>

<p align="center">
  <img src="docs/images/second-monitor.svg" alt="Android as a second monitor: the Mac sends the picture of an extra display to the phone or tablet over adb (USB cable or Wi‑Fi) as H.264, and touches come back as mouse clicks, drags and scrolling">
</p>

<p align="center">
  <img src="docs/images/panel.png" width="426" alt="UniversalKM panel: the layout with two displays, a phone and a tablet. Each device card has a Keyboard and mouse | Monitor switch; the tablet is a monitor now, so its rectangle in the layout shows a display icon. Below are the switches for the shared clipboard and Wi‑Fi, and a Files… button">
</p>

---

## Features

| | |
|---|---|
| 🖥️ **Android as a second monitor** | Switch an Android phone or tablet from “Keyboard and mouse” to “Monitor” and it becomes a second display of the Mac, like Sidecar for iPad: drag windows onto it, touch it like a mouse. It stands where the device is in your layout and turns with it. Needs adb (cable or Wi‑Fi) and the Screen Recording permission. [More](#android-as-a-second-display) |
| 🖥️ **Monitor on a phone** | Plug a monitor into the phone (USB‑C hub or adapter), turn on “External monitor” in its card, and the monitor becomes a Mac display of its own, back by itself whenever it is plugged in. The phone's screen and its monitor work independently; up to four Mac displays on devices. Needs adb over Wi‑Fi, Samsung DeX off and the phone unlocked. [More](#a-monitor-plugged-into-the-phone) |
| 🖱️ **Cross at an edge** | Place a phone or tablet next to any edge of any display. When the cursor hits that edge, it moves to the device together with the keyboard. |
| ↩️ **Come back the same way** | Move the cursor to the device edge that faces the Mac and keep pushing: input returns to the Mac at the same height. ⌃⌥⌘⎋ always works too. |
| 👻 **The Mac cursor stays out of the way** | While you control a device, the Mac cursor is hidden and does not move. |
| 📱 **Up to three devices** | Three devices connect at once, each with its own zone in the layout. |
| 🎛️ **Switches per device** | Each device row has its own switches: keyboard and mouse, shared clipboard, Wi‑Fi, and a Files… button. Switch the keyboard and mouse off and the device stays connected for files and the clipboard. An Android device reached over adb also shows its battery: the charge and whether it is charging. When a device off the charger drops to 20 %, the menu bar icon gets the device’s outline, filled to its charge, with its percent: orange, red at 10 %. |
| 📐 **True size** | Enter the device screen size in points and pixels, then drag a corner so the device matches its physical size next to your displays. |
| 🔌 **Android: cable or Wi‑Fi** | Plug an Android phone or tablet into the Mac, or connect it over Wi‑Fi. Nothing to buy and nothing to install on it. Unplug the cable and input carries on over Wi‑Fi. |
| 📋 **Clipboard shared with Android** | Text copied on the Mac pastes on the Android device, and back. Works over adb (USB debugging or Wi‑Fi). |
| 📂 **Android files** | A window with the phone's storage: drag photos and files to Finder and back, over Wi‑Fi or a cable with USB debugging. |
| 🖼️ **iPhone photos** | A window with the photos and videos of an iPhone on a cable: copy them to the Mac, delete them from the iPhone. |
| 🎥 **Motion camera** | An Android phone or tablet records video while something moves in front of it and keeps the clips; it works without the Mac. Watch the clips or the live picture from the Mac. |
| 📡 **iPhone: ChameleonUltra** | A ChameleonUltra (or a similar Bluetooth board) acts as a Bluetooth keyboard and mouse for any device, an iPhone too. |
| 🔄 **Updates** | Updates install from the app (Sparkle, signed appcast). macOS permissions survive updates. |
| 🌍 **Your language** | The interface follows the system language: English, Russian, German, French, Spanish, Portuguese (Brazil), Italian, Chinese (Simplified), Japanese, Korean. |

### What you can do with an iPhone

- **Copy photos and videos to the Mac** over the cable: “Download…” into a folder, or ⌘C in the window and ⌘V in Finder. Files keep the iPhone's format (HEIC, MOV) and the capture date; a Live Photo comes as a pair, the photo and its video. About 35 MB/s. [More](#iphone-photos)
- **Delete photos and videos from the iPhone** after copying, with a confirmation. A Live Photo is deleted together with its video; everything goes to Recently Deleted on the iPhone.
- **Type on the iPhone with the Mac keyboard** through a ChameleonUltra on USB, which the iPhone sees as a Bluetooth keyboard. The mouse pointer on the iPhone does not move yet. [More](#iphone-chameleonultra-and-similar-boards)

## How it works

<p align="center">
  <img src="docs/images/architecture.svg" alt="A Mac running UniversalKM reaches an Android phone over a USB cable (AOA) or over Wi-Fi (ADB), and an Android phone or iPhone through a ChameleonUltra on USB acting as a Bluetooth keyboard and mouse">
</p>

UniversalKM lives in the menu bar. It captures the mouse and keyboard when the cursor enters a device's zone and sends key presses and motion to that device in one of three ways:

| Way | Devices | What you need | Delay |
|---|---|---|---|
| **USB cable** | Android | A cable that carries data. Nothing to switch on. | ≈ 1 ms |
| **Wi‑Fi (ADB)** | Android | Developer options on the phone, `adb` on the Mac | ≈ 5 ms¹ |
| **ChameleonUltra** or a similar board | Android, iPhone | The board on USB with the UniversalKM firmware | 15–30 ms |

The device always sees an ordinary keyboard and mouse: nothing is installed on it. The cable and Wi‑Fi come first because they need no extra hardware. One phone can use both, and the app moves between them by itself.

¹ Half of the adb round trip, 8 ms median on a home network (Samsung Galaxy S10e).

## Install

1. Download `UniversalKM-<version>.zip` from the [latest release](https://github.com/DeMoZ/UniversalKM/releases/latest) and move the app to Applications. First launch: right-click → Open.
2. Grant Accessibility access.
3. Connect a device:
   - **Android over a cable:** plug it in and press "Add…" next to it in the panel ([Android over USB](#android-over-usb)).
   - **Android over Wi‑Fi:** see [Android over Wi-Fi (ADB)](#android-over-wi-fi-adb).
   - **iPhone, or Android without developer options:** flash a ChameleonUltra with `chameleon-ultra-hid-dfu-app-<version>.zip` from the same release and pair the device with it ([iPhone: ChameleonUltra and similar boards](#iphone-chameleonultra-and-similar-boards)). The app asks for Bluetooth access.
4. Drag the device next to a display edge in the layout.

**Requirements:** macOS 14 or later, Apple Silicon. Building needs Xcode 27 and Swift 6.

## Android over USB

The Mac becomes an ordinary wired keyboard and mouse for the phone through the Android Open Accessory 2 protocol (AOA2 HID), the mechanism `scrcpy --otg` uses too. USB debugging is not needed, and nothing is installed on the phone.

1. Connect the phone or tablet with a cable that carries data (with a charge-only cable nothing shows up).
2. The panel lists it with an "Add…" button. Until you add it, the app leaves the phone alone: a phone plugged in just to charge keeps its on-screen keyboard.
3. Press "Add…", then drag the device next to a display edge.

- The phone is known by its serial number, so it keeps its place after unplugging, after a restart and in any USB mode (file transfer, charging only, tethering, photo transfer).
- Unplugging the cable returns input to the Mac, unless the phone is also on Wi‑Fi: then work carries on over Wi‑Fi.
- Quitting the app removes the keyboard and mouse from the phone, and its on-screen keyboard comes back.
- The **Keyboard and mouse** switch in the device row turns control of that device on and off without removing it: off, the cursor no longer goes to it, the phone loses the keyboard and mouse (its on-screen keyboard comes back), and it keeps its place, settings, files and clipboard. Switch it on again to get control back. This works over Wi‑Fi too; a ChameleonUltra device keeps its Bluetooth link, only the cursor stops going to it.
- It needs AOA 2, which practically every phone since Android 4.1 has. Some vendors leave AOA out; such a device is skipped, and Wi‑Fi or the Chameleon still work.
- Tested on a Samsung Galaxy S10e (Android 12).

How it works on the Mac: AOA is a handful of vendor control requests to the device on endpoint 0. IOKit lets any app send those without claiming an interface, so the app needs no libusb, no root and no special entitlement.

## Android over Wi-Fi (ADB)

Without a cable the app drives the phone over ADB: Android's built-in `hid` tool (`/system/bin/hid`) creates a virtual keyboard and mouse on the phone through UHID. No root and no app on the phone, but it needs developer options on the phone and `adb` on the Mac.

1. Install adb: `brew install android-platform-tools` (or Android Studio). The app finds it in `/opt/homebrew/bin`, `/usr/local/bin` and `~/Library/Android/sdk/platform-tools`; without it the panel shows how to install it.
2. On the phone, unlock developer options: Settings → About phone → tap "Build number" seven times.
3. Connect the phone one of two ways:
   - **Wireless debugging (Android 11 and later):** Developer options → Wireless debugging → "Pair device with pairing code" (not the QR code). In the panel press "Pair with code…" and enter the IP address with port and the six-digit code from that screen. From then on the app finds the phone on the network by itself whenever wireless debugging is on.
   - **Through the cable (any Android):** turn on USB debugging, plug the phone in, allow the Mac on the phone, and switch **Wi‑Fi** on in its row in the panel. The switch keeps your choice: it stays on when the phone restarts or goes out of range, and changes only when you click it. The phone stays reachable over Wi‑Fi until it restarts: a restart turns this Wi‑Fi off (Android does that). After a restart, plug the cable in once (or turn on **Wireless debugging** on the phone if it is paired with a code): the app brings Wi‑Fi back by itself within a minute, you do not touch the switch, and then the cable can go. A device with no saved choice gets the switch on when it is first reached over Wi‑Fi (for example after pairing with a code). A line under the switch says whether the phone is connected over Wi‑Fi or not reachable now. Switching it off disconnects the phone from Wi‑Fi, and the app does not reconnect it until you switch it on.
4. Add the device in the panel ("Add…") and place it next to a display edge.

- A phone on both the cable and Wi‑Fi uses the cable. Unplugging it switches to Wi‑Fi in under a second without returning the cursor to the Mac; plugging it back in switches back.
- If the phone leaves the network, input returns to the Mac within about 3 seconds. When it is back, the app reconnects by itself.
- Delay: the adb round trip over Wi‑Fi was 8 ms median (12 ms at the 90th percentile, rare spikes of 100 ms) on a home network. The cable is faster.
- **macOS asks once whether `adb` may find devices on your local network: allow it.** The app starts the adb server as its own process, so the server keeps working after the app quits (otherwise macOS cuts its network the moment UniversalKM closes, and `adb` in Terminal shows the phone `offline`). If you said no: System Settings → Privacy & Security → Local Network → turn on `adb`. The question comes back once after an update of platform-tools, because the path to `adb` contains its version.
- With developer options and wireless debugging on, every computer you allowed can control the phone. Turn wireless debugging on only on networks you trust; Android turns it off when you change networks.

## Shared clipboard (Android)

When an Android device of the layout has an adb connection (Wireless debugging as above, or USB debugging over the cable), it shares the clipboard with the Mac. Nothing is installed on the phone: the app puts a small helper on it (`/data/local/tmp/ukm-clipboard-*.jar`, a few KB) and runs it through `app_process` with debugging rights, the way scrcpy does. The helper exits when the phone disconnects or the app quits.

- **Both ways, right away.** Copy on the Mac and the text is on the phone's clipboard. Copy on the phone, with a finger or the Mac keyboard, and it is on the Mac's. Usually in under a second.
- **Text only**, up to 1 MB. Images, files and formatting are not shared.
- **Passwords stay on the Mac.** Content that password managers mark as concealed (`org.nspasteboard.ConcealedType` and similar markers) is not sent. Any other text is, including a password copied by hand from an ordinary window.
- **While the phone is locked,** Android hides its clipboard but still takes text from the Mac: it is there after unlocking.
- **Over the cable without USB debugging** (AOA) there is no shared clipboard: the panel says it needs USB debugging or Wi‑Fi.
- **Android 13 and newer** shows its own "copied" pop-up each time text arrives from the Mac (seen on Android 16); this is the system's and cannot be turned off.
- **Turn it off** per device: the "Shared clipboard" switch in the device row, under "Keyboard and mouse".
- The app never writes clipboard text to its log, only its length.

## Android files

In the panel, press “Files…” in the Android device's row, under its switches. A window opens with the device's shared storage: DCIM, Download, Documents and the other folders the phone's Files app shows. The button is there while the device is reachable through `adb`: over Wi‑Fi (see above) or a cable with USB debugging on. A device on the cable in keyboard-and-mouse mode only, without USB debugging, has no files.

- **Phone to Mac:** drag files or folders from the window to Finder or the desktop, or press ⌘C in the window and ⌘V in Finder (the window downloads the files first and says “Copied”), or press “Download…” and pick a folder. Double-click a file to open it on the Mac (a copy in a temporary folder; edits to it do not go back to the phone).
- **Mac to phone:** drag files or folders from Finder into the window (onto a folder in the list to put them there), or copy them in Finder and press ⌘V in the window, or press “Upload…”. If the name exists, the window asks whether to replace or skip.
- **On the phone:** new folder (⇧⌘N), rename (Return), delete (Delete). **Deleting removes the files from the phone at once, without a Trash.**
- Progress shows at the bottom of the window, and any transfer can be cancelled. A cancelled or broken transfer leaves no partial file under the real name, on the Mac or on the phone.
- The list refreshes by itself every 10 seconds and with ⌘R. Hidden files (names starting with a dot) are not shown, as in Finder.
- If the connection drops, the window shows “The device is not connected” and opens the folder again by itself when the phone is back over Wi‑Fi or the cable.
- Speed: 11–17 MB/s over home Wi‑Fi (measured on a Galaxy S10e and a Galaxy Tab A9); faster over the cable with USB debugging. With both a cable and Wi‑Fi, files go over the cable. A video of several gigabytes takes minutes over Wi‑Fi.
- Files are available while UniversalKM runs. The phone does not appear in Finder's sidebar: macOS requires an Apple Developer ID certificate for that.

## Android motion camera

An old Android phone or tablet can watch a room: it records video while something moves in front of its camera and stops when the picture is still again. It works on its own, without the Mac: the Mac can sleep or be away.

<p align="center">
  <img src="docs/images/motion-camera.png" width="440" alt="The motion camera window: the switch “Record when something moves”, the camera choice, sensitivity, stop delay, quality, space for clips, and the Live View… and Recordings… buttons">
</p>

1. Connect the device through `adb` (Wi‑Fi or a cable with USB debugging, as for files).
2. In the panel, under “Motion Camera”, press “Motion Camera…” next to the device: the camera window opens (one per device, so the panel stays short). Press “Install Camera…”. UniversalKM installs its small app, **UniversalKM Motion**, on the device over `adb` and gives it access to the camera and notifications, the right to start after a restart and no battery restrictions. Some phones (Xiaomi, some Samsung) ask to confirm the install on their screen first; a Samsung phone may check the app with Play Protect for a minute or two.
3. Turn on “Record when something moves”. Turning it off, in the window or on the device (in the UniversalKM Motion app or with “Turn off” in its notification), stops recording until it is turned on again from either side; it stays off after the device restarts. The device shows the camera indicator and a notification while the camera is on; Android does not let an app hide them. The screen can be turned off.

- **How it records:** each clip starts 3 seconds before the motion and ends when nothing has moved for the time set in “Stop after” (10 seconds by default). A clip is at most 10 minutes long; long motion goes on in the next file without a gap. A light switched on in the room is not motion. No sound is recorded.
- **Where:** `Movies/UniversalKM Motion/` on the device, named by the start time (`2026-11-10_14-32-05.mp4`). “Recordings…” in the camera window opens that folder in the files window; double-click a clip to watch it on the Mac. Clips also show in the device's gallery.
- **Camera:** rear, front or both. “Both” works where Android reports that the device can stream from both cameras at once; each camera then records its own clips (`… rear.mp4`, `… front.mp4`) at 720p. Elsewhere “Both” is greyed out (the Galaxy Tab A9 cannot, for example).
- **Live view:** “Live View…” in the camera window, or next to the device in the panel, shows the camera right now: rear, front or both side by side where the device can. It works with recording on or off and does not interrupt a clip. While the Mac watches, the device's notification says so; when the window closes, a camera opened only for viewing turns off. If the device cannot use two cameras at once, only the camera that records can be shown while it records.
- **Recording dot:** while a connected device records a clip, a red dot blinks on the UniversalKM icon in the menu bar.
- **Settings** (in the camera window): sensitivity, how long to wait before stopping, 720p or 1080p, and how much space the clips may take (4 GB by default: the oldest clips are deleted to stay under it). Files you put into that folder yourself are never deleted.
- **On its own:** the camera goes on after the device restarts (after the first unlock). If Android does not let it start by itself, the device shows “Tap to turn it back on”. Below 10 % battery without a charger the camera stops and goes on again when the charger is connected; keep the device on a charger. With less than 500 MB free it does not start new clips.
- **Privacy:** the app has no internet access and sends nothing anywhere. Clips reach the Mac only when you open or download them, the live picture only while “Live View” is open. Other apps on the device cannot turn the camera on, watch it or read its state: only `adb` can.
- Samsung and some other phones still stop background apps on their own. If the camera turns off by itself, set UniversalKM Motion's battery use to “Unrestricted” in the device's app settings.
- To remove it: uninstall UniversalKM Motion on the device like any app (the clips stay in Movies).

## Android screen on the Mac

The phone icon next to the device in the panel's “Motion Camera” section opens its screen on the Mac, live. Clicks and drags in the window are touches on the device, the wheel or trackpad scrolls, the right button is “Back”; the buttons under the picture are Back, Home and Recent Apps. Typed text, Return, Delete, the arrows and Tab go to the device while the window is active; Esc is “Back”; shortcuts with ⌘ stay on the Mac. It works over the cable or Wi‑Fi (`adb`); nothing is installed on the device.

This is for the times another app holds the camera: while the phone streams to YouTube from its camera, the motion camera cannot record or show “Live View” (Android gives the camera to the app on screen). Open the screen to see the stream and stop it with a click. “Live View” offers “Show Screen” when the camera does not answer.

The screen is captured by [scrcpy](https://github.com/Genymobile/scrcpy)'s server (v5.0.1, Apache License 2.0, unchanged, `Resources/scrcpy-server.jar`; `scripts/fetch-scrcpy-server.sh` downloads it and checks its SHA-256). The Mac copies it to `/data/local/tmp` and runs it through `adb` only while the window is open. While the device screen is off, the picture is black: Esc or the right button wakes it. Protected windows (banking apps, DRM video) are black as well. The lock screen's pattern is such a window: swipe the lock screen up, the dots appear by themselves (or press the dots button under the picture); draw your pattern through the dots it shows where they are on the device.

## Android as a second display

<p align="center">
  <img src="docs/images/second-monitor.svg" alt="Android as a second monitor: the picture goes to the device over adb, touches come back as the mouse">
</p>

In the device's card in the panel, “Use as” switches the phone or tablet between **Keyboard and mouse** and **Monitor** (like Sidecar for iPad); they exclude each other. As a monitor the device is a second display of the Mac, shown on it full screen. The display stands where the device's rectangle is in the layout (same edge, same offset, same physical size and orientation); moving, resizing or turning it there moves the display, and turning the device turns both. The Mac fills in the device's pixel size in its settings when it is missing. The display is in System Settings → Displays too; drag windows onto it. Switching back, the device or the cable going away removes the display, and its windows return to the main monitor. It works over the cable (about 12 Mbit/s of H.264) or Wi‑Fi (6 Mbit/s) through `adb`.

The first time, the Mac installs a small receiver app on the device (`Resources/ukm-display.apk`, only the foreground-service and notification permissions, built by `scripts/build-display-apk.sh`) and asks for **Screen Recording** — UniversalKM captures the virtual display to send it. The display is made with CoreGraphics' private `CGVirtualDisplay` (the API DeskPad and BetterDisplay use), so it is for direct downloads, not the Mac App Store, and a future macOS may change it. The device needs a hardware H.264 decoder (every phone has one). Touches on the device work as the mouse on that display: a touch is a click (two quick ones a double click), a drag is a drag, two fingers scroll, a long touch is the right button; the cursor goes back where it was when the finger lifts. More in `openspec/changes/add-android-second-display`.

### A monitor plugged into the phone

Plug a monitor into the phone (a USB‑C hub or adapter with video out) and turn on **External monitor** in the device's card: the monitor becomes a display of the Mac of its own, at the monitor's size (up to 2560 pixels on the long side). The switch keeps your choice: unplug the monitor, restart the phone or the app, and the display comes back by itself when the monitor is there again. The line under the switch says what is happening.

- **Samsung DeX off, phone unlocked.** With DeX on the monitor keeps showing DeX; the line says so and the display starts by itself once DeX is off. While the phone is locked the monitor is dark and comes back after the unlock. The receiver keeps the phone's screen on while the monitor runs and holds a wake lock while the Mac is connected (the CPU stays awake, so a locked phone costs some battery).
- **Wi‑Fi through the hub.** A phone on a hub has no free port for a cable, so the picture goes over adb Wi‑Fi (the Wi‑Fi switch of the device). Two displays on one phone share about 14 Mbit/s over Wi‑Fi; the Mac splits it by size.
- **Independent of the phone's own screen.** The phone's screen (a normal phone, “Keyboard and mouse”, or “Monitor”) and its monitor never stop, restart or wait for each other; both can be Mac displays at once, and the keyboard and mouse can go to the phone while its monitor shows a Mac display. At most four Mac displays on devices at once.
- **Arranging.** Place the display in System Settings → Displays like any monitor. The layout in the panel shows it read-only with a display icon; devices do not snap to it.
- **Rollback.** UniversalKM 0.1.20 does not downgrade the receiver on the device and says it is not compatible: remove it with `adb uninstall com.universalkm.display`, and the old app installs its own.

More in `openspec/changes/add-android-hdmi-monitor`.

## iPhone photos

<p align="center">
  <img src="docs/images/iphone-photos.png" width="760" alt="The iPhone photos window: a grid of photos and videos with names, dates, sizes and video lengths">
</p>

Connect an iPhone or iPad to the Mac with a cable and unlock it, then press “Photos…” next to it under “Files and Photos” in the panel. The row is there while the iPhone is on the cable, even if it is not on the layout. If the iPhone asks, tap “Trust”. A window opens with the iPhone's photos and videos, newest first. Videos show their length, Live Photos a LIVE badge.

- **Cable only:** photos are read over USB through the same system service as Image Capture. Over Bluetooth (Chameleon) and Wi‑Fi they are not visible.
- **To the Mac:** drag items from the window to Finder or the desktop, or press ⌘C in the window and ⌘V in Finder (the window downloads the files first and says “Copied”), or click “Download…” and choose a folder. Files are copied as they are, in the iPhone's formats (HEIC, MOV, JPG), with the capture date. A Live Photo is copied as a pair: the photo and its short video with the same name.
- **Deleting from the iPhone:** Delete, “Delete…” or the context menu, with a confirmation. The item disappears from Photos on the iPhone (a Live Photo with its video). Check Recently Deleted on the iPhone if you want it back.
- **New photos** show up after reconnecting the cable: the iPhone builds its list when it is connected, the same as in Image Capture.
- **With iCloud Photos and Optimize Storage on,** only what is stored on the iPhone itself is visible. If the iPhone does not allow deleting, “Delete…” is unavailable.
- While the window is open, the iPhone is busy with it: Photos and Image Capture on the Mac may not see it. Close the window and they see it again.
- Speed over the cable is about 35 MB/s (a 50 MB video in 1.5 s).
- The window cannot send photos to the iPhone.

## iPhone: ChameleonUltra and similar boards

iOS accepts no keyboard from a USB host and has no ADB, so an iPhone (or an Android phone without developer options) needs a Bluetooth keyboard the Mac can drive. That is a separate board on USB; this project uses a ChameleonUltra. The UniversalKM firmware turns it into an ordinary Bluetooth keyboard and mouse (BLE HID), and the device pairs with it like with any Bluetooth keyboard.

An iPad works the same way, but with the same Apple ID on both, Apple's Universal Control already does this without extra hardware.

### Why not the Mac's built-in Bluetooth

The obvious approach is for the Mac itself to pose as a Bluetooth keyboard. macOS does not allow it:

- **BLE.** `CBPeripheralManager` refuses to publish the HID service `0x1812`, as well as Device Information `0x180A` and Battery `0x180F`, with *"The specified UUID is not allowed for this operation"*. Without these services a phone will not accept the device as a keyboard.
- **Classic Bluetooth.** IOBluetooth has no supported API for the HID device role: a Mac can connect keyboards but cannot be one.
- **Universal Control** only works between a Mac and an iPad signed in to the same Apple ID.

#### A plain USB Bluetooth dongle does not help either

Plugging in a second Bluetooth adapter and driving it directly sounds simple. On macOS it does not work:

- macOS only uses its own Bluetooth controller and has no drivers for third-party USB adapters;
- claiming a USB interface of a device from your own program requires the restricted entitlement `com.apple.vm.device-access`, so libusb is refused even as root (plain control requests to a device, which Android over USB uses, need no claim);
- cheap "Wi‑Fi + Bluetooth" adapters such as the AIC8800 show up as a Windows driver disk.

This was checked with an AIC 88M80 adapter: it never switched into Bluetooth mode.

#### What does work

You need a separate microcontroller with Bluetooth LE that acts as an HID keyboard by itself and talks to the Mac over a USB port:

| Device | Chip | Notes |
|---|---|---|
| **ChameleonUltra** | nRF52840 | ✅ Used by UniversalKM. Keeps its NFC/RFID functions. |
| Nordic nRF52840 Dongle (PCA10059), Seeed XIAO nRF52840, Adafruit Feather nRF52840 | nRF52840 | Same chip as the Chameleon. Needs its own HID firmware. |
| ESP32‑S3 / ESP32‑C3 (any board with USB) | ESP32 | The cheapest option: BLE HID with NimBLE, USB serial to the Mac. |
| Raspberry Pi Pico W / Pico 2 W | RP2040 / RP2350 + CYW43439 | BLE HID with BTstack. |

Of these boards, the app supports only the ChameleonUltra for now. The transport is behind the `HIDTransport` protocol, so another board can be added with its own firmware and transport.

### The device used here: ChameleonUltra

[ChameleonUltra](https://github.com/RfidResearchGroup/ChameleonUltra) by RfidResearchGroup is an open-source, keyfob-sized NFC/RFID card emulator and reader. Inside is a **Nordic nRF52840**: a Cortex‑M4F with Bluetooth 5, everything a BLE keyboard needs. It was already at hand, so there was no need to buy an ESP32.

| | |
|---|---|
| **Model** | ChameleonUltra, hw v1, USB `6868:8686` |
| **Factory firmware** | v2.1.0 (you can roll back to it) |
| **UniversalKM firmware base** | upstream [`4c5bc2cb`](https://github.com/RfidResearchGroup/ChameleonUltra/commit/4c5bc2cb6b023d23f7bbc383c9b2b5e39f95419e) (v2.3.0‑14), nRF5 SDK 17, SoftDevice S140 7.2.0 |
| **Flashed with** | `nrfutil` over USB through the Chameleon's stock DFU bootloader. The bootloader is never changed. |
| **Built with** | Arm GNU Toolchain 12.2 and `make`, no Docker (`scripts/firmware-build.sh`) |

#### What the firmware adds

<p align="center">
  <img src="docs/images/firmware.svg" alt="Upstream ChameleonUltra, the project's firmware/src and 8 patches are built by firmware-build.sh into a DFU package, which nrfutil flashes to the Chameleon over USB DFU">
</p>

The project's own code is in `firmware/src/` (`ukm_hid.c`, `ukm_report_map.h`). Changes to upstream are eight small patches in `firmware/patches/`:

| Patch | What it does |
|---|---|
| `0001` Makefile | adds the HID sources and the SDK modules `ble_hids`, `ble_dis` |
| `0002` sdk_config | enables HID and Device Information, 3 simultaneous links, a larger GATT table |
| `0003` ble_main | HID services, advertising as `ChameleonUltra`, pairing without a code, a separate control link for the Mac |
| `0004` app_cmd | USB commands 9000–9006: turn the mode on, send keyboard or mouse reports to a given device, device list, counters |
| `0005` usb_main | when USB is unplugged: release all keys, and turn the mode off if the Mac has no Bluetooth link |
| `0006` application.ld | moves RAM to make room for a SoftDevice with three links |
| `0007` app_main | LESC handler when the PIN is off |
| `0008` peer_manager | pairing events that upstream dropped when the PIN is off |

HID reports: keyboard (ID 1, 8 bytes, plus LEDs) and mouse (ID 2, buttons, 16‑bit X/Y, wheel and horizontal scroll). Cards, slots, buttons and the stock Chameleon client keep working. The keyboard and mouse mode is turned on only by the app.

### ChameleonUltra: build and flash

```bash
scripts/firmware-build.sh       # build/ultra-dfu-app.zip
scripts/firmware-flash.sh       # flash over USB (stock DFU)
```

- **Build.** The script installs Arm GNU Toolchain 12.2 and `nrfutil` into `~/Library/Caches/UniversalKM-firmware-tools`, downloads the upstream firmware into `build/firmware-src/`, copies `firmware/src/` there and applies `firmware/patches/`.
- **Flash.** Quit the stock Chameleon client and UniversalKM: only one program can hold the port. The script puts the Chameleon into DFU by itself. If that fails, switch the Chameleon off, hold button B and plug in USB (LEDs 4 and 5 blink); the script waits.
- **Roll back to the official firmware:** `scripts/firmware-flash.sh --official` (the default version is `OFFICIAL_TAG` in `firmware/UPSTREAM`) or `scripts/firmware-flash.sh --official v2.3.0`.

### Pairing a phone or tablet

While UniversalKM runs, the Chameleon advertises itself as a Bluetooth keyboard named `ChameleonUltra`. Up to three devices connect at once. Reports go to the device that has the input.

- **Android:** Settings → Bluetooth → Pair new device → `ChameleonUltra`. Pointer and keyboard work right away.
- **iPhone / iPad:** Settings → Bluetooth → `ChameleonUltra`. The keyboard works right away. iOS shows a mouse pointer only with AssistiveTouch on (Accessibility → Touch → AssistiveTouch). On iPhone the pointer does not move yet: a known issue, task 1.16.
- **PIN.** If PIN pairing is on in the Chameleon settings, the phone asks for it; if it is off (the default), pairing needs no code. Switch it with the stock Chameleon client: `hw settings blepair -e` / `-d`; set the PIN with `hw settings blekey`.
- **Do not pair the Mac itself** with the Chameleon in Bluetooth settings. The Mac takes one of the three links and starts receiving the key presses. If you already did, choose "Forget This Device".
- **Pairing is remembered:** after the app or the Chameleon restarts, devices reconnect by themselves. To remove a pairing: "Forget device" on the phone, `hw settings bleclearbonds` on the Chameleon.
- **When the app is closed,** the Chameleon disconnects the devices and stops advertising until the next launch, and the phone's on-screen keyboard comes back.

### USB and Bluetooth between the Mac and the Chameleon

The app finds the Chameleon over USB by itself and keeps a Bluetooth connection to it at the same time (the stock Nordic UART link; this is not macOS pairing).

- If USB is unplugged, work continues over Bluetooth. When USB comes back, the app switches back to it.
- While the Mac is connected over Bluetooth, it takes one of the Chameleon's three links, leaving two for devices.
- If USB is unplugged and the Mac has no Bluetooth link, the Chameleon turns the keyboard and mouse mode off, releases all keys and disconnects the devices.

On first launch macOS asks for Bluetooth access; allow it. `Resources/Info.plist` keys: `LSUIElement` (menu bar only), `NSBluetoothAlwaysUsageDescription` (Bluetooth link to the Chameleon), `SUFeedURL` and `SUPublicEDKey` (updates).

## Building the app

```bash
scripts/build-app.sh          # build/UniversalKM.app
scripts/build-app.sh --zip    # + build/UniversalKM-<version>.zip
scripts/run.sh                # build, relaunch and follow the log
scripts/run.sh --ble-demo     # demo: a square drawn with the pointer, a click and "hello" on each device
scripts/build-android-helper.sh   # rebuild Resources/ukm-clipboard.jar (needs the Android SDK)
scripts/fetch-scrcpy-server.sh    # download Resources/scrcpy-server.jar (scrcpy v5.0.1, SHA-256 checked)
scripts/build-display-apk.sh      # rebuild Resources/ukm-display.apk, the second-monitor receiver (needs the Android SDK)
```

**Signing.** macOS ties the Accessibility and Input Monitoring permissions to the signing certificate. The script picks a certificate in this order:

1. `SIGN_IDENTITY`, if set;
2. the first "Apple Development" identity;
3. the project's self-signed certificate "UniversalKM Self-Signed" from the keychain;
4. with no certificate, an ad-hoc signature.

With a stable certificate, permissions survive rebuilds and updates; with ad-hoc signing they reset every time.

- **The project certificate** is in the login keychain (key and certificate "UniversalKM Self-Signed", valid 10 years) and in the repository secrets `SIGNING_CERTIFICATE_P12` / `SIGNING_CERTIFICATE_PASSWORD`, which sign releases. Back it up: Keychain Access → My Certificates → "UniversalKM Self-Signed" → Export… (.p12 with a password), and keep it in a password manager. If the certificate is lost, the next update asks for permissions once more.
- A self-signed certificate does not remove the macOS warning on first launch. Only an Apple Developer ID certificate with notarization does.

- **The motion camera app** (`Resources/ukm-motion.apk`) is built and committed; `build-app.sh` only copies it, so building the Mac app needs no Android SDK. After changing `android/motion-camera`, raise `versionCode` in `android/motion-camera/version.properties` and run `scripts/build-motion-apk.sh` (core tests, then the APK; `--test` runs only the tests). It needs the Android SDK (platform 34, build-tools), a JDK and the signing key `~/.config/universalkm/motion-release.keystore` with its password in `motion-release.pass` next to it. **Back up both files**: Android installs an update over the old app only with the same key; with a new key the app has to be uninstalled on each device first (the clips stay).
- **The second-monitor receiver** (`Resources/ukm-display.apk`) is built and committed like the motion camera app: `build-app.sh` only copies it. After changing `android/display`, raise `versionCode` in `android/display/version.properties` and run `scripts/build-display-apk.sh` (`--test` runs only the protocol checks, no SDK needed). It is signed with the same key as the motion camera app (`motion-release.keystore`, alias `ukm-motion`), so the same backup covers both. The Mac updates the receiver on the device by itself when its `versionCode` is older.

## Updates and releases

The app checks for updates once a day; the "Updates" button at the bottom of the panel checks right away. Updates are installed by [Sparkle](https://sparkle-project.org): it reads `appcast.xml` from the latest GitHub release and installs only archives signed with the project key (EdDSA).

- **Signing key.** The private half is in the keychain (account `UniversalKM`) and in the repository secret `SPARKLE_PRIVATE_KEY`; the public half is `SUPublicEDKey` in `Resources/Info.plist`. If the key is lost, installed copies cannot update. Back it up to a password manager, then delete the file:
  ```bash
  .build/artifacts/sparkle/Sparkle/bin/generate_keys --account UniversalKM -x ~/universalkm-sparkle.key
  ```
- **Releasing a version.** Bump `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`, write `docs/releases/v<version>.md`, merge into `main` and push a tag:
  ```bash
  git tag v0.1.0 && git push origin v0.1.0
  ```
  The `.github/workflows/release.yml` workflow checks that the tag matches the version, runs the tests, builds the app and the Chameleon firmware, signs the appcast and publishes a release with `UniversalKM-<version>.zip`, `appcast.xml` and `chameleon-ultra-hid-dfu-app-<version>.zip`.
- **Locally, without publishing:** `scripts/build-app.sh --zip && scripts/appcast.sh build/UniversalKM-<version>.zip`. The key is taken from the keychain.

## Support the project

UniversalKM is free. The "♥ Support" button at the bottom of the panel shows ways to support it. They are loaded from [DeMoZ/donations](https://github.com/DeMoZ/donations) (`universalkm.json`), so the links change without a new release.

> Plan and requirements: `openspec/changes/add-ble-hid-input-bridge/`; Android over USB and Wi‑Fi: `openspec/changes/add-android-usb-transport/`.
