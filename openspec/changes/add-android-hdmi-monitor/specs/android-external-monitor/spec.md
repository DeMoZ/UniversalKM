# Spec Delta

## Purpose

Makes a monitor that is plugged into an Android phone or tablet (USB-C hub or adapter, seen by Android as a presentation display) an extended display of the Mac. The picture goes from the Mac through adb and the UniversalKM receiver to that monitor.

## ADDED Requirements

### Requirement: Seeing the device's monitor
For every Android device reachable through adb, the Mac SHALL notice within 20 seconds when a monitor is plugged into it or removed. The device's card SHALL show an "External monitor" row while a monitor is seen or its switch is on, and SHALL not show the row otherwise. A device without adb SHALL show it only while its switch is on, with the line "The device is not connected through adb."

#### Scenario: Monitor plugged in
- **WHEN** a monitor is plugged into the phone's USB-C hub and the phone is on adb over Wi‑Fi
- **THEN** within 20 seconds the phone's card shows "External monitor" with its switch off and a line with the monitor's name and resolution, for example "HDMI Screen connected · 2560 × 1600"

#### Scenario: No monitor and switch off
- **WHEN** a device has no monitor plugged in and its External monitor switch is off
- **THEN** its card has no External monitor row

#### Scenario: Device without adb
- **WHEN** a device is connected only through ChameleonUltra or AOA, and its External monitor switch is off
- **THEN** its card has no External monitor row, whatever is plugged into it
- **WHEN** the same device has its switch on
- **THEN** its card has the row with the line "The device is not connected through adb." and no display starts

### Requirement: The switch keeps the user's choice
The External monitor switch SHALL show the saved choice and SHALL change only when the user clicks it. The choice SHALL be kept per device across unplugging the monitor, losing the connection, failed starts, DeX, phone restarts and app restarts. The real state SHALL be shown as text next to it.

#### Scenario: App restarted
- **WHEN** the switch is on and UniversalKM is quit and opened again
- **THEN** the switch is still on, and if the monitor is there the Mac display comes back without a click

#### Scenario: Monitor unplugged
- **WHEN** the switch is on and the monitor is unplugged
- **THEN** the switch stays on and the line says that there is no monitor on the device and the display will come back by itself

#### Scenario: Start failed
- **WHEN** the switch is on and a start fails
- **THEN** the switch stays on and the line shows the reason and when the Mac tries again

### Requirement: Automatic start
While the switch is on, the device is reachable through adb and its monitor is seen, the Mac SHALL start the display without further clicks, also after the monitor is replugged or adb reconnects. After a failure it SHALL try again at most three times, 30 seconds apart, then wait for a change (monitor, adb or a click) and say so.

#### Scenario: Switch turned on
- **WHEN** the monitor is plugged in and the user turns the switch on
- **THEN** within 15 seconds macOS has one more display and the monitor shows it

#### Scenario: Monitor replugged
- **WHEN** the switch is on, the display is running, and the monitor is unplugged and plugged in again
- **THEN** the display goes away and comes back without a click within 30 seconds of plugging in

#### Scenario: Failure keeps repeating
- **WHEN** three starts in a row fail
- **THEN** the Mac stops trying, the switch stays on, and the line says to turn the switch off and on to try again

### Requirement: An extended Mac display with the monitor's resolution
The Mac SHALL create an extended (not mirrored) display with the monitor's current resolution, one Mac point per monitor pixel. A resolution with more than 2560 pixels on the long side, or one the device cannot decode, SHALL be reduced with the same proportions. A change of the monitor's resolution SHALL change the display's resolution, and its windows SHALL stay on it.

#### Scenario: 2560 × 1600 monitor
- **WHEN** the display starts on a monitor running at 2560 × 1600
- **THEN** macOS Settings → Displays shows a 2560 × 1600 display named after the device, and a window dragged onto it shows on the monitor without stretching

#### Scenario: Monitor resolution changes
- **WHEN** the monitor's resolution changes from 2560 × 1600 to 1920 × 1200 while the display runs
- **THEN** the Mac display becomes 1920 × 1200 and the windows on it stay there

#### Scenario: 4K monitor
- **WHEN** the monitor runs at 3840 × 2160
- **THEN** the Mac display is 2560 × 1440 and the monitor shows it full screen

### Requirement: A smaller monitor picture when two pictures do not fit
When the device cannot decode a picture for its own screen and one for its monitor at full size at once, the monitor's display SHALL be reduced with the same proportions so that both fit, and its running line SHALL say that it is reduced. The device's own screen SHALL never be reduced, stopped or refused because of the monitor while the monitor's reduced size leaves room for it.

#### Scenario: Not enough decoders for two pictures at full size
- **WHEN** the device cannot decode its own screen's picture and a 2560 × 1600 picture at once, and the monitor display starts
- **THEN** the Mac display is created at the largest of 1920 × 1200 or 1280 × 800 that the device can decode next to its screen's picture, the monitor shows it full screen, and the line ends with "reduced"

#### Scenario: Phone screen picked after the reduced monitor started
- **WHEN** the monitor display runs reduced for that reason and the user picks Monitor for the phone's own screen
- **THEN** the phone's screen becomes a Mac display at its full size and the monitor's display runs on without a gap

### Requirement: Picture on the monitor
The monitor SHALL show the Mac display full screen with "Waiting for the Mac…" until the first picture. The device's own screen SHALL keep showing its own apps, and the device SHALL not go to sleep by itself while the display runs. Moving and typing on the Mac display SHALL reach the monitor within 120 ms over Wi‑Fi on the same network.

#### Scenario: Phone in use
- **WHEN** the display runs and the user opens another app on the phone's own screen
- **THEN** the monitor keeps showing the Mac display

#### Scenario: No input for ten minutes
- **WHEN** the display runs and nobody touches the phone or the Mac for 10 minutes
- **THEN** the monitor still shows the Mac display

#### Scenario: Stopwatch photo
- **WHEN** a stopwatch with milliseconds runs on the Mac display and both screens are photographed together
- **THEN** the monitor is at most 120 ms behind over Wi‑Fi

### Requirement: Cursor, windows and the layout
The monitor SHALL be a display like any other: the Mac cursor and windows move onto it, and it has no touch input. The panel's layout view SHALL draw it as a read-only Mac display named after the device. Devices SHALL not snap to it. A device's hand-off zone SHALL not cover an edge where the monitor display touches.

#### Scenario: Moving the cursor onto it
- **WHEN** the monitor display stands right of the main display in macOS Settings → Displays and the cursor moves past the main display's right edge
- **THEN** the cursor goes onto the monitor

#### Scenario: Zone next to the monitor
- **WHEN** a phone in Keyboard and mouse mode sits on the main display's right edge and the monitor display is placed on that same edge
- **THEN** the cursor crossing the part of the edge shared with the monitor goes onto the monitor, and only the rest of the edge hands the input to the phone

#### Scenario: Dragging a device to it
- **WHEN** a device is dragged next to the monitor display in the layout view
- **THEN** it snaps to a Mac display edge, never to the monitor display

### Requirement: Keyboard and mouse to the same phone
While the phone's monitor shows a Mac display, the phone SHALL stay a keyboard-and-mouse target exactly as its own switches say. Keys and mouse movement sent to the phone SHALL reach the app on the phone's own screen.

#### Scenario: Typing on the phone while the monitor runs
- **WHEN** the display runs on the phone's monitor and the cursor passes into the phone through its zone
- **THEN** keys typed on the Mac appear in the app on the phone's screen, and the monitor keeps showing the Mac display

### Requirement: The device's own screen and its monitor are independent
The device's own screen (the picker: Keyboard and mouse or Monitor) and its external monitor (the switch) SHALL work independently: either, both or neither can be a Mac display at the same time. Changing the picker SHALL never stop, restart or pause the external display, and turning the External monitor switch on or off SHALL never stop, restart or pause the device's screen display or its keyboard-and-mouse mode. Stopping one of them SHALL leave the other one's receiver running on the device.

#### Scenario: Picker set to Monitor while the monitor runs
- **WHEN** the external display runs and the user picks Monitor for the phone's own screen
- **THEN** the phone's screen becomes one more Mac display, the external display keeps running without a gap (the same macOS display, its windows stay), and the External monitor line keeps saying "Showing a Mac display"

#### Scenario: Back to Keyboard and mouse
- **WHEN** the phone's screen and its monitor are both Mac displays and the picker goes back to Keyboard and mouse
- **THEN** the phone's screen display goes away, the phone is a keyboard-and-mouse target again, and the external display keeps running without a gap

#### Scenario: Monitor switched on while the phone's screen is a monitor
- **WHEN** the phone's screen is a Mac display through the picker and the user turns the External monitor switch on
- **THEN** macOS gets one more display on the monitor, and the phone's screen display keeps running without a gap

#### Scenario: Monitor switched off while the phone's screen is a monitor
- **WHEN** both run and the user turns the External monitor switch off
- **THEN** only the monitor's display goes away; the phone's screen display and its receiver keep running

### Requirement: Several monitors at once
Each Android device SHALL have at most one Mac display on its own screen and one on its external monitor. At most four Mac displays SHALL run on Android devices at the same time, own screens and external monitors together. A start that would be the fifth SHALL not happen, and the row SHALL say why. A switch-on start SHALL begin by itself as soon as fewer than four run.

#### Scenario: Tablet screen, phone screen and phone monitor
- **WHEN** the tablet is a monitor through its picker, the phone is a monitor through its picker, and the phone's External monitor switch is on
- **THEN** macOS has three extra displays: one on the tablet, one on the phone's screen and one on the phone's monitor

#### Scenario: A fifth one
- **WHEN** four displays run on devices and another device's External monitor switch is turned on
- **THEN** no fifth display appears, the switch stays on, the line says that four Mac displays run on devices already, and the display starts by itself when one of the four stops

### Requirement: Phone locked
When the phone locks or its screen turns off while the display runs, the Mac SHALL keep the display and its windows and SHALL say in the row that the phone is locked and the monitor is dark until it is unlocked. After unlocking, the picture SHALL come back without a click.

#### Scenario: Power button pressed
- **WHEN** the display runs and the phone's power button is pressed
- **THEN** the monitor goes dark, the Mac display stays, and the row says "The phone is locked: the monitor is dark until you unlock it."

#### Scenario: Unlocked again
- **WHEN** the phone is unlocked again
- **THEN** the monitor shows the Mac display again within 5 seconds and the line goes back to "Showing a Mac display"

### Requirement: Samsung DeX
While Samsung DeX is on, the Mac SHALL not run the display, SHALL say in the row that DeX has to be turned off, and SHALL not retry until the device's monitor changes. When DeX goes on during a running display, the display SHALL end with that reason. When DeX goes off and the switch is on, the display SHALL start by itself.

#### Scenario: DeX on at start
- **WHEN** DeX is on and the switch is turned on
- **THEN** no Mac display appears and the line says "Samsung DeX is on. Turn DeX off on the phone; the display then starts by itself."

#### Scenario: DeX turned off
- **WHEN** the line says DeX is on and the user turns DeX off on the phone
- **THEN** the Mac display starts without a click

### Requirement: Monitor unplugged or connection lost
When the monitor is unplugged, the receiver is closed or the connection to the device is lost, the Mac SHALL remove the display within 5 seconds, its windows SHALL go back to the other displays, the row SHALL say why, and nothing of the session SHALL stay on the device. The switch SHALL stay on.

#### Scenario: Monitor unplugged while running
- **WHEN** the monitor's cable is pulled while the display runs
- **THEN** within 5 seconds the display is gone from macOS Settings → Displays, the windows are on the other displays, and the line says there is no monitor on the device now

#### Scenario: Wi‑Fi lost
- **WHEN** the phone leaves the Wi‑Fi network while the display runs over Wi‑Fi
- **THEN** the display is gone within 5 seconds and comes back by itself when adb reaches the phone again and the monitor is still there

### Requirement: The monitor falls back to the phone's picture
When the monitor shows the phone's own screen again (Samsung's mirror) while the display runs and the receiver has not said why, the Mac SHALL notice it within 15 seconds, end the display with that reason in the row, and try again as after a failed start.

#### Scenario: Picture replaced by the mirror
- **WHEN** the display runs and the receiver's picture disappears from the monitor so that it shows a copy of the phone's screen
- **THEN** within 15 seconds the line says "The monitor went back to the phone's picture." with "Tries again in 30 s.", and the display comes back by itself

### Requirement: Turning the monitor off
Turning the switch off SHALL remove the display. Its windows SHALL go back to the other displays, and nothing of the session SHALL stay on the device: no receiver service, no notification, no adb forward. The monitor then shows what the device itself shows there.

#### Scenario: Switch off
- **WHEN** the user turns the switch off while the display runs
- **THEN** the display is gone from macOS, the receiver service and its notification are gone from the phone, `adb forward --list` has no forward to it, and the line shows the monitor's name and resolution

### Requirement: Cable or Wi‑Fi
The display SHALL use the device's adb connection, the cable when there is one, else Wi‑Fi. It SHALL send a higher bitrate over the cable and for larger resolutions. When the device's own screen and its monitor are both Mac displays, their streams together SHALL stay within one budget per device and link (14 Mbit/s over Wi‑Fi, 30 Mbit/s over USB), shared by pixel count, and a change of the share SHALL not restart either display. The running line SHALL name the link.

#### Scenario: Phone on a hub, Wi‑Fi only
- **WHEN** the phone's only USB-C port is on the hub with the monitor and adb reaches the phone over Wi‑Fi
- **THEN** the display runs and the line says "Showing a Mac display · 2560 × 1600 · Wi‑Fi"

#### Scenario: Device also on the cable
- **WHEN** a device with a monitor is also connected to the Mac with an adb cable
- **THEN** the picture goes over the cable and the line ends with "USB"

#### Scenario: Two pictures over one phone's Wi‑Fi
- **WHEN** the phone's screen (1080 × 2280) and its monitor (2560 × 1600) are both Mac displays over Wi‑Fi
- **THEN** both run, the log shows bitrates of about 5.3 and 8.7 Mbit/s (together at most 14), and the monitor's display was not restarted when the phone's screen display started

### Requirement: Receiver install and update
Before the first start, and whenever the device has an older receiver than the one in UniversalKM, the Mac SHALL install the receiver by itself and show that in the line. A receiver that does not match the Mac's protocol SHALL be updated, not used.

#### Scenario: Receiver too old
- **WHEN** the device has the receiver from UniversalKM 0.1.20 and the switch is turned on
- **THEN** the line shows "Installing the receiver on the device…", then the display starts without another click

#### Scenario: Update while the device's other display runs
- **WHEN** the phone's screen is a Mac display and the External monitor switch is turned on while the receiver on the phone is older than the one in UniversalKM
- **THEN** the phone's screen display ends, the receiver is updated, the monitor's display starts, and the phone's screen display starts again by itself with the line "The receiver on the device was updated; the display starts again." (Android ends every part of an app it replaces, so both have to restart)

### Requirement: Screen Recording permission
Without macOS Screen Recording the display SHALL not start. The row SHALL say that Screen Recording is needed, with a button that opens the right page of System Settings. The system dialog SHALL appear only after a click on the switch, never after an automatic start.

#### Scenario: No Screen Recording, automatic start
- **WHEN** Screen Recording is not allowed, the switch is on, and the app starts with the monitor plugged in
- **THEN** no dialog appears, no display is created, and the row says "Screen Recording is needed to send the display." with an "Open Settings" button

#### Scenario: No Screen Recording, click
- **WHEN** Screen Recording is not allowed and the user turns the switch on
- **THEN** macOS's dialog about Screen Recording appears once and the row says the same as above

### Requirement: Status shown in words
Every state of the External monitor row SHALL be shown in words, not by color alone, in every language of the app. Warnings SHALL also have a symbol.

#### Scenario: Russian interface
- **WHEN** the app runs in Russian and the display runs over Wi‑Fi
- **THEN** the row title, the help text and the running line are in Russian

#### Scenario: Warning
- **WHEN** the phone is locked while the display runs
- **THEN** the line shows a lock symbol and the words, not only a colored mark
