import Foundation
import IOKit
import os
import UniversalKMCore

/// How an Android device is reached.
enum AndroidChannel: String, Sendable {
    /// AOA2 HID over the cable.
    case usb
    /// ADB over the network.
    case wifi
    /// ADB over the cable (USB debugging on, AOA unusable).
    case adbUSB
}

/// One Android device as the panel sees it.
struct AndroidDeviceStatus: Equatable, Sendable, Identifiable {
    var id: UInt16 { peerID }
    var peerID: UInt16
    var name: String
    var serial: String
    /// AOA 2 over USB right now.
    var hasUSB = false
    /// ADB over the network right now.
    var hasWiFi = false
    /// ADB over the cable right now: "Enable Wi‑Fi" is possible.
    var hasADBOverUSB = false
    /// The channel the keyboard and mouse are registered on; nil = not registered.
    var active: AndroidChannel?
    /// Saved Wi‑Fi address from `adb tcpip` (port 5555): after a phone restart a cable is needed again.
    var tcpipAddress: String?
    /// The user switched Wi‑Fi off for this device: no network transport is used or reconnected.
    var isWiFiOff = false
    /// The user switched Wi‑Fi on for this device (the panel's switch shows this, not the connection).
    var isWiFiOn = false
    /// The adb transport for the clipboard helper (add-android-clipboard-sync design D4): ADB over the
    /// cable if there is one, else Wi‑Fi; nil = no adb (AOA only). Unauthorized transports do not count.
    var adbTransport: String?
    /// The adb transport for files (add-android-file-browser design D2): over the cable first, then
    /// Wi‑Fi; nil = no adb now, no "Files…" button.
    var fileTransport: String?
    /// Wi‑Fi from `adb tcpip` is gone because the phone restarted: its address answers, but adbd no
    /// longer listens there ("Connection refused"). One time on the cable brings it back.
    var wifiNeedsCable = false
    /// The cable is in and the app is switching Wi‑Fi back on (after a restart or a lost connection).
    var isRestoringWiFi = false
    /// From `dumpsys battery` while adb reaches the device; nil without adb (AOA only).
    var battery: AndroidBattery?
    /// The first external (presentation) display the device reports now (add-android-hdmi-monitor design D3).
    var externalMonitor: ExternalMonitor?
    /// The user switched the External monitor on for this device (saved by a click only).
    var isExternalMonitorOn = false
    /// Counts the times adb came back for this device, so a stuck start can try again (design D4).
    var adbEpoch = 0

    var isAvailable: Bool { hasUSB || hasWiFi || hasADBOverUSB }
}

struct AndroidStatus: Equatable, Sendable {
    /// nil: no usable adb (Wi‑Fi off); the panel shows how to install it.
    var adbPath: String?
    var devices: [AndroidDeviceStatus] = []
    /// ADB transports that need the user: "unauthorized" (confirm on the phone), "offline".
    var adbProblems: [String] = []

    var registeredPeers: [UInt16] { devices.filter { $0.active != nil }.map(\.peerID) }
    var availablePeers: [UInt16] { devices.filter(\.isAvailable).map(\.peerID) }
    func device(_ peerID: UInt16) -> AndroidDeviceStatus? { devices.first { $0.peerID == peerID } }
}

/// HIDTransport for Android devices (add-android-usb-transport design D1–D7): AOA2 HID over USB and
/// ADB + `/system/bin/hid` over Wi‑Fi. A device is known by its serial number on both channels and
/// gets a peer ID from `AndroidPeerRegistry`. The keyboard and mouse are registered only on devices
/// bound in the arrangement (`setBoundPeers`) while sending is enabled, on the best channel:
/// USB, then Wi‑Fi, then ADB over the cable. Losing the active channel moves to another one.
final class AndroidHIDTransport: HIDTransport, @unchecked Sendable {
    private let log = Logger(subsystem: "com.universalkm.UniversalKM", category: "android")
    private let queue = DispatchQueue(label: "ukm.android", qos: .userInteractive)
    private let onStatus: @Sendable (AndroidStatus) -> Void

    // Everything below is touched only on `queue`.
    private lazy var watcher = AndroidUSBDeviceWatcher(queue: queue)
    private var adb: ADBClient?
    private var registry: AndroidPeerRegistry
    private var names: [String: String]
    private var wifiAddresses: [String: String]
    /// The user's Wi‑Fi choice per device (serial number): changed by a click, never by a lost connection.
    private var wifiChoices: AndroidWiFiChoices
    /// When adbd restarts on one phone (`tcpip`, `usb`), adb on the Mac drops every transport for a
    /// second or two, other phones too. For the panel and the file window each part of a device's
    /// status keeps its last value for `statusGrace` (rows, switches and buttons do not blink); the
    /// input link and the clipboard follow the real channels.
    private struct Seen {
        var any: TimeInterval?
        var usb: TimeInterval?
        var wifi: TimeInterval?
        var adbUSB: TimeInterval?
        var files: (serial: String, network: Bool, at: TimeInterval)?
    }
    private var seen: [String: Seen] = [:]
    /// adb transports that are not "device" ("offline", "unauthorized"), since when: shown after
    /// `problemDelay`, so the moment of a reconnect does not flash a warning.
    private var problemSince: [String: TimeInterval] = [:]
    private var graceRepublish = false
    private var bound: Set<UInt16> = []
    /// Every Android device of the arrangement, also with the keyboard and mouse off: their Wi‑Fi is
    /// reconnected and their status kept (files, clipboard), whatever `bound` is.
    private var layoutPeers: Set<UInt16> = []
    private var enabled = true
    private var started = false
    private var status = AndroidStatus()

    private struct USBDevice {
        var key: String
        var info: USBDeviceInfo
        var link: AOALink?
        var aoaVersion: Int?
    }
    private var usb: [UInt64: USBDevice] = [:]

    private struct ADBDevice {
        var device: ADBClient.Device
        var key: String?
        var asked = false
    }
    private var adbDevices: [String: ADBDevice] = [:]
    /// Network transports whose heartbeat stopped: adb may still list them as "device" for a long
    /// time, so they are disconnected and not used until adb lists them anew.
    private var deadTransports: Set<String> = []

    private enum Active {
        case usb(UInt64, AOALink)
        case adb(String, ADBLink, AndroidChannel)

        var channel: AndroidChannel {
            switch self {
            case .usb: .usb
            case .adb(_, _, let channel): channel
            }
        }
    }
    private var active: [UInt16: Active] = [:]
    /// ADB links being started, by peer.
    private var starting: [UInt16: ADBLink] = [:]
    /// Peers whose channel was lost while another one is there: they count as connected (input stays
    /// on the device, events wait in the queue) until the other channel is registered (design D7).
    private var switching: [UInt16: (channel: AndroidChannel, since: TimeInterval)] = [:]
    private static let switchTimeout: TimeInterval = 3

    private struct Sender {
        var events: [[UInt8]] = []
        var keyboard = KeyboardState()
        var mouse = MouseAccumulator()
        var busy = false
        var lastMouse: TimeInterval = 0
        var timerArmed = false
        /// Android needs a moment to create the device after an AOA registration: events before this
        /// uptime would stall.
        var notBefore: TimeInterval = 0
    }
    private var senders: [UInt16: Sender] = [:]

    private var timer: DispatchSourceTimer?
    private var connecting: Set<String> = []
    private var mdnsRunning = false
    /// Devices whose saved `tcpip` address refused the last `adb connect`: the phone is on the network,
    /// but adbd went back to USB only, which is what a restart does.
    private var tcpipRefused: Set<String> = []
    /// Devices getting `adb tcpip` right now (on the cable after a restart).
    private var tcpipRunning: Set<String> = []
    /// When the phone on the cable was last looked at for Wi‑Fi recovery (`restoreWiFiOverCable`): once
    /// a minute at most, so a phone that keeps refusing (another device took its address) does not
    /// restart adbd every few seconds.
    private var tcpipAutoAt: [String: TimeInterval] = [:]
    /// Devices switched off while `tcpip` was restarting adbd, still waiting for the cable transport to
    /// come back to run `adb usb`.
    private var pendingUSB: Set<String> = []
    /// A `startTCPIP` that came while one was running for the device: it gets the result of the running one.
    private var tcpipWaiters: [String: [@Sendable (Result<String, ADBError>) -> Void]] = [:]
    /// When `adb tcpip` last ran for a device (uptime).
    private var tcpipRanAt: [String: TimeInterval] = [:]
    /// Since when a device with Wi‑Fi on is on the cable and not on the network (design D6).
    private var cableWithoutWiFiSince: [String: TimeInterval] = [:]
    private var batteries: [String: AndroidBattery] = [:]
    /// When the battery of a device was last asked for.
    private var batteryAsked: [String: TimeInterval] = [:]
    private var monitorChoices: Set<String>
    private var monitors: [String: ExternalMonitor] = [:]
    private var monitorAsked: [String: TimeInterval] = [:]
    private var monitorInFlight: Set<String> = []
    private var adbEpochs: [String: Int] = [:]
    private var hadAdb: Set<String> = []

    private static let registryKey = "androidPeers"
    private static let namesKey = "androidNames"
    private static let wifiKey = "androidWifiAddresses"
    private static let wifiOffKey = "androidWifiOff"
    private static let wifiOnKey = "androidWifiOn"
    private static let externalMonitorKey = "androidExternalMonitorOn"
    private static let usbMouseInterval: TimeInterval = 1.0 / 250
    private static let adbMouseInterval: TimeInterval = 1.0 / 125
    private static let reconnectInterval: TimeInterval = 5
    private static let aoaSettle: TimeInterval = 0.3
    static let tcpipPort = AndroidWiFiRecovery.tcpipPort
    /// How long "Wi‑Fi on" without a cable waits for the device to show up on the network.
    private static let wifiWait: TimeInterval = 8
    private static let statusGrace: TimeInterval = 5
    private static let problemDelay: TimeInterval = 3
    private static let batteryInterval: TimeInterval = 30
    private static let monitorIntervalOn: TimeInterval = 5
    private static let monitorIntervalOff: TimeInterval = 15

    init(onStatus: @escaping @Sendable (AndroidStatus) -> Void) {
        self.onStatus = onStatus
        let defaults = UserDefaults.standard
        registry = defaults.data(forKey: Self.registryKey).flatMap { try? JSONDecoder().decode(AndroidPeerRegistry.self, from: $0) }
            ?? AndroidPeerRegistry()
        names = defaults.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:]
        wifiAddresses = defaults.dictionary(forKey: Self.wifiKey) as? [String: String] ?? [:]
        wifiChoices = AndroidWiFiChoices(storedOn: defaults.stringArray(forKey: Self.wifiOnKey),
                                         storedOff: defaults.stringArray(forKey: Self.wifiOffKey) ?? [],
                                         addressed: Set(wifiAddresses.keys))
        monitorChoices = Set(defaults.stringArray(forKey: Self.externalMonitorKey) ?? [])
        // The first start with the "on" list: write it at once, also when it is empty, so it runs once.
        if wifiChoices.migrated { saveWiFiChoices() }
    }

    private func saveWiFiChoices() {
        let defaults = UserDefaults.standard
        defaults.set(wifiChoices.on.sorted(), forKey: Self.wifiOnKey)
        defaults.set(wifiChoices.off.sorted(), forKey: Self.wifiOffKey)
    }

    // MARK: HIDTransport

    func start() {
        queue.async { [self] in
            guard !started else { return }
            started = true
            watcher.onAppear = { [weak self] id, service, info in self?.usbAppeared(id, service, info) }
            watcher.onDisappear = { [weak self] id in self?.usbDisappeared(id) }
            watcher.start()
            startADB()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.reconnectInterval, repeating: Self.reconnectInterval)
            timer.setEventHandler { [weak self] in
                self?.reconnectWiFi()
                self?.pollBatteries()
                self?.pollMonitors()
                if self?.switching.isEmpty == false { self?.reconcile() }
            }
            timer.resume()
            self.timer = timer
            publish()
        }
    }

    func setEnabled(_ enabled: Bool) {
        queue.async { [self] in
            self.enabled = enabled
            reconcile()
        }
    }

    func setBoundPeers(_ peers: Set<UInt16>) {
        queue.async { [self] in
            let android = peers.filter(AndroidPeerRegistry.isAndroidPeer)
            guard android != bound else { return }
            bound = android
            reconcile()
        }
    }

    /// The Android devices of the arrangement (see `layoutPeers`).
    func setLayoutPeers(_ peers: Set<UInt16>) {
        queue.async { [self] in
            let android = peers.filter(AndroidPeerRegistry.isAndroidPeer)
            guard android != layoutPeers else { return }
            layoutPeers = android
            reconnectWiFi()
            publish()
        }
    }

    func moveMouse(dx: Double, dy: Double, to peerID: UInt16) {
        queue.async { [self] in
            guard takesInput(peerID) else { return }
            senders[peerID, default: Sender()].mouse.addMotion(dx: dx, dy: dy)
            pump(peerID)
        }
    }

    func scroll(wheel: Double, pan: Double, to peerID: UInt16) {
        queue.async { [self] in
            guard takesInput(peerID) else { return }
            senders[peerID, default: Sender()].mouse.addScroll(wheel: wheel, pan: pan)
            pump(peerID)
        }
    }

    func setButtons(_ buttons: MouseButtons, to peerID: UInt16) {
        queue.async { [self] in
            guard takesInput(peerID) else { return }
            senders[peerID, default: Sender()].mouse.setButtons(buttons)
            pump(peerID)
        }
    }

    func key(usage: UInt8, isDown: Bool, to peerID: UInt16) {
        queue.async { [self] in
            guard takesInput(peerID) else { return }
            var sender = senders[peerID, default: Sender()]
            if sender.keyboard.apply(usage: usage, isDown: isDown) {
                sender.events.append(AndroidHIDEvent.keyboard(sender.keyboard.report))
            }
            senders[peerID] = sender
            pump(peerID)
        }
    }

    func sendNeutral(to peerID: UInt16) {
        queue.async { [self] in
            guard takesInput(peerID) else { return }
            queueNeutral(peerID)
            pump(peerID)
        }
    }

    /// Registered, or between two channels.
    private func takesInput(_ peer: UInt16) -> Bool {
        active[peer] != nil || switching[peer] != nil
    }

    func shutdown(timeout: TimeInterval) {
        queue.sync { [self] in
            timer?.cancel()
            timer = nil
            adb?.stopTracking()
            for peer in Array(active.keys) { deactivate(peer) }
            starting.values.forEach { $0.stop(timeout: 0) }
            starting = [:]
            watcher.stop()
        }
    }

    // MARK: Wi‑Fi actions from the panel

    /// `adb pair <address> <code>` ("Wireless debugging" → "Pair device with pairing code").
    func pair(address: String, code: String, completion: @escaping @Sendable (Result<Void, ADBError>) -> Void) {
        queue.async { [self] in
            guard let adb else { completion(.failure(.noADB)); return }
            adb.run(["pair", address, code], timeout: 20, on: queue) { [weak self] result in
                let text = result.output + result.error
                if result.ok && text.contains("Successfully paired") {
                    self?.log.info("paired with \(address, privacy: .public)")
                    completion(.success(()))
                    self?.reconnectWiFi()
                } else {
                    completion(.failure(.failed(text.trimmingCharacters(in: .whitespacesAndNewlines))))
                }
            }
        }
    }

    /// `adb tcpip` for a phone on the cable with USB debugging: learns its Wi‑Fi address, switches adbd
    /// to TCP and connects over the network.
    func enableWiFi(peerID: UInt16, completion: @escaping @Sendable (Result<String, ADBError>) -> Void) {
        queue.async { [self] in
            guard let key = registry.key(for: peerID) else { completion(.failure(.failed("no USB debugging connection"))); return }
            startTCPIP(key, completion: completion)
        }
    }

    /// `enableWiFi` on `queue`, by serial number.
    private func startTCPIP(_ key: String, completion: @escaping @Sendable (Result<String, ADBError>) -> Void) {
        guard let adb else { completion(.failure(.noADB)); return }
        // One chain per device: a second request waits for the running one (it re-reads the choice) and
        // gets its result.
        if tcpipRunning.contains(key) {
            tcpipWaiters[key, default: []].append(completion)
            return
        }
        guard let transport = cableTransport(key) else { completion(.failure(.failed("no USB debugging connection"))); return }
        tcpipRunning.insert(key)
        publish()
        let done: @Sendable (Result<String, ADBError>, Bool) -> Void = { [weak self] result, abortedByOff in
            guard let self else { return }
            self.tcpipRunning.remove(key)
            if case .success = result { self.tcpipRefused.remove(key) }
            let waiters = self.tcpipWaiters.removeValue(forKey: key) ?? []
            // Switched off: adbd may be listening on TCP (before this chain or from its `tcpip`), close it.
            if self.wifiChoices.isOff(key) { self.returnToUSB(key) }
            self.publish()
            if abortedByOff, self.wifiChoices.isOn(key) {
                // Off, then on again during the chain: run it again; every click waits for that result
                // (the abort is not an error of the last click).
                self.startTCPIP(key) { result in
                    completion(result)
                    waiters.forEach { $0(result) }
                }
            } else {
                completion(result)
                waiters.forEach { $0(result) }
            }
        }
        adb.run(["-s", transport, "shell", "ip", "-4", "addr", "show", "wlan0"], timeout: 5, on: queue) { [weak self] result in
            guard let self else { return }
            guard let ip = ADBClient.wlanAddress(result.output) else {
                done(.failure(.failed("the phone is not on Wi‑Fi")), false)
                return
            }
            // The user may have switched Wi‑Fi off while the phone was asked: then adbd stays as it is.
            guard self.wifiChoices.isOn(key) else {
                done(.failure(.failed("Wi‑Fi was switched off")), true)
                return
            }
            let address = "\(ip):\(Self.tcpipPort)"
            adb.run(["-s", transport, "tcpip", String(Self.tcpipPort)], timeout: 10, on: self.queue) { [weak self] result in
                guard let self else { return }
                guard result.ok else { done(.failure(.failed(result.error)), false); return }
                self.tcpipRanAt[key] = ProcessInfo.processInfo.systemUptime
                self.wifiAddresses[key] = address
                UserDefaults.standard.set(self.wifiAddresses, forKey: Self.wifiKey)
                self.log.info("tcpip on \(address, privacy: .public)")
                // adbd restarts in TCP mode: give it a moment.
                self.queue.asyncAfter(deadline: .now() + 2) { [weak self] in
                    guard let self else { return }
                    if self.wifiChoices.isOff(key) {
                        // Switched off during the restart of adbd: do not connect; `done` puts adbd back to USB.
                        done(.failure(.failed("Wi‑Fi was switched off")), true)
                        return
                    }
                    self.connect(address, key: key)
                    done(.success(address), false)
                }
            }
        }
    }

    /// `adb usb` on the cable of a device whose Wi‑Fi was switched off while adbd restarted into TCP mode.
    /// While adbd is restarting the cable transport may be missing: the step is kept in `pendingUSB`
    /// and `reconnectWiFi` runs it when the transport is back (a click on "on" cancels it).
    private func returnToUSB(_ key: String) {
        guard let adb else { return }
        guard let cable = cableTransport(key) else {
            pendingUSB.insert(key)
            return
        }
        pendingUSB.remove(key)
        log.info("Wi‑Fi is off for \(key, privacy: .public): adbd back to USB")
        adb.run(["-s", cable, "usb"], timeout: 10, on: queue) { [weak self] result in
            guard let self, !result.ok, self.wifiChoices.isOff(key) else { return }
            // Try again on the next reconnect round.
            self.log.error("adb usb for \(key, privacy: .public) failed: \(result.error, privacy: .public)")
            self.pendingUSB.insert(key)
        }
    }

    /// ADB over the cable of a device, ready for commands.
    private func cableTransport(_ key: String) -> String? {
        adbDevices.values.first { $0.key == key && !$0.device.isNetwork && $0.device.state == "device" }?.device.serial
    }

    /// The panel's Wi‑Fi switch of a device. On: over the cable with USB debugging `adb tcpip` (as
    /// `enableWiFi`), else the saved address and Wireless debugging are tried; the completion says
    /// whether the device is on Wi‑Fi. Off: network transports are disconnected and not reconnected,
    /// and adbd on a phone on the cable goes back to USB (its TCP port closes).
    func setWiFi(_ on: Bool, peerID: UInt16, completion: @escaping @Sendable (Result<Void, ADBError>) -> Void) {
        queue.async { [self] in
            guard let key = registry.key(for: peerID) else { completion(.failure(.failed("unknown device"))); return }
            // The choice is saved before any attempt: a failed attempt does not undo it.
            wifiChoices.set(on, for: key)
            saveWiFiChoices()
            if on { pendingUSB.remove(key) }
            guard let adb else { completion(.failure(.noADB)); return }
            let cable = adbDevices.values.first { $0.key == key && !$0.device.isNetwork && $0.device.state == "device" }?.device.serial
            if on {
                log.info("Wi‑Fi on for \(key, privacy: .public)")
                publish()
                if cable != nil && !candidates(key).contains(where: { $0.0 == .wifi }) {
                    enableWiFi(peerID: peerID) { result in completion(result.map { _ in () }) }
                    return
                }
                reconnectWiFi(force: [key])
                queue.asyncAfter(deadline: .now() + Self.wifiWait) { [weak self] in
                    guard let self else { return }
                    if self.candidates(key).contains(where: { $0.0 == .wifi }) {
                        completion(.success(()))
                    } else if self.tcpipRunning.contains(key) {
                        // A recovery over the cable is still working: report its result, not a guess.
                        self.tcpipWaiters[key, default: []].append { completion($0.map { _ in () }) }
                    } else {
                        completion(.failure(.failed("not found on the network")))
                    }
                }
            } else {
                tcpipRefused.remove(key)
                log.info("Wi‑Fi off for \(key, privacy: .public)")
                for entry in adbDevices.values where entry.key == key && entry.device.isNetwork {
                    adb.run(["disconnect", entry.device.serial], timeout: 5, on: queue) { _ in }
                }
                if tcpipRunning.contains(key) {
                    // The running chain closes adbd's TCP port itself when it ends (`done`).
                } else if cable != nil {
                    if wifiAddresses[key]?.hasSuffix(":\(Self.tcpipPort)") == true { returnToUSB(key) }
                } else if let ran = tcpipRanAt[key], ProcessInfo.processInfo.systemUptime - ran < 30 {
                    // `tcpip` just ran and adbd is still restarting: the cable is not there yet.
                    pendingUSB.insert(key)
                }
                reconcile()
                completion(.success(()))
            }
        }
    }

    enum ADBError: Error, Equatable, Sendable {
        case noADB
        case failed(String)
    }

    // MARK: USB

    private func usbAppeared(_ id: UInt64, _ service: io_service_t, _ info: USBDeviceInfo) {
        let key = info.serialNumber ?? AndroidPeerRegistry.usbLocationKey(info.locationID)
        if info.serialNumber == nil {
            log.info("USB device \(String(format: "%04x:%04x", info.vendorID, info.productID), privacy: .public) has no serial number: known by its port")
        }
        var device = USBDevice(key: key, info: info)
        do {
            let link = try AOALink(service: service)
            device.link = link
            device.aoaVersion = link.protocolVersion()
        } catch {
            log.error("USB \(key, privacy: .public): cannot open: \(String(describing: error), privacy: .public)")
        }
        let version = device.aoaVersion.map(String.init) ?? "none"
        let verdict = (device.aoaVersion ?? 0) >= AOAHID.minimumProtocol ? "available" : "unsupported"
        log.info("USB \(info.productName ?? "?", privacy: .public) \(key, privacy: .public) \(String(format: "%04x:%04x", info.vendorID, info.productID), privacy: .public): AOA \(version, privacy: .public), \(verdict, privacy: .public)")
        usb[id] = device
        if (device.aoaVersion ?? 0) >= AOAHID.minimumProtocol {
            _ = peerID(for: key, name: info.productName)
        }
        reconcile()
    }

    private func usbDisappeared(_ id: UInt64) {
        guard let device = usb.removeValue(forKey: id) else { return }
        log.info("USB \(device.key, privacy: .public) gone")
        for (peer, link) in active {
            if case .usb(id, _) = link { channelLost(peer) }
        }
        reconcile()
    }

    // MARK: ADB

    private func startADB() {
        guard let url = ADBClient.find() else {
            log.info("adb not found: Wi‑Fi off")
            return
        }
        let client = ADBClient(url: url)
        client.platformToolsVersion(on: queue) { [weak self] major in
            guard let self else { return }
            guard let major, major >= 30 else {
                self.log.info("adb at \(url.path, privacy: .public) is missing or too old (platform-tools \(major ?? -1)): Wi‑Fi off")
                return
            }
            self.adb = client
            self.status.adbPath = url.path
            self.log.info("adb \(url.path, privacy: .public), platform-tools \(major)")
            client.ensureServer(on: self.queue) { [weak self] in
                guard let self else { return }
                client.track(on: self.queue) { [weak self] devices in self?.adbDevicesChanged(devices) }
                self.reconnectWiFi()
            }
            self.publish()
        }
    }

    private func adbDevicesChanged(_ list: [ADBClient.Device]) {
        var next: [String: ADBDevice] = [:]
        for device in list {
            var entry = adbDevices[device.serial] ?? ADBDevice(device: device)
            if entry.device.state != device.state { entry.asked = false }
            entry.device = device
            next[device.serial] = entry
        }
        let gone = Set(adbDevices.keys).subtracting(next.keys)
        adbDevices = next
        deadTransports.subtract(gone)
        for serial in gone { log.info("ADB \(serial, privacy: .public) gone") }
        for (peer, link) in active {
            if case .adb(let serial, _, _) = link, adbDevices[serial]?.device.state != "device" { channelLost(peer) }
        }
        for (serial, entry) in adbDevices where entry.device.state == "device" && entry.key == nil && !entry.asked {
            identify(serial)
        }
        let problems = Set(adbDevices.values.filter { $0.device.state != "device" }.map { "\($0.device.serial): \($0.device.state)" })
        let now = ProcessInfo.processInfo.systemUptime
        problemSince = problemSince.filter { problems.contains($0.key) }
        for problem in problems where problemSince[problem] == nil { problemSince[problem] = now }
        reconcile()
    }

    /// Serial number and model of a new ADB transport.
    private func identify(_ serial: String) {
        guard let adb else { return }
        adbDevices[serial]?.asked = true
        adb.run(["-s", serial, "shell", "getprop ro.serialno; getprop ro.product.model"], timeout: 10, on: queue) { [weak self] result in
            guard let self, self.adbDevices[serial] != nil else { return }
            let lines = result.output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            guard result.ok, let key = lines.first, !key.isEmpty else {
                self.log.error("ADB \(serial, privacy: .public): no serial number (\(result.error, privacy: .public))")
                return
            }
            let model = lines.count > 1 ? lines[1] : nil
            self.adbDevices[serial]?.key = key
            let network = self.adbDevices[serial]?.device.isNetwork == true
            self.log.info("ADB \(serial, privacy: .public) = \(key, privacy: .public) \(model ?? "", privacy: .public) over \(network ? "Wi‑Fi" : "USB", privacy: .public)")
            if network, self.wifiChoices.isOff(key) {
                self.log.info("ADB \(serial, privacy: .public): Wi‑Fi is off for this device; disconnected")
                adb.run(["disconnect", serial], timeout: 5, on: self.queue) { _ in }
            } else if network, self.wifiChoices.seenOnWiFi(key) {
                // Found on Wi‑Fi without a choice (pairing with a code, mDNS): that is "on".
                self.saveWiFiChoices()
                self.log.info("Wi‑Fi on for \(key, privacy: .public): found on the network")
            }
            if network, serial.contains(":"), !serial.contains("._adb-tls-connect.") {
                self.wifiAddresses[key] = serial
                UserDefaults.standard.set(self.wifiAddresses, forKey: Self.wifiKey)
            }
            _ = self.peerID(for: key, name: model)
            self.reconcile()
            self.pollBatteries()
        }
    }

    /// `adb connect`. With `key`, the answer of a saved `tcpip` address is kept: "Connection refused"
    /// means the phone is there but restarted (see `tcpipRefused`).
    private func connect(_ address: String, key: String? = nil) {
        guard let adb, !connecting.contains(address) else { return }
        connecting.insert(address)
        adb.run(["connect", address], timeout: 8, on: queue) { [weak self] result in
            guard let self else { return }
            self.connecting.remove(address)
            let text = result.output + result.error
            let tcpip = key.map { self.wifiAddresses[$0] == address && address.hasSuffix(":\(Self.tcpipPort)") } ?? false
            if text.contains("connected to") {
                if let key, tcpip, self.tcpipRefused.remove(key) != nil { self.publish() }
                return
            }
            self.log.debug("adb connect \(address, privacy: .public): \(text.trimmingCharacters(in: .whitespacesAndNewlines), privacy: .public)")
            if let key, tcpip, text.localizedCaseInsensitiveContains("refused"), !self.tcpipRefused.contains(key) {
                self.log.info("\(address, privacy: .public) refuses adb: \(key, privacy: .public) restarted, Wi‑Fi needs the cable once")
                self.tcpipRefused.insert(key)
                self.publish()
            }
        }
    }

    /// Every few seconds: bound devices without a network transport are looked up by their saved
    /// `tcpip` address and among the mDNS "Wireless debugging" services of paired phones.
    private func reconnectWiFi(force: Set<String> = []) {
        guard let adb else { return }
        let onNetwork = Set(adbDevices.values.compactMap { $0.device.isNetwork && $0.device.state == "device" ? $0.key : nil })
        let wanted = Set(bound.union(layoutPeers).compactMap(registry.key(for:))).union(force)
        let missing = wanted.filter { !onNetwork.contains($0) && !wifiChoices.isOff($0) }
        let now = ProcessInfo.processInfo.systemUptime
        for key in wanted {
            if cableTransport(key) != nil, !onNetwork.contains(key) {
                if cableWithoutWiFiSince[key] == nil { cableWithoutWiFiSince[key] = now }
            } else {
                cableWithoutWiFiSince[key] = nil
            }
        }
        // Devices no longer wanted (removed from the layout) or switched off.
        for key in Array(cableWithoutWiFiSince.keys) where !wanted.contains(key) || wifiChoices.isOff(key) {
            cableWithoutWiFiSince[key] = nil
        }
        for key in pendingUSB where wifiChoices.isOff(key) && !tcpipRunning.contains(key) && cableTransport(key) != nil { returnToUSB(key) }
        pendingUSB = pendingUSB.filter { wifiChoices.isOff($0) }
        guard !missing.isEmpty else { return }
        for key in missing {
            if let address = wifiAddresses[key] { connect(address, key: key) }
            // Wi‑Fi is on, the phone is on the cable and still not on the network: bring Wi‑Fi back.
            if AndroidWiFiRecovery.shouldCheck(isOn: wifiChoices.isOn(key), hasCable: cableTransport(key) != nil,
                                               hasNetwork: onNetwork.contains(key), cableWithoutWiFiSince: cableWithoutWiFiSince[key],
                                               tcpipRunning: tcpipRunning.contains(key), lastCheck: tcpipAutoAt[key], now: now) {
                tcpipAutoAt[key] = now
                restoreWiFiOverCable(key)
            }
        }
        guard !mdnsRunning else { return }
        mdnsRunning = true
        adb.run(["mdns", "services"], timeout: 5, on: queue) { [weak self] result in
            guard let self else { return }
            self.mdnsRunning = false
            let services = ADBClient.mdnsConnectServices(result.output)
            for key in missing {
                if let address = services[key] { self.connect(address) }
            }
        }
    }

    /// Looks at the phone on the cable: if adbd already listens on TCP only `adb connect` is needed
    /// (no restart of adbd, which drops every adb transport for a second or two); else `adb tcpip`.
    private func restoreWiFiOverCable(_ key: String) {
        guard let adb, let transport = cableTransport(key) else { return }
        adb.run(["-s", transport, "shell", "getprop", "service.adb.tcp.port"], timeout: 5, on: queue) { [weak self] portResult in
            guard let self else { return }
            adb.run(["-s", transport, "shell", "ip", "-4", "addr", "show", "wlan0"], timeout: 5, on: self.queue) { [weak self] result in
                guard let self else { return }
                let ip = ADBClient.wlanAddress(result.output)
                switch AndroidWiFiRecovery.action(propertyRead: portResult.ok, tcpPort: portResult.output, hasWLANAddress: ip != nil) {
                case .nothing:
                    self.log.debug("\(key, privacy: .public) is on the cable without Wi‑Fi: no wlan0 address")
                case .connect:
                    guard let ip, self.wifiChoices.isOn(key) else { return }
                    let address = "\(ip):\(Self.tcpipPort)"
                    self.log.info("\(key, privacy: .public) is on the cable, adbd listens on \(address, privacy: .public): connect")
                    // identify saves the address once the connection works: a foreign network must not
                    // overwrite a working one.
                    self.connect(address, key: key)
                case .tcpip:
                    // The user may have switched Wi‑Fi off while the phone was asked.
                    guard self.wifiChoices.isOn(key), !self.tcpipRunning.contains(key), self.cableTransport(key) != nil else { return }
                    self.log.info("\(key, privacy: .public) is on the cable without Wi‑Fi: tcpip")
                    self.startTCPIP(key) { [weak self] result in
                        if case .failure(let error) = result {
                            self?.log.error("tcpip over the cable for \(key, privacy: .public): \(String(describing: error), privacy: .public)")
                        }
                    }
                }
            }
        }
    }

    // MARK: Battery

    /// `dumpsys battery` every `batteryInterval` on each device adb reaches (the clipboard's transport).
    private func pollBatteries() {
        guard let adb else { return }
        let now = ProcessInfo.processInfo.systemUptime
        for (key, peer) in registry.peers {
            guard let transport = Self.clipboardTransport(candidates(key), active: active[peer]) else {
                batteries[key] = nil
                continue
            }
            if let asked = batteryAsked[key], now - asked < Self.batteryInterval { continue }
            batteryAsked[key] = now
            adb.run(["-s", transport, "shell", "dumpsys", "battery"], timeout: 5, on: queue) { [weak self] result in
                guard let self, result.ok, let battery = AndroidBattery.parse(result.output) else { return }
                guard self.batteries[key] != battery else { return }
                self.batteries[key] = battery
                self.publish()
            }
        }
    }

    // MARK: External monitor (add-android-hdmi-monitor design D3, D4)

    /// The panel's External monitor switch: the choice is saved here and nowhere else.
    func setExternalMonitor(_ on: Bool, peerID: UInt16) {
        queue.async { [self] in
            guard let key = registry.key(for: peerID) else { return }
            if on { monitorChoices.insert(key) } else { monitorChoices.remove(key) }
            UserDefaults.standard.set(monitorChoices.sorted(), forKey: Self.externalMonitorKey)
            log.info("external monitor \(on ? "on" : "off", privacy: .public) for \(key, privacy: .public)")
            monitorAsked[key] = nil
            pollMonitors()
            publish()
        }
    }

    private func sessionTransport(_ key: String) -> String? {
        let channels = candidates(key)
        return channels.filter { $0.0 == .adbUSB }.map(\.1).min() ?? channels.filter { $0.0 == .wifi }.map(\.1).min()
    }

    /// The display list of each device adb reaches: every 5 s while its switch is on, every 15 s otherwise.
    private func pollMonitors() {
        guard let adb else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var changed = false
        for (key, _) in registry.peers {
            guard let transport = sessionTransport(key) else {
                hadAdb.remove(key)
                if monitors[key] != nil {
                    monitors[key] = nil
                    changed = true
                }
                continue
            }
            if !hadAdb.contains(key) {
                hadAdb.insert(key)
                adbEpochs[key, default: 0] += 1
                changed = true
            }
            let interval = monitorChoices.contains(key) ? Self.monitorIntervalOn : Self.monitorIntervalOff
            if let asked = monitorAsked[key], now - asked < interval - 0.5 { continue }
            guard !monitorInFlight.contains(key) else { continue }
            monitorAsked[key] = now
            monitorInFlight.insert(key)
            adb.run(["-s", transport, "shell", ExternalMonitors.command], timeout: 8, on: queue) { [weak self] result in
                guard let self else { return }
                self.monitorInFlight.remove(key)
                guard result.ok else { return }
                let monitor = ExternalMonitors.parse(result.output)
                guard monitor != self.monitors[key] else { return }
                if let monitor {
                    self.log.info("monitor on \(key, privacy: .public): \(monitor.name, privacy: .public) \(monitor.width)×\(monitor.height) mirror \(String(describing: monitor.showsMirror), privacy: .public)")
                } else {
                    self.log.info("no monitor on \(key, privacy: .public) now")
                }
                self.monitors[key] = monitor
                self.publish()
            }
        }
        if changed { publish() }
    }

    // MARK: Peers and status

    private func peerID(for key: String, name: String?) -> UInt16? {
        let before = registry
        guard let peer = registry.peerID(for: key) else {
            log.error("no free Android peer ID for \(key, privacy: .public)")
            return nil
        }
        if registry != before, let data = try? JSONEncoder().encode(registry) {
            UserDefaults.standard.set(data, forKey: Self.registryKey)
        }
        if let name, !name.isEmpty, names[key] == nil || (names[key] == "SAMSUNG_Android" && name != names[key]) {
            names[key] = name
            UserDefaults.standard.set(names, forKey: Self.namesKey)
        }
        return peer
    }

    /// Channels of a device right now, best first (design D1): USB, Wi‑Fi, ADB over the cable.
    private func candidates(_ key: String) -> [(AndroidChannel, String)] {
        var list: [(AndroidChannel, String)] = []
        for (id, device) in usb where device.key == key && (device.aoaVersion ?? 0) >= AOAHID.minimumProtocol {
            list.append((.usb, String(id)))
        }
        let adb = adbDevices.values.filter { $0.key == key && $0.device.state == "device" && !deadTransports.contains($0.device.serial) }
        if !wifiChoices.isOff(key) { list += adb.filter(\.device.isNetwork).map { (.wifi, $0.device.serial) } }
        list += adb.filter { !$0.device.isNetwork }.map { (.adbUSB, $0.device.serial) }
        return list
    }

    private func publish() {
        var devices: [AndroidDeviceStatus] = []
        let now = ProcessInfo.processInfo.systemUptime
        func recent(_ time: TimeInterval?) -> Bool { time.map { now - $0 < Self.statusGrace } ?? false }
        var inGrace = false
        for (key, peer) in registry.peers {
            let channels = candidates(key)
            let usb = channels.contains { $0.0 == .usb }
            let wifi = channels.contains { $0.0 == .wifi }
            let adbUSB = channels.contains { $0.0 == .adbUSB }
            // The smallest serial of a kind: adb may list one phone twice on Wi‑Fi (ip:port and mDNS), and
            // a choice that flips would make the file window read its folder again on every change.
            let cableFiles = channels.filter { $0.0 == .adbUSB }.map(\.1).min()
            let files = cableFiles ?? channels.filter { $0.0 == .wifi }.map(\.1).min()
            var last = seen[key] ?? Seen()
            if !channels.isEmpty { last.any = now }
            if usb { last.usb = now }
            if wifi { last.wifi = now }
            if adbUSB { last.adbUSB = now }
            if let files { last.files = (files, cableFiles == nil, now) }
            if wifiChoices.isOff(key) {
                last.wifi = nil
                if last.files?.network == true { last.files = nil }
            }
            seen[key] = last
            guard !channels.isEmpty || bound.contains(peer) || layoutPeers.contains(peer) || recent(last.any) else { continue }
            var device = AndroidDeviceStatus(peerID: peer, name: names[key] ?? key, serial: key)
            device.hasUSB = usb || recent(last.usb)
            device.hasWiFi = wifi || recent(last.wifi)
            device.hasADBOverUSB = adbUSB || recent(last.adbUSB)
            device.fileTransport = files ?? last.files.flatMap { recent($0.at) ? $0.serial : nil }
            if device.hasUSB != usb || device.hasWiFi != wifi || device.hasADBOverUSB != adbUSB || device.fileTransport != files {
                inGrace = true
            }
            device.active = active[peer]?.channel ?? switching[peer]?.channel
            device.adbTransport = Self.clipboardTransport(channels, active: active[peer])
            device.tcpipAddress = wifiAddresses[key].flatMap { $0.hasSuffix(":\(Self.tcpipPort)") ? $0 : nil }
            device.isWiFiOff = wifiChoices.isOff(key)
            device.isWiFiOn = wifiChoices.isOn(key)
            device.wifiNeedsCable = tcpipRefused.contains(key) && !device.hasWiFi && device.isWiFiOn && !device.hasADBOverUSB && device.tcpipAddress != nil
            device.isRestoringWiFi = tcpipRunning.contains(key)
            device.externalMonitor = sessionTransport(key) != nil ? monitors[key] : nil
            device.isExternalMonitorOn = monitorChoices.contains(key)
            device.adbEpoch = adbEpochs[key] ?? 0
            device.battery = device.adbTransport != nil || device.fileTransport != nil ? batteries[key] : nil
            if status.device(peer)?.fileTransport != device.fileTransport {
                log.info("files for \(key, privacy: .public): \(device.fileTransport ?? "none", privacy: .public)")
            }
            devices.append(device)
        }
        status.devices = devices.sorted { $0.peerID < $1.peerID }
        status.adbProblems = problemSince.filter { now - $0.value >= Self.problemDelay }.map(\.key).sorted()
        if problemSince.contains(where: { now - $0.value < Self.problemDelay }) { inGrace = true }
        onStatus(status)
        // Once the grace is over, show what is really there.
        if inGrace && !graceRepublish {
            graceRepublish = true
            queue.asyncAfter(deadline: .now() + Self.problemDelay) { [weak self] in
                self?.graceRepublish = false
                self?.publish()
            }
        }
    }

    /// USB adb first; among network transports the one the input link uses, else the first by name,
    /// so the helper does not hop between two transports of one phone.
    private static func clipboardTransport(_ channels: [(AndroidChannel, String)], active: Active?) -> String? {
        if let usb = channels.filter({ $0.0 == .adbUSB }).map(\.1).min() { return usb }
        let wifi = channels.filter { $0.0 == .wifi }.map(\.1)
        if case .adb(let serial, _, .wifi) = active, wifi.contains(serial) { return serial }
        return wifi.min()
    }

    // MARK: Choosing the channel

    private func reconcile() {
        let now = ProcessInfo.processInfo.systemUptime
        for (key, peer) in registry.peers {
            let wanted = enabled && bound.contains(peer)
            let channels = wanted ? candidates(key) : []
            var best = channels.first
            // Stay on the current link while it is as good as the best one (two Wi‑Fi transports of
            // one phone, e.g. `tcpip` and Wireless debugging, must not take turns).
            if let current = active[peer], let first = best, current.channel == first.0,
               let same = channels.first(where: { $0.0 == current.channel && isSame(current, $0.1) }) {
                best = same
            }
            if let pending = switching[peer], best == nil || now - pending.since > Self.switchTimeout {
                log.info("peer \(peer): no other channel; disconnected")
                switching[peer] = nil
                senders[peer] = nil
            }
            let current = active[peer]
            switch (current, best) {
            case (nil, nil):
                break
            case (.some, nil):
                deactivate(peer)
            case (let current, .some(let best)):
                if let current, current.channel == best.0, isSame(current, best.1) { continue }
                // A better channel (or the first one): register there, then drop the old one (design D7).
                // USB does not wait for an ADB link that is still starting.
                if let pending = starting[peer] {
                    guard best.0 == .usb else { continue }
                    pending.stop(timeout: 0)
                    starting[peer] = nil
                }
                activate(peer, best.0, best.1)
            }
        }
        publish()
    }

    private func isSame(_ active: Active, _ id: String) -> Bool {
        switch active {
        case .usb(let entry, _): String(entry) == id
        case .adb(let serial, _, _): serial == id
        }
    }

    private func activate(_ peer: UInt16, _ channel: AndroidChannel, _ id: String) {
        switch channel {
        case .usb:
            guard let entry = UInt64(id), let link = usb[entry]?.link else { return }
            do {
                try link.register()
            } catch {
                log.error("AOA register on \(id, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                usb[entry]?.aoaVersion = nil
                reconcile()
                return
            }
            switchTo(peer, .usb(entry, link))
        case .wifi, .adbUSB:
            guard let adb else { return }
            let link = ADBLink(adb: adb.url, transport: id, queue: queue)
            starting[peer] = link
            link.start(heartbeat: channel == .wifi) { [weak self, weak link] ok in
                guard let self, let link, self.starting[peer] === link else { return }
                self.starting[peer] = nil
                guard ok else {
                    self.log.error("hid over ADB \(id, privacy: .public) did not start")
                    if self.switching[peer] != nil {
                        self.switching[peer] = nil
                        self.senders[peer] = nil
                    }
                    self.publish()
                    return
                }
                link.onLost = { [weak self] in self?.adbLinkLost(peer, link) }
                // The wanted channel may have changed while hid was starting.
                guard self.enabled, self.bound.contains(peer) else { link.stop(); self.publish(); return }
                self.switchTo(peer, .adb(id, link, channel))
                self.reconcile()
            }
        }
    }

    private func switchTo(_ peer: UInt16, _ new: Active) {
        let old = active[peer]
        active[peer] = new
        log.info("peer \(peer) → \(new.channel.rawValue, privacy: .public)")
        if let old { remove(old) }
        switching[peer] = nil
        // Neutral reports first, then what was queued during the switch. The pressed-key state is kept:
        // its reports are full states, so keys held across the switch stay held and are released later.
        var sender = senders[peer, default: Sender()]
        sender.events.insert(contentsOf: AndroidHIDEvent.neutral, at: 0)
        sender.busy = false
        if case .usb = new { sender.notBefore = ProcessInfo.processInfo.systemUptime + Self.aoaSettle }
        senders[peer] = sender
        pump(peer)
        publish()
    }

    private func deactivate(_ peer: UInt16) {
        switching[peer] = nil
        guard let old = active.removeValue(forKey: peer) else { senders[peer] = nil; return }
        log.info("peer \(peer) unregistered")
        senders[peer] = nil
        remove(old)
        publish()
    }

    /// Releases everything and removes the keyboard and mouse from the device.
    private func remove(_ active: Active) {
        switch active {
        case .usb(_, let link):
            AndroidHIDEvent.neutral.forEach(link.sendBlocking)
            link.unregister()
        case .adb(_, let link, _):
            link.stop()
        }
    }

    private func channelLost(_ peer: UInt16) {
        guard let lost = active.removeValue(forKey: peer) else { return }
        log.info("peer \(peer): \(lost.channel.rawValue, privacy: .public) lost")
        if case .adb(_, let link, _) = lost { link.stop(timeout: 0) }
        senders[peer]?.busy = false
        // reconcile() picks another channel or leaves the device unregistered (input returns to the Mac).
        if let key = registry.key(for: peer), enabled, bound.contains(peer), !candidates(key).isEmpty {
            switching[peer] = (lost.channel, ProcessInfo.processInfo.systemUptime)
        } else {
            senders[peer] = nil
        }
    }

    private func adbLinkLost(_ peer: UInt16, _ link: ADBLink) {
        guard case .adb(let serial, let current, let channel) = active[peer], current === link else { return }
        if channel == .wifi, let adb {
            // The phone left the network (or adb lost it): drop the transport; reconnectWiFi() brings it back.
            deadTransports.insert(serial)
            adb.run(["disconnect", serial], timeout: 5, on: queue) { _ in }
        }
        channelLost(peer)
        reconcile()
    }

    // MARK: Sending

    private func queueNeutral(_ peer: UInt16) {
        var sender = senders[peer, default: Sender()]
        sender.keyboard.reset()
        sender.mouse.reset()
        sender.events.append(contentsOf: AndroidHIDEvent.neutral)
        senders[peer] = sender
    }

    private func pump(_ peer: UInt16) {
        guard let link = active[peer], var sender = senders[peer], !sender.busy else { return }
        let settle = sender.notBefore - ProcessInfo.processInfo.systemUptime
        if settle > 0 {
            if !sender.timerArmed {
                sender.timerArmed = true
                senders[peer] = sender
                queue.asyncAfter(deadline: .now() + settle) { [weak self] in
                    self?.senders[peer]?.timerArmed = false
                    self?.pump(peer)
                }
            }
            return
        }
        var event: [UInt8]?
        if !sender.events.isEmpty {
            event = sender.events.removeFirst()
        } else if sender.mouse.hasPendingReport {
            let interval = link.channel == .usb ? Self.usbMouseInterval : Self.adbMouseInterval
            let now = ProcessInfo.processInfo.systemUptime
            let wait = sender.lastMouse + interval - now
            if wait > 0 {
                if !sender.timerArmed {
                    sender.timerArmed = true
                    queue.asyncAfter(deadline: .now() + wait) { [weak self] in
                        self?.senders[peer]?.timerArmed = false
                        self?.pump(peer)
                    }
                }
                senders[peer] = sender
                return
            }
            if let report = sender.mouse.nextReport() {
                sender.lastMouse = now
                event = AndroidHIDEvent.mouse(report)
            }
        }
        guard let event else { senders[peer] = sender; return }
        sender.busy = true
        senders[peer] = sender
        switch link {
        case .usb(let entry, let aoa):
            aoa.send(event, on: queue) { [weak self] error in
                guard let self else { return }
                self.senders[peer]?.busy = false
                if let error {
                    self.log.error("AOA event to peer \(peer) failed: \(String(describing: error), privacy: .public)")
                    if error.isGone, case .usb(entry, _)? = self.active[peer] {
                        self.usb[entry]?.aoaVersion = nil
                        self.channelLost(peer)
                        self.reconcile()
                        return
                    }
                }
                self.pump(peer)
            }
        case .adb(_, let adbLink, _):
            adbLink.send(event) { [weak self] ok in
                guard let self else { return }
                self.senders[peer]?.busy = false
                if !ok {
                    self.adbLinkLost(peer, adbLink)
                    return
                }
                self.pump(peer)
            }
        }
    }
}
