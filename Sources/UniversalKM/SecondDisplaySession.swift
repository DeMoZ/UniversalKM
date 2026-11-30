import AppKit
import CoreMedia
import Network
import os
import UniversalKMCore
import UniversalKMDisplay

/// One Android device used as a second monitor (openspec/changes/add-android-second-display, design D7): checks
/// the right to record the screen, puts the receiver app on the device and starts it, connects through
/// `adb forward`, makes the virtual display, then captures, encodes and sends it until stopped or lost.
@MainActor
final class SecondDisplaySession {
    enum Phase: Equatable {
        case starting(String)
        case running
    }

    struct Failure: Error {
        let message: String
        var needsScreenRecording = false
        var reason: SecondDisplay.EndReason?
        var mirror = false
        var updated = false
    }

    struct End {
        var message: String?
        var needsScreenRecording = false
        var reason: SecondDisplay.EndReason?
        var mirror = false
        var updated = false
        var byUser: Bool { message == nil && !updated }
    }

    var onPhase: ((Phase) -> Void)?
    var onEnd: ((End) -> Void)?
    var onMonitorState: ((_ locked: Bool, _ dexOn: Bool, _ name: String) -> Void)?
    var onResized: (() -> Void)?

    private let adb: ADBClient
    private let transport: String
    private let name: String
    private let serial: UInt32
    let kind: MonitorTarget.Kind
    private let monitor: ExternalMonitor?
    private(set) var streamSize = (width: 0, height: 0)
    private var bitrateOverride: Int?
    private var port: Int?
    private var connection: NWConnection?
    private var attempt: NWConnection?
    private var parser = SecondDisplay.Parser()
    private let link = DisplayLink()
    private var display: UKMVirtualDisplay?
    private var capture: DisplayCapture?
    private var encoder: DisplayEncoder?
    private var idleTimer: Timer?
    private var stopped = false
    private var startedOnDevice = false
    private var gotMonitorState = false
    private var lastReceived: TimeInterval = 0
    private var watchdog: Timer?
    private var silence = SecondDisplay.ReceiverWatchdog()
    private var connectionLost = false
    private let userClicked: Bool

    private struct Cancelled: Error {}
    /// Pixels of the picture and size in points of the display now (design D9).
    private var currentSize = (width: 0, height: 0)
    private var currentLogical = (width: 0, height: 0)
    /// The device's screen in pixels in its current orientation.
    private var deviceSize = (width: 0, height: 0)
    private var reconfiguring = false
    private var retargetAgain = false
    private let host: Host
    /// Touches of the device as the mouse on the display (design D6).
    private let injector = DisplayTouchInjector()
    private var gesture = SecondDisplay.Gesture(displayWidth: 1, displayHeight: 1)
    private var task: Task<Void, Never>?
    private let log = Logger(subsystem: "com.universalkm.UniversalKM", category: "display")

    /// What the session needs from the layout (design D9, D10): where the device's rectangle is, and a way to tell
    /// the layout the device's screen.
    struct Host {
        var rect: @MainActor () -> CGRect? = { nil }
        var deviceScreen: @MainActor (_ width: Int, _ height: Int) -> Void = { _, _ in }
        var acquireReceiver: @MainActor () async -> Void = {}
        var releaseReceiver: @MainActor () -> Void = {}
        var endOtherForUpdate: @MainActor () async -> Void = {}
    }

    init(adb: ADBClient, transport: String, name: String, serial: UInt32, kind: MonitorTarget.Kind = .screen,
         monitor: ExternalMonitor? = nil, userClicked: Bool = false, host: Host) {
        self.host = host
        self.userClicked = userClicked
        self.adb = adb
        self.transport = transport
        self.name = name
        self.serial = serial
        self.kind = kind
        self.monitor = monitor
    }

    var overUSB: Bool { !overWiFi }
    var pixels: Int { currentSize.width * currentSize.height }

    func setBitrate(_ bitrate: Int) {
        bitrateOverride = bitrate
        encoder?.setBitrate(bitrate)
    }

    func endForUpdate() {
        finish(Failure(message: "", updated: true))
    }

    func endForMirror() {
        finish(Failure(message: String(localized: "The monitor went back to the phone's picture."), mirror: true))
    }

    /// A Wi‑Fi transport is an address ("192.168.1.5:5555") or an mDNS name; USB is the serial number.
    private var overWiFi: Bool { transport.contains(":") || transport.contains("_adb-tls") }

    func start() {
        task = Task { [self] in
            do {
                try await run()
            } catch {
                finish(error)
            }
        }
    }

    private func checkpoint() throws {
        if stopped { throw Cancelled() }
    }

    /// The user turned the monitor off.
    func stop() {
        finish(nil)
    }

    // MARK: Starting

    private func phase(_ text: String) {
        guard !stopped else { return }
        onPhase?(.starting(text))
    }

    private func run() async throws {
        // 1. The right to record the screen.
        guard CGPreflightScreenCaptureAccess() else {
            if userClicked { _ = CGRequestScreenCaptureAccess() }
            throw Failure(message: String(localized: "Screen Recording is needed to send the display to the device."),
                          needsScreenRecording: true)
        }
        // 2. The receiver on the device.
        phase(String(localized: "Preparing the device…"))
        try await ensureReceiver()
        try checkpoint()
        // 3. Start it and connect.
        let started: ADBClient.Result
        switch kind {
        case .screen:
            startedOnDevice = true
            started = await adbRun(["-s", transport, "shell", "am", "start", "-n", SecondDisplay.activity])
        case .external:
            guard let monitor else { throw Failure(message: Self.text(for: .noDisplay, kind: kind)) }
            _ = await adbRun(["-s", transport, "shell", "pm", "grant", SecondDisplay.packageName,
                              "android.permission.POST_NOTIFICATIONS"])
            try checkpoint()
            startedOnDevice = true
            let quoted = "'" + monitor.name.replacingOccurrences(of: "'", with: "") + "'"
            started = await adbRun(["-s", transport, "shell", "am", "start-foreground-service", "-n",
                                    SecondDisplay.monitorService, "--ei", "width", String(monitor.width), "--ei", "height",
                                    String(monitor.height), "--es", "name", quoted])
        }
        try checkpoint()
        guard started.ok, !started.output.contains("Error") else {
            throw Failure(message: String(localized: "The receiver did not start on the device. Unlock it and try again."))
        }
        phase(String(localized: "Connecting…"))
        await removeStaleForwards()
        try checkpoint()
        let forward = await adbRun(["-s", transport, "forward", "tcp:0", socketAddress])
        guard forward.ok, let port = Int(forward.output.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            try checkpoint()
            throw Failure(message: forward.error.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        self.port = port
        try checkpoint()
        let hello = try await handshake(port: port)
        try checkpoint()
        guard hello.version == SecondDisplay.protocolVersion else {
            throw Failure(message: String(localized: "The receiver on the device is not compatible. Try again to update it."))
        }
        for message in hello.rest { handle(message) }
        try checkpoint()
        guard hello.hardwareH264 else {
            throw Failure(message: String(localized: "This device has no hardware H.264 decoder, it cannot be a monitor."))
        }
        if kind == .external {
            for _ in 0..<30 where !gotMonitorState && !stopped { try await Task.sleep(nanoseconds: 100_000_000) }
            try checkpoint()
            guard gotMonitorState else {
                throw Failure(message: String(localized: "The receiver on the device does not answer."))
            }
        }
        // 4. The virtual display, its capture and the encoder.
        phase(String(localized: "Creating the display…"))
        deviceSize = (hello.width, hello.height)
        if kind == .screen { host.deviceScreen(hello.width, hello.height) }
        let size = SecondDisplay.displaySize(forDevice: hello.width, hello.height)
        let logical = logicalSize(pixels: size)
        let displayName = kind == .screen ? "UniversalKM · \(name)" : "UniversalKM · \(name) · HDMI"
        guard let virtual = UKMVirtualDisplay(name: displayName, width: UInt32(logical.width), height: UInt32(logical.height),
                                              serial: serial, productID: kind == .screen ? 0x4B44 : 0x4844) else {
            throw Failure(message: String(localized: "macOS did not create the virtual display."))
        }
        display = virtual
        currentLogical = logical
        place()
        try await startPipeline(virtual, size: size)
        try checkpoint()
        log.info("display: \(self.name, privacy: .public) \(logical.width)x\(logical.height) pt, \(size.width)x\(size.height) px on \(self.transport, privacy: .public)")
        startWatchdog()
        onPhase?(.running)
    }

    private func startWatchdog() {
        watchdog = Timer.scheduledTimer(withTimeInterval: SecondDisplay.watchdogInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.stopped else { return }
                if self.silence.tick(lastReceived: self.lastReceived, now: ProcessInfo.processInfo.systemUptime) {
                    self.connectionLost = true
                    self.finish(Failure(message: String(localized: "The connection to the device was lost.")))
                }
            }
        }
    }

    // MARK: Capture and encoder (restarted when the device turns)

    /// Encoder, capture of the virtual display and the idle repeat, for one display size.
    private func startPipeline(_ virtual: UKMVirtualDisplay, size: (width: Int, height: Int)) async throws {
        let encoder = try makeEncoder(width: size.width, height: size.height)
        self.encoder = encoder
        currentSize = size
        streamSize = size
        gesture = SecondDisplay.Gesture(displayWidth: size.width, displayHeight: size.height)
        let capture = DisplayCapture(displayID: virtual.displayID, width: size.width, height: size.height,
                                     onFrame: { [weak encoder] buffer, pts in encoder?.encode(buffer, pts: pts) },
                                     onStop: { [weak self] error in
                                         Task { @MainActor in
                                             self?.finish(Failure(message: String(localized: "Screen capture stopped: \(error.localizedDescription)")))
                                         }
                                     })
        self.capture = capture
        do {
            try await capture.start()
        } catch {
            throw Failure(message: String(localized: "Screen capture did not start: \(error.localizedDescription)"),
                          needsScreenRecording: !CGPreflightScreenCaptureAccess())
        }
        if stopped {
            await capture.stop()
            throw Cancelled()
        }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak encoder] _ in
            encoder?.repeatIfIdle()
        }
    }

    private func stopPipeline() async {
        idleTimer?.invalidate()
        idleTimer = nil
        encoder?.invalidate()
        encoder = nil
        let capture = self.capture
        self.capture = nil
        await capture?.stop()
    }

    /// Size of the display in points: its pixels, 1:1 with the device's screen (design D9). The layout decides only
    /// where the display stands and which way it is turned.
    private func logicalSize(pixels: (width: Int, height: Int)) -> (width: Int, height: Int) {
        pixels
    }

    /// Puts the display where the device's rectangle is in the layout (design D9). The system may take a moment
    /// to accept a new display, so the placement is repeated once.
    private func place() {
        placeNow()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            self?.placeNow()
        }
    }

    private func placeNow() {
        guard !stopped, let virtual = display, let rect = host.rect() else { return }
        let x = Int32(rect.minX.rounded()), y = Int32(rect.minY.rounded())
        let now = CGDisplayBounds(virtual.displayID).origin
        guard Int32(now.x) != x || Int32(now.y) != y else { return }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return }
        CGConfigureDisplayOrigin(config, virtual.displayID, x, y)
        CGCompleteDisplayConfiguration(config, .forSession)
    }

    /// The device turned (D10).
    private func rotated(toDeviceWidth width: Int, _ height: Int) {
        guard width > 0, height > 0, width != deviceSize.width || height != deviceSize.height else { return }
        deviceSize = (width, height)
        if kind == .screen { host.deviceScreen(width, height) }
        retarget()
    }

    /// The layout changed (a move, a resize, a turn): the display follows (design D9).
    func layoutChanged() {
        guard display != nil, !stopped else { return }
        retarget()
    }

    /// Brings the display to the layout: another size restarts the capture and the encoder with a new mode, the
    /// display and its windows stay; a new place only moves it.
    private func retarget() {
        let pixels = SecondDisplay.displaySize(forDevice: deviceSize.width, deviceSize.height)
        let logical = logicalSize(pixels: pixels)
        guard pixels.width > 0, display != nil else { return }
        if reconfiguring {
            retargetAgain = true
            return
        }
        guard pixels.width != currentSize.width || pixels.height != currentSize.height
                || logical.width != currentLogical.width || logical.height != currentLogical.height else {
            place()
            return
        }
        reconfiguring = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.stopPipeline()
            if !self.stopped, let virtual = self.display {
                if virtual.setWidth(UInt32(logical.width), height: UInt32(logical.height)) {
                    self.currentLogical = logical
                    self.place()
                    do {
                        try await self.startPipeline(virtual, size: pixels)
                        self.onResized?()
                        self.log.info("display: now \(logical.width)x\(logical.height) pt, \(pixels.width)x\(pixels.height) px")
                    } catch {
                        self.finish(error)
                    }
                } else {
                    self.finish(Failure(message: String(localized: "macOS did not create the virtual display.")))
                }
            }
            if self.stopped { await self.stopPipeline() }
            self.reconfiguring = false
            if self.retargetAgain {
                self.retargetAgain = false
                self.retarget()
            }
        }
    }

    private func makeEncoder(width: Int, height: Int) throws -> DisplayEncoder {
        let link = self.link
        final class Box: @unchecked Sendable { weak var encoder: DisplayEncoder? }
        let box = Box()
        let log = self.log
        let meter = LatencyMeter { average, worst, fps in
            log.info("display: capture to socket \(average, format: .fixed(precision: 1)) ms (worst \(worst, format: .fixed(precision: 1))), \(fps) frames/s")
        }
        let encoder = try DisplayEncoder(
            width: width, height: height,
            bitrate: bitrateOverride ?? SecondDisplay.bitrate(overUSB: !overWiFi, pixels: width * height),
            onConfig: { w, h, sets in link.send(.config(width: w, height: h, parameterSets: sets)) },
            onFrame: { pts, key, data in
                meter.record(ptsUs: pts)
                if !link.sendFrame(ptsUs: pts, key: key, data: data) { box.encoder?.forceKeyFrame() }
            })
        box.encoder = encoder
        return encoder
    }

    // MARK: Receiver app

    /// The APK and its versionCode shipped in the app (scripts/build-display-apk.sh).
    private static var bundled: (apk: URL, version: Int)? {
        let inApp = Bundle.main.url(forResource: "ukm-display", withExtension: "apk") != nil
        let resources = inApp ? Bundle.main.resourceURL
            : URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources")
        guard let resources else { return nil }
        let apk = resources.appendingPathComponent("ukm-display.apk")
        let text = try? String(contentsOf: resources.appendingPathComponent("ukm-display.version"), encoding: .utf8)
        guard FileManager.default.fileExists(atPath: apk.path),
              let version = Int(text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") else { return nil }
        return (apk, version)
    }

    /// versionCode of the installed receiver from `dumpsys package` output; nil when not installed.
    static func installedVersion(_ output: String) -> Int? {
        guard let r = output.range(of: "versionCode=") else { return nil }
        return Int(output[r.upperBound...].prefix { $0.isNumber })
    }

    private var socketAddress: String { kind == .screen ? SecondDisplay.socket : SecondDisplay.monitorSocket }

    private func ensureReceiver() async throws {
        guard let bundled = Self.bundled else {
            throw Failure(message: String(localized: "The receiver app is missing from UniversalKM."))
        }
        await host.acquireReceiver()
        defer { host.releaseReceiver() }
        try checkpoint()
        let check = await adbRun(["-s", transport, "shell", "dumpsys package \(SecondDisplay.packageName) | grep versionCode"])
        if let installed = Self.installedVersion(check.output), installed >= bundled.version { return }
        await host.endOtherForUpdate()
        try checkpoint()
        phase(String(localized: "Installing the receiver on the device…"))
        _ = await adbRun(["-s", transport, "shell", "am", "force-stop", SecondDisplay.packageName])
        let result = await adbRun(["-s", transport, "install", "-r", bundled.apk.path], timeout: 180)
        try checkpoint()
        let text = result.output + result.error
        guard result.ok, text.contains("Success") else {
            let line = text.split(whereSeparator: \.isNewline).last { $0.contains("Failure") || $0.contains("error") }
            throw Failure(message: String(localized: "The install on the device failed: \(line.map(String.init) ?? text)"))
        }
    }

    /// Forwards left by an earlier run that was cut short (the app was quit or killed before it could clean up).
    private func removeStaleForwards() async {
        let list = await adbRun(["-s", transport, "forward", "--list"])
        for line in list.output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ")
            guard parts.count == 3, parts[0] == Substring(transport), parts[2] == Substring(socketAddress) else { continue }
            _ = await adbRun(["-s", transport, "forward", "--remove", String(parts[1])])
        }
    }

    private func adbRun(_ arguments: [String], timeout: TimeInterval = 15) async -> ADBClient.Result {
        await withCheckedContinuation { continuation in
            adb.run(arguments, timeout: timeout, on: .main) { continuation.resume(returning: $0) }
        }
    }

    // MARK: Connection

    private struct Hello {
        var version: UInt16
        var width: Int
        var height: Int
        var hardwareH264: Bool
        var rest: [SecondDisplay.Message] = []
    }

    /// Reads the first message of one connection attempt; `nil` when the connection closed first.
    private final class HelloWaiter: @unchecked Sendable {
        private var continuation: CheckedContinuation<Hello?, Never>?
        private var parser = SecondDisplay.Parser()

        init(_ c: CheckedContinuation<Hello?, Never>) { continuation = c }

        func finish(_ hello: Hello?) {
            continuation?.resume(returning: hello)
            continuation = nil
        }

        func receive(_ c: NWConnection) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [self] data, _, done, error in
                if let data, !data.isEmpty {
                    do {
                        let messages = try parser.append(data)
                        for (index, message) in messages.enumerated() {
                            guard case let .hello(version, width, height, hw) = message else { continue }
                            return finish(Hello(version: version, width: width, height: height, hardwareH264: hw,
                                                rest: Array(messages[(index + 1)...])))
                        }
                    } catch {
                        return finish(nil)
                    }
                }
                if done || error != nil { finish(nil) } else { receive(c) }
            }
        }
    }

    /// Until the receiver listens, adb accepts the connection and closes it at once: try again every 0.3 s.
    private func handshake(port: Int) async throws -> Hello {
        guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw Failure(message: String(localized: "The connection to the device was lost."))
        }
        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline, !stopped {
            let c = NWConnection(host: "127.0.0.1", port: endpointPort, using: .tcp)
            let hello: Hello? = await withCheckedContinuation { continuation in
                let waiter = HelloWaiter(continuation)
                c.stateUpdateHandler = { state in
                    switch state {
                    case .ready: waiter.receive(c)
                    case .failed, .cancelled, .waiting: waiter.finish(nil)
                    default: break
                    }
                }
                attempt = c
                let remaining = max(0.5, deadline.timeIntervalSinceNow)
                DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
                    MainActor.assumeIsolated {
                        if self?.attempt === c { c.cancel() }
                    }
                }
                c.start(queue: .main)
            }
            attempt = nil
            if let hello {
                if stopped {
                    c.cancel()
                    throw Cancelled()
                }
                connection = c
                lastReceived = ProcessInfo.processInfo.systemUptime
                parser = SecondDisplay.Parser()
                link.attach(c)
                c.stateUpdateHandler = { [weak self] state in
                    if case .failed = state {
                        MainActor.assumeIsolated {
                            self?.connectionLost = true
                            self?.finish(Failure(message: String(localized: "The connection to the device was lost.")))
                        }
                    }
                }
                receiveLoop(c)
                return hello
            }
            c.cancel()
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        throw Failure(message: String(localized: "The receiver on the device does not answer."))
    }

    private func receiveLoop(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, self.connection === c, !self.stopped else { return }
                if let data, !data.isEmpty {
                    self.lastReceived = ProcessInfo.processInfo.systemUptime
                    do {
                        for message in try self.parser.append(data) { self.handle(message) }
                    } catch {
                        self.finish(Failure(message: String(localized: "The device sent data the Mac cannot read.")))
                        return
                    }
                }
                if done || error != nil {
                    self.connectionLost = true
                    self.finish(Failure(message: String(localized: "The device closed the monitor.")))
                } else {
                    self.receiveLoop(c)
                }
            }
        }
    }

    private func handle(_ message: SecondDisplay.Message) {
        switch message {
        case .keyFrameRequest:
            encoder?.forceKeyFrame()
        case let .stats(decodeUs, presentUs):
            guard decodeUs > 0 || presentUs > 0 else { break }
            log.info("display: device decode \(decodeUs) µs, present \(presentUs) µs")
        case let .rotated(width, height):
            rotated(toDeviceWidth: width, height)
        case let .monitorState(locked, dexOn, name):
            gotMonitorState = true
            onMonitorState?(locked, dexOn, name)
        case let .ended(reason):
            finish(Failure(message: Self.text(for: reason, kind: kind), reason: reason))
        case let .touch(touch):
            guard kind == .screen, let virtual = display else { return }
            injector.inject(gesture.feed(touch), origin: CGDisplayBounds(virtual.displayID).origin)
        default:
            break
        }
    }

    static func text(for reason: SecondDisplay.EndReason, kind: MonitorTarget.Kind) -> String {
        switch reason {
        case .displayRemoved: return String(localized: "The monitor was unplugged from the device.")
        case .dexOn: return String(localized: "Samsung DeX is on. Turn DeX off on the device.")
        case .noDisplay: return String(localized: "The device sees no monitor now.")
        case .decoder:
            return kind == .screen
                ? String(localized: "The device cannot decode another picture now. Turn its external monitor off to use the screen.")
                : String(localized: "The device cannot decode this picture.")
        case .surfaceLost: return String(localized: "The device could not keep the picture on the monitor.")
        case .other: return String(localized: "The device ended the display.")
        }
    }

    // MARK: Ending

    private func finish(_ error: Error?) {
        guard !stopped else { return }
        stopped = true
        injector.finish()
        task?.cancel()
        idleTimer?.invalidate()
        idleTimer = nil
        watchdog?.invalidate()
        watchdog = nil
        attempt?.cancel()
        let stopSent = connection != nil && !connectionLost
        if stopSent { link.send(.stop) }
        link.attach(nil)
        let closing = connection
        connection = nil
        encoder?.invalidate()
        encoder = nil
        let capture = self.capture
        self.capture = nil
        let virtual = display
        display = nil
        let failure = error as? Failure
        let message = error.map { failure?.message ?? $0.localizedDescription }
        var end = SecondDisplaySession.End(message: message, needsScreenRecording: failure?.needsScreenRecording ?? false,
                                           reason: failure?.reason, mirror: failure?.mirror ?? false,
                                           updated: failure?.updated ?? false)
        if end.updated { end.message = nil }
        Task { @MainActor [self] in
            // The display goes after its capture has stopped.
            await capture?.stop()
            virtual?.invalidate()
            if stopSent { try? await Task.sleep(nanoseconds: 150_000_000) }
            closing?.cancel()
            onEnd?(end)
            await task?.value
            await releaseDevice(stopSent: stopSent)
        }
    }

    private func releaseDevice(stopSent: Bool) async {
        let port = self.port
        self.port = nil
        let started = startedOnDevice
        startedOnDevice = false
        if let port { _ = await adbRun(["-s", transport, "forward", "--remove", "tcp:\(port)"]) }
        guard started else { return }
        switch kind {
        case .external:
            _ = await adbRun(["-s", transport, "shell", "am", "stopservice", "-n", SecondDisplay.monitorService])
        case .screen:
            guard !stopSent else { return }
            let list = await adbRun(["-s", transport, "shell", "dumpsys activity activities | grep DisplayActivity"])
            if list.ok, list.output.contains("DisplayActivity") {
                _ = await adbRun(["-s", transport, "shell", "am", "start", "-n", SecondDisplay.activity, "--ez", "stop", "true"])
            }
        }
    }

    func beginTerminate() -> [[String]] {
        guard !stopped else { return [] }
        stopped = true
        injector.finish()
        task?.cancel()
        idleTimer?.invalidate()
        watchdog?.invalidate()
        attempt?.cancel()
        encoder?.invalidate()
        let stopSent = connection != nil && !connectionLost
        if stopSent { link.send(.stop) }
        var commands: [[String]] = []
        if let port { commands.append(["-s", transport, "forward", "--remove", "tcp:\(port)"]) }
        if startedOnDevice {
            if kind == .external {
                commands.append(["-s", transport, "shell", "am", "stopservice", "-n", SecondDisplay.monitorService])
            } else if !stopSent {
                commands.append(["-s", transport, "shell", "am", "start", "-n", SecondDisplay.activity, "--ez", "stop", "true"])
            }
        }
        return commands
    }

    func endTerminate() {
        link.attach(nil)
        connection?.cancel()
        connection = nil
    }
}
