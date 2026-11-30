import AppKit
import SwiftUI
import UniversalKMCore

/// The menu bar panel (design D13, D14): status, the arrangement of displays and devices, device
/// controls, and the LocalAIBar-style footer.
struct MenuBarView: View {
    @ObservedObject var app: AppDelegate
    @Bindable var state: AppStateManager
    @ObservedObject var donate: DonateModel
    @State private var showDonate = false
    @State private var selection: UUID?
    @State private var adding = false
    @State private var newKind = DeviceKind.phone
    @State private var newName = ""
    @State private var newHostPeerID: UInt16?
    @State private var sectionsHeight: CGFloat = 600
    /// Devices whose Wi‑Fi switch is being turned on or off now, and the last error of the switch.
    @State private var wifiPending: Set<UInt16> = []
    @State private var wifiErrors: [UInt16: String] = [:]

    /// The screen with the menu bar minus the header, footer, paddings and the popover arrow.
    private static var maxSectionsHeight: CGFloat {
        let screen = NSScreen.screens.first?.visibleFrame.height ?? 800
        return max(300, screen - 150)
    }

    /// The firmware section of the README in the user's language (Russian or English).
    static var readmeFirmware: URL {
        Locale.preferredLanguages.first?.hasPrefix("ru") == true
            ? URL(string: "https://github.com/DeMoZ/UniversalKM/blob/main/README.ru.md#chameleonultra-сборка-и-прошивка")!
            : URL(string: "https://github.com/DeMoZ/UniversalKM#chameleonultra-build-and-flash")!
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if showDonate {
                DonateView(model: donate, close: { showDonate = false })
            } else {
                // Never taller than the screen: a popover that does not fit is moved by AppKit, and its
                // arrow leaves the menu bar icon. Past that height the sections scroll.
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 14) {
                        if !state.isCaptureRunning { permissionBanner }
                        layoutSection
                        devicesSection
                        if app.appleDeviceOnCable != nil { filesSection }
                        if !motionCameraDevices.isEmpty {
                            MotionCameraSection(cameras: app.motionCameras, devices: motionCameraDevices,
                                                open: app.openMotionCamera, openLive: app.openMotionLive,
                                                openScreen: app.openScreen)
                        }
                        connectionsSection
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sectionsHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(sectionsHeight, Self.maxSectionsHeight))
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        // Solid background: the default translucent material lets windows behind show through.
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
    }

    /// An Android device reachable through adb now (add-android-file-browser design D2).
    private func hasFiles(_ device: PlacedDevice) -> Bool {
        device.hostPeerID.flatMap(state.androidStatus.device)?.fileTransport != nil
    }

    /// Android devices on adb now, and those that had the motion camera (their state shows as unknown).
    private var motionCameraDevices: [PlacedDevice] {
        state.arrangement.devices.filter { device in
            hasFiles(device) || device.hostPeerID.map(app.motionCameras.known.contains) == true
        }
    }

    private var selectedDevice: PlacedDevice? {
        state.arrangement.devices.first { $0.id == selection }
    }

    // MARK: Header

    /// The app and where the input goes now; while it is on a device, the way back is right here.
    private var header: some View {
        HStack(spacing: 10) {
            // The app icon from the bundle; a `swift run` build has none and shows the generic one.
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 28, height: 28)
            Text("UniversalKM").font(.headline)
            Spacer()
            if let device = state.currentDevice {
                HStack(spacing: 6) {
                    Image(systemName: device.kind == .tablet ? "ipad" : "iphone")
                    Text(device.displayName).lineLimit(1)
                    Button("Back to the Mac") { state.releaseToMac() }
                        .controlSize(.small)
                        .help("The keyboard and mouse go back to the Mac")
                }
                .font(.caption.weight(.medium))
                .padding(.leading, 8).padding(.trailing, 3).padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.15), in: Capsule())
                .foregroundStyle(Color.accentColor)
            } else {
                Label("Input: Mac", systemImage: "desktopcomputer")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
            }
        }
    }

    private var permissionBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("No Accessibility access").fontWeight(.medium)
                Text("Without it the keyboard and mouse stay on the Mac.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
            .controlSize(.small)
        }
        .font(.callout)
        .padding(10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Layout

    private var layoutSection: some View {
        PanelSection("Layout") {
            Button {
                newHostPeerID = nil
                newName = ""
                adding = true
            } label: { Label("Add Device", systemImage: "plus") }
                .disabled(!state.arrangement.canAddDevice || adding)
                .help(state.arrangement.canAddDevice ? String(localized: "Add a device") : String(localized: "Chameleon holds at most three devices"))
        } content: {
            VStack(spacing: 6) {
                ArrangementView(state: state, selection: $selection)
                Text("Drag a device next to a display edge")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Devices

    private var devicesSection: some View {
        PanelSection("Devices") {
            EmptyView()
        } content: {
            PanelCard {
                if state.arrangement.devices.isEmpty && state.unboundHosts.isEmpty && !adding {
                    Text("Connect an Android phone or tablet with a cable or over Wi‑Fi, or pair a device with ChameleonUltra, then add it with the “+” button.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                }
                ForEach(Array(state.arrangement.devices.enumerated()), id: \.element.id) { index, device in
                    if index > 0 { PanelDivider() }
                    deviceRow(device)
                    if device.id == selection {
                        speedControl(device)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 10)
                    }
                }
                ForEach(state.unboundHosts, id: \.self) { peer in
                    if !state.arrangement.devices.isEmpty || peer != state.unboundHosts.first { PanelDivider() }
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle.fill").foregroundStyle(.tint).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(state.hostName(peer)).fontWeight(.medium)
                            Text("Connected, not on the layout yet").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Add…") {
                            newHostPeerID = peer
                            newName = state.androidStatus.device(peer)?.name ?? ""
                            adding = true
                        }
                        .controlSize(.small)
                        .disabled(!state.arrangement.canAddDevice)
                    }
                    .font(.callout)
                    .padding(10)
                }
                if adding {
                    if !state.arrangement.devices.isEmpty || !state.unboundHosts.isEmpty { PanelDivider() }
                    addForm.padding(10)
                }
            }
        }
    }

    private func deviceRow(_ device: PlacedDevice) -> some View {
        let selected = device.id == selection
        return VStack(alignment: .leading, spacing: 8) {
            deviceHeader(device, selected: selected)
            // Only for a bound device: one waiting for a host has nothing to switch yet.
            if let peer = device.hostPeerID { deviceSwitches(device, peer: peer).padding(.leading, 32) }
        }
        .font(.callout)
        .padding(10)
        .contentShape(Rectangle())
        .background(selected ? Color.accentColor.opacity(0.08) : .clear)
        .onTapGesture { selection = selected ? nil : device.id }
    }

    /// The switches of a device, one under the other as in System Settings: the keyboard and mouse,
    /// and (Android) the shared clipboard.
    private func deviceSwitches(_ device: PlacedDevice, peer: UInt16) -> some View {
        VStack(spacing: 6) {
            // Keyboard and mouse or a second monitor, never both (add-android-second-display design D8): only
            // for an Android device, and only while adb reaches it (the picture goes through adb).
            if AndroidPeerRegistry.isAndroidPeer(peer), state.androidStatus.adbPath != nil {
                DeviceModePicker(displays: app.secondDisplays, peer: peer, name: device.displayName,
                                 available: app.motionCameras.isConnected(peer))
            }
            if !state.monitorPeers.contains(peer) {
                switchRow("Keyboard and mouse", isOn: Binding(
                    get: { device.isInputOn },
                    set: { state.setInput($0, of: device.id) }
                ))
                .help(device.isInputOn
                      ? String(localized: "Click to stop sending the keyboard and mouse to this device. It stays connected: files and the clipboard keep working.")
                      : String(localized: "Click to send the keyboard and mouse to this device again."))
            }
            if AndroidPeerRegistry.isAndroidPeer(peer) {
                let clipboard = state.clipboard
                switchRow("Shared clipboard", isOn: Binding(
                    get: { clipboard.isEnabled(peer) },
                    set: { clipboard.setEnabled($0, for: peer) }
                ))
                .help("Text copied on the Mac can be pasted on the device, and back. Needs adb: USB debugging or Wi‑Fi.")
            }
            if AndroidPeerRegistry.isAndroidPeer(peer), state.androidStatus.adbPath != nil,
               let status = state.androidStatus.device(peer) {
                wifiRow(status)
                if status.isExternalMonitorOn || status.externalMonitor != nil {
                    ExternalMonitorRow(displays: app.secondDisplays, status: status)
                }
            }
            // Only while adb reaches the device (add-android-file-browser design D2).
            if hasFiles(device) {
                HStack {
                    Text("Files on the device")
                    Spacer()
                    Button("Files…") { app.openFiles(device) }
                        .controlSize(.small)
                }
                .help("Files on “\(device.displayName)”: copy them to and from the Mac")
            }
        }
    }

    /// adb over Wi‑Fi of an Android device. The switch shows the user's choice, not the connection: it
    /// stays on while the phone restarts or is away, and changes only by a click. The line under it says
    /// what the connection really is.
    @ViewBuilder
    private func wifiRow(_ status: AndroidDeviceStatus) -> some View {
        let peer = status.peerID
        let pending = wifiPending.contains(peer)
        // No line while a click is being handled: the spinner shows that.
        let note = pending ? AndroidWiFiNote.none
            : AndroidWiFiNote.make(isOn: status.isWiFiOn, connected: status.hasWiFi,
                                   restoring: status.isRestoringWiFi, needsCable: status.wifiNeedsCable)
        HStack {
            Text("Wi‑Fi")
            Spacer()
            if pending { ProgressView().controlSize(.small) }
            Toggle("Wi‑Fi", isOn: Binding(
                get: { status.isWiFiOn },
                set: { setWiFi($0, peer) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(pending)
        }
        .onChange(of: status.hasWiFi) { _, connected in
            // The old click error must not come back after a later disconnect.
            if connected { wifiErrors[peer] = nil }
        }
        .help("Keep adb on Wi‑Fi for this device, so it works without the cable. Off: the app disconnects it from Wi‑Fi and does not reconnect.")
        switch note {
        case .none:
            EmptyView()
        case .restoring:
            wifiNote(Text("Switching Wi‑Fi back on through the cable…"), .secondary)
        case .connected:
            wifiNote(Text("Connected over Wi‑Fi"), .secondary)
        case .needsCable:
            wifiNote(Text("The phone restarted, and a restart turns off Wi‑Fi that was switched on through the cable. Connect the cable once: Wi‑Fi comes back by itself, then the cable can go. Or turn on Wireless debugging on the phone if it is paired with a code."), .orange)
        case .unreachable:
            wifiNote(Text("Not reachable over Wi‑Fi now. The app keeps trying. If the phone restarted, connect the cable once or turn on Wireless debugging."), .secondary)
        }
        // The error of the last click is shown only while Wi‑Fi is on and there is no connection.
        if let error = wifiErrors[peer], status.isWiFiOn, !status.hasWiFi, !pending {
            wifiNote(Text(verbatim: error), .orange)
        }
    }

    private func wifiNote(_ text: Text, _ color: Color) -> some View {
        text
            .font(.caption)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func setWiFi(_ on: Bool, _ peer: UInt16) {
        wifiPending.insert(peer)
        wifiErrors[peer] = nil
        state.android.setWiFi(on, peerID: peer) { result in
            Task { @MainActor in
                wifiPending.remove(peer)
                if case .failure(let error) = result {
                    wifiErrors[peer] = String(localized: "Could not enable Wi‑Fi: \(AndroidWiFiView.text(error))")
                }
            }
        }
    }

    private func switchRow(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private func deviceHeader(_ device: PlacedDevice, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: device.kind == .tablet ? "ipad" : "iphone")
                .font(.title3)
                .foregroundStyle(selected ? Color.accentColor : .secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.displayName).fontWeight(.medium)
                HStack(spacing: 4) {
                    Circle().fill(state.isConnected(device) ? Color.green : Color.gray.opacity(0.6)).frame(width: 6, height: 6)
                    Text(connectionText(device))
                    if let peer = device.hostPeerID, let battery = state.androidStatus.device(peer)?.battery {
                        batteryLabel(battery)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(selected ? 0 : -90))
            Menu {
                Button("Rebind") { state.rebind(device.id) }
                    .help("The next device to connect becomes “\(device.displayName)”")
                Divider()
                Button("Remove from the Layout", role: .destructive) {
                    if selection == device.id { selection = nil }
                    state.removeDevice(device.id)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More for “\(device.displayName)”")
        }
    }

    /// "􀛨 85 % · charging" after the connection of an Android device.
    private func batteryLabel(_ battery: AndroidBattery) -> some View {
        let low = battery.percent <= 15 && !battery.isPlugged
        let state = switch battery.state {
        case .charging: String(localized: "charging")
        case .full: String(localized: "charged")
        case .notCharging: String(localized: "not charging")
        case .discharging: String(localized: "on battery")
        }
        return HStack(spacing: 3) {
            Text(verbatim: "·")
            Image(systemName: Self.batterySymbol(battery))
                .foregroundStyle(low ? Color.red : battery.state == .charging ? Color.green : Color.secondary)
            Text(verbatim: "\((Double(battery.percent) / 100).formatted(.percent)) · \(state)")
        }
        .help(String(localized: "Battery of the device: \((Double(battery.percent) / 100).formatted(.percent)), \(state)"))
    }

    private static func batterySymbol(_ battery: AndroidBattery) -> String {
        if battery.state == .charging || battery.state == .full { return "battery.100percent.bolt" }
        return switch battery.percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }

    /// Every channel an Android device is on now ("USB · Wi‑Fi" when both), else the one connection.
    private func connectionText(_ device: PlacedDevice) -> String {
        if state.connection(of: device) != nil, let peer = device.hostPeerID,
           let status = state.androidStatus.device(peer) {
            var channels: [String] = []
            if status.hasUSB || status.hasADBOverUSB { channels.append(String(localized: "USB")) }
            if status.hasWiFi && !status.isWiFiOff { channels.append(String(localized: "Wi‑Fi")) }
            if !channels.isEmpty { return channels.joined(separator: " · ") }
        }
        return switch state.connection(of: device) {
        case .usb: String(localized: "USB")
        case .wifi: String(localized: "Wi‑Fi")
        case .chameleon: String(localized: "Bluetooth via Chameleon")
        case nil: String(localized: "Waiting for connection…")
        }
    }

    // MARK: Files and photos

    /// The iPhone on the cable: its photos window. Android files are in each device row.
    private var filesSection: some View {
        PanelSection("Files and Photos") {
            EmptyView()
        } content: {
            PanelCard {
                if let name = app.appleDeviceOnCable {
                    sourceRow(icon: "photo.on.rectangle.angled", title: name,
                              subtitle: String(localized: "Photos and videos, on the cable"), button: String(localized: "Photos…")) {
                        app.openPhotos()
                    }
                    .help("Photos and videos of “\(name)” on the cable: copy them to the Mac, delete them from the iPhone")
                }
            }
        }
    }

    private func sourceRow(icon: String, title: String, subtitle: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(.tint).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(button, action: action).controlSize(.small)
        }
        .font(.callout)
        .padding(10)
    }

    // MARK: Connections

    private var connectionsSection: some View {
        PanelSection("Connections") {
            EmptyView()
        } content: {
            PanelCard {
                AndroidWiFiView(state: state).padding(10)
                if showsChameleon {
                    PanelDivider()
                    chameleonStatus.padding(10)
                }
            }
        }
    }

    private var showsChameleon: Bool {
        state.transportStatus != .notConnected || state.usesChameleon
    }

    /// ChameleonUltra comes second (add-android-usb-transport): an error only when the layout needs it.
    @ViewBuilder
    private var chameleonStatus: some View {
        switch state.transportStatus {
        case .notConnected:
            Label("Chameleon not connected", systemImage: "cable.connector.slash")
                .font(.callout)
                .foregroundStyle(.orange)
        case .unsupportedFirmware:
            HStack(spacing: 4) {
                Label("Chameleon firmware has no keyboard and mouse mode", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Link("How to flash", destination: Self.readmeFirmware)
            }
            .font(.caption)
        case .ready:
            Label("ChameleonUltra connected", systemImage: "dot.radiowaves.left.and.right")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Device settings

    private var addForm: some View {
        HStack(spacing: 8) {
            Picker("", selection: $newKind) {
                Text("Phone").tag(DeviceKind.phone)
                Text("Tablet").tag(DeviceKind.tablet)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            TextField("Name", text: $newName)
                .textFieldStyle(.roundedBorder)
                .onSubmit(addDevice)
            Button("Add", action: addDevice).keyboardShortcut(.defaultAction)
            Button("Cancel") { adding = false }
        }
        .font(.callout)
    }

    private func addDevice() {
        state.addDevice(kind: newKind, name: newName, hostPeerID: newHostPeerID)
        selection = state.arrangement.devices.last?.id
        adding = false
    }

    private func speedControl(_ device: PlacedDevice) -> some View {
        // Logarithmic: the slider runs over log2(speed), 1× in the middle.
        let binding = Binding<Double>(
            get: { log2(device.pointerSpeed) },
            set: { state.setPointerSpeed(pow(2, $0), of: device.id) }
        )
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Pointer speed")
                Spacer()
                Text(String(format: "%.2g×", device.pointerSpeed)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: binding, in: -2...2) {
                EmptyView()
            } minimumValueLabel: {
                Text("¼×").font(.caption2)
            } maximumValueLabel: {
                Text("4×").font(.caption2)
            }
            Text(state.isMacMouseAccelerationOn ? String(localized: "Mac mouse acceleration: on") : String(localized: "Mac mouse acceleration: off"))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Toggle("Return to the Mac through the edge", isOn: Binding(
                get: { device.isReturnThroughEdgeOn },
                set: { state.setReturnThroughEdge($0, of: device.id) }
            ))
            .help("Move the mouse on the device back towards the Mac and past the edge. The hotkey always works.")
            if let peer = device.hostPeerID, AndroidPeerRegistry.isAndroidPeer(peer) { clipboardControl(peer) }
            screenFields(device)
        }
        .font(.callout)
    }

    /// Shared clipboard status of an Android device; its on/off button is in the device row.
    @ViewBuilder
    private func clipboardControl(_ peer: UInt16) -> some View {
        let clipboard = state.clipboard
        if let text = clipboardText(clipboard.states[peer]) {
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if clipboard.isEnabled(peer) && clipboard.isMacReadDenied {
            Text("macOS does not let UniversalKM read the clipboard, so text from the Mac is not sent. Allow it in System Settings → Privacy & Security.")
                .font(.caption2)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func clipboardText(_ state: ClipboardSync.PeerState?) -> String? {
        switch state {
        case .working: String(localized: "Clipboard: shared")
        case .starting: String(localized: "Clipboard: connecting…")
        case .unavailable: String(localized: "Clipboard: needs USB debugging or Wi‑Fi on the device")
        case .failed(let reason): String(localized: "Clipboard: error — \(reason)")
        case .off, nil: nil
        }
    }

    /// Screen size of the device (portrait): points and, if known, pixels; the proportions follow it.
    private func screenFields(_ device: PlacedDevice) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Screen, points").frame(width: 96, alignment: .leading)
                SizeField(size: device.screenPoints) { state.setScreen(points: $0, pixels: device.screenPixels, of: device.id) }
            }
            HStack(spacing: 6) {
                Text("Screen, pixels").frame(width: 96, alignment: .leading)
                SizeField(size: device.screenPixels) { state.setScreen(points: device.screenPoints, pixels: $0, of: device.id) }
            }
            Text(String(format: String(localized: "Long side %.0f mm, aspect ratio %.2f:1 — drag the corner in the layout to match the size"),
                        device.effectiveLongSideMillimeters, device.aspectRatio))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                showDonate.toggle()
                if showDonate { donate.load() }
            } label: {
                Label("Support", systemImage: "heart.fill")
            }
            .foregroundStyle(.pink)
            Button("Updates") { app.checkForUpdates() }
                .help("Check for updates")
            Spacer()
            if !app.version.isEmpty {
                Text("v\(app.version)").foregroundStyle(.tertiary)
            }
            Button("Quit") { app.quit() }
        }
        .buttonStyle(.borderless)
        .font(.caption)
    }
}

/// "1280 × 800": two number fields; empty means unknown.
/// "Use as": the device is a target of the keyboard and mouse or a second monitor of the Mac (add-android-second-display
/// design D8). Turning one on turns the other off.
private struct DeviceModePicker: View {
    @ObservedObject var displays: SecondDisplays
    let peer: UInt16
    let name: String
    /// adb reaches the device now.
    let available: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Use as", selection: Binding(get: { displays.isOn(peer) },
                                                set: { displays.set($0, peer: peer, name: name) })) {
                Text("Keyboard and mouse").tag(false)
                Text("Monitor").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!available && !displays.isOn(peer))
            .help(displays.isOn(peer)
                  ? String(localized: "The device's own screen is a second display of this Mac. The keyboard and mouse are not sent to it.")
                  : String(localized: "Keyboard and mouse: the cursor passes through the edge to the device. Monitor: the device's own screen shows a second display of this Mac."))
            if let status = displays.status(peer) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(status).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if displays.screenRecordingNeeded.contains(peer), !displays.isOn(peer) {
                        Button("Open Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }
}

private struct ExternalMonitorRow: View {
    @ObservedObject var displays: SecondDisplays
    let status: AndroidDeviceStatus

    var body: some View {
        let peer = status.peerID
        HStack {
            Text("External monitor")
            Spacer()
            Toggle("External monitor", isOn: Binding(
                get: { status.isExternalMonitorOn },
                set: { displays.setExternal($0, peer: peer) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .help("Show a Mac display on the monitor plugged into this device (USB‑C hub or adapter). Stays on: the display comes back whenever the monitor is connected.")
        let note = displays.externalNote(peer)
        if let line = line(for: note) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let symbol = line.symbol { Image(systemName: symbol).foregroundStyle(line.color) }
                Text(verbatim: line.text).foregroundStyle(line.color)
                Spacer(minLength: 0)
                if note == .screenRecording {
                    Button("Open Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private struct Line {
        var text: String
        var symbol: String?
        var color: Color = .secondary
    }

    private func line(for note: ExternalMonitorNote) -> Line? {
        switch note {
        case .none:
            return nil
        case let .off(name, width, height):
            return Line(text: String(localized: "\(name) connected · \(String(width)) × \(String(height))"))
        case .noAdb:
            return Line(text: String(localized: "The device is not connected through adb."))
        case .capReached:
            return Line(text: SecondDisplays.capText, symbol: "exclamationmark.triangle", color: .orange)
        case .noMonitor:
            return Line(text: String(localized: "No monitor on the device now. Plug one in: the Mac display comes back by itself."))
        case .dexOn:
            return Line(text: String(localized: "Samsung DeX is on. Turn DeX off on the phone; the display then starts by itself."),
                        symbol: "exclamationmark.triangle", color: .orange)
        case .screenRecording:
            return Line(text: String(localized: "Screen Recording is needed to send the display."),
                        symbol: "exclamationmark.triangle", color: .orange)
        case let .starting(starting):
            switch starting {
            case .pending: return Line(text: String(localized: "Connecting…"))
            case let .phase(text): return Line(text: text)
            case .updated: return Line(text: SecondDisplays.updatedText)
            }
        case .locked:
            return Line(text: String(localized: "The phone is locked: the monitor is dark until you unlock it."), symbol: "lock.fill")
        case let .running(width, height, overUSB, reduced):
            let link = overUSB ? "USB" : String(localized: "Wi‑Fi")
            return Line(text: reduced
                        ? String(localized: "Showing a Mac display · \(String(width)) × \(String(height)) · \(link) · reduced")
                        : String(localized: "Showing a Mac display · \(String(width)) × \(String(height)) · \(link)"))
        case let .failed(text, retry):
            let reason: String
            switch text {
            case .mirror: reason = String(localized: "The monitor went back to the phone's picture.")
            case let .message(message): reason = message
            }
            let tail = retry == .automatic ? String(localized: "Tries again in 30 s.") : String(localized: "Turn the switch off and on to try again.")
            return Line(text: "\(reason) \(tail)", symbol: "exclamationmark.triangle", color: .orange)
        }
    }
}

private struct SizeField: View {
    let size: CGSize?
    let commit: (CGSize?) -> Void
    @State private var width = ""
    @State private var height = ""

    var body: some View {
        HStack(spacing: 4) {
            TextField("width", text: $width).frame(width: 64).onSubmit(save)
            Text("×").foregroundStyle(.secondary)
            TextField("height", text: $height).frame(width: 64).onSubmit(save)
        }
        .textFieldStyle(.roundedBorder)
        .onAppear(perform: load)
        .onChange(of: size) { load() }
    }

    private func load() {
        width = size.map { String(Int($0.width)) } ?? ""
        height = size.map { String(Int($0.height)) } ?? ""
    }

    private func save() {
        if let w = Double(width), let h = Double(height), w > 0, h > 0 {
            commit(CGSize(width: w, height: h))
        } else if width.isEmpty && height.isEmpty {
            commit(nil)
        }
    }
}

/// A titled group of the panel: a small header with an optional trailing control, then the content.
struct PanelSection<Trailing: View, Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                trailing
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 2)
            content
        }
    }
}

/// Rows on one rounded card, as in System Settings.
struct PanelCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor).opacity(0.6)))
    }
}

/// A row separator inset past the row icon.
struct PanelDivider: View {
    var body: some View { Divider().padding(.leading, 42) }
}
