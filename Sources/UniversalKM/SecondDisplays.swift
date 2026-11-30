import AppKit
import os
import SwiftUI
import UniversalKMCore

struct MonitorTarget: Hashable, Sendable {
    typealias Kind = DisplayKind
    var peer: UInt16
    var kind: Kind
}

@MainActor
final class SecondDisplays: ObservableObject {
    enum State: Equatable {
        case starting(String)
        case running
    }

    @Published private(set) var states: [MonitorTarget: State] = [:]
    @Published private(set) var errors: [MonitorTarget: String] = [:]
    @Published private(set) var statuses: [UInt16: AndroidDeviceStatus] = [:]
    @Published private(set) var failures: [UInt16: ExternalMonitorStart.Failure] = [:]
    @Published private(set) var failureTexts: [UInt16: ExternalMonitorNote.FailureText] = [:]
    @Published private(set) var dexBlocked: [UInt16: ExternalMonitor.Line] = [:]
    @Published private(set) var removed: [UInt16: ExternalMonitor.Line] = [:]
    @Published private(set) var locked: [UInt16: Bool] = [:]
    @Published private(set) var updated: Set<MonitorTarget> = []
    @Published private(set) var decoderEnded: Set<UInt16> = []
    @Published private(set) var capBlocked: Set<UInt16> = []
    @Published private(set) var screenRecordingNeeded: Set<UInt16> = []
    private var sessions: [MonitorTarget: SecondDisplaySession] = [:]
    private var clickStart: Set<UInt16> = []
    private var mirrorWatches: [UInt16: MirrorWatch] = [:]
    private var receiverLocks: Set<UInt16> = []
    private var receiverWaiters: [UInt16: [CheckedContinuation<Void, Never>]] = [:]
    private var restarts = UpdateRestarts()
    private var seenPolls: [UInt16: TimeInterval] = [:]
    private var timer: Timer?
    private let cameras: MotionCameras
    private let layout: AppStateManager

    init(cameras: MotionCameras, state: AppStateManager) {
        self.cameras = cameras
        self.layout = state
        state.onLayoutChange = { [weak self] in
            for session in self?.sessions.values.map({ $0 }) ?? [] { session.layoutChanged() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func isOn(_ peer: UInt16) -> Bool { sessions[MonitorTarget(peer: peer, kind: .screen)] != nil }

    func status(_ peer: UInt16) -> String? {
        let target = MonitorTarget(peer: peer, kind: .screen)
        switch states[target] {
        case let .starting(text): return text
        case .running: return String(localized: "Monitor on")
        case nil:
            let line = ExternalMonitorNote.pickerLine(capReached: capBlocked.contains(peer) && sessions.count >= SecondDisplay.maxSessions,
                                                      updated: updated.contains(target),
                                                      decoderEnded: decoderEnded.contains(peer))
            switch line {
            case .capReached: return Self.capText
            case .updated: return Self.updatedText
            case .decoderBusy: return SecondDisplaySession.text(for: .decoder, kind: .screen)
            case nil: return errors[target]
            }
        }
    }

    static var capText: String {
        String(localized: "Four Mac displays run on devices already. Turn one off to use this one.")
    }

    static var updatedText: String {
        String(localized: "The receiver on the device was updated; the display starts again.")
    }

    func set(_ on: Bool, peer: UInt16, name: String) {
        let target = MonitorTarget(peer: peer, kind: .screen)
        restarts.cancel(peer: peer, kind: .screen)
        updated.remove(target)
        if !on {
            screenRecordingNeeded.remove(peer)
            sessions[target]?.stop()
            return
        }
        guard sessions[target] == nil else { return }
        startScreen(peer: peer, name: name, byClick: true)
    }

    private func startScreen(peer: UInt16, name: String, byClick: Bool) {
        let target = MonitorTarget(peer: peer, kind: .screen)
        guard sessions[target] == nil else { return }
        guard sessions.count < SecondDisplay.maxSessions else {
            capBlocked.insert(peer)
            return
        }
        capBlocked.remove(peer)
        guard let adb = cameras.adb, let transport = cameras.transport(peer) else {
            errors[target] = String(localized: "The device is not connected through adb.")
            return
        }
        errors[target] = nil
        screenRecordingNeeded.remove(peer)
        decoderEnded.remove(peer)
        let layout = self.layout
        var host = hostCallbacks(peer: peer, kind: .screen)
        host.rect = { layout.layout(forPeer: peer)?.rect }
        host.deviceScreen = { width, height in layout.deviceReportedScreen(peer: peer, width: width, height: height) }
        let session = SecondDisplaySession(adb: adb, transport: transport, name: name, serial: UInt32(peer) + 1,
                                           kind: .screen, userClicked: byClick, host: host)
        attach(session, target: target)
        layout.setMonitor(true, peer: peer)
        session.start()
    }

    func setExternal(_ on: Bool, peer: UInt16) {
        layout.android.setExternalMonitor(on, peerID: peer)
        let target = MonitorTarget(peer: peer, kind: .external)
        restarts.cancel(peer: peer, kind: .external)
        updated.remove(target)
        if on {
            clickStart.insert(peer)
            failures[peer] = nil
            failureTexts[peer] = nil
            removed[peer] = nil
        } else {
            clickStart.remove(peer)
            failures[peer] = nil
            failureTexts[peer] = nil
            dexBlocked[peer] = nil
            sessions[target]?.stop()
        }
    }

    private func decisionInput(_ peer: UInt16) -> ExternalMonitorStart.Input? {
        guard let status = statuses[peer] else { return nil }
        let target = MonitorTarget(peer: peer, kind: .external)
        return ExternalMonitorStart.Input(
            choiceOn: status.isExternalMonitorOn, monitor: status.externalMonitor,
            adbReachable: cameras.transport(peer) != nil, adbEpoch: status.adbEpoch,
            sessionRunning: sessions[target] != nil, sessionsTotal: sessions.count, failure: failures[peer],
            dexBlockedLine: dexBlocked[peer], removedLine: removed[peer],
            screenRecordingAllowed: status.isExternalMonitorOn && status.externalMonitor != nil ? CGPreflightScreenCaptureAccess() : true,
            clicked: clickStart.contains(peer))
    }

    func decision(_ peer: UInt16) -> ExternalMonitorStart.Decision? {
        decisionInput(peer).map(ExternalMonitorStart.decide)
    }

    private func evaluate(_ peer: UInt16) {
        guard let input = decisionInput(peer) else { return }
        let decision = ExternalMonitorStart.decide(input)
        if input.choiceOn { clickStart.remove(peer) }
        if case let .start(showAlert) = decision { startExternal(peer: peer, showAlert: showAlert) }
    }

    private func startExternal(peer: UInt16, showAlert: Bool) {
        guard let status = statuses[peer], let monitor = status.externalMonitor,
              let adb = cameras.adb, let transport = cameras.transport(peer) else { return }
        let target = MonitorTarget(peer: peer, kind: .external)
        guard sessions[target] == nil else { return }
        errors[target] = nil
        failureTexts[peer] = nil
        let name = layout.arrangement.devices.first { $0.hostPeerID == peer }?.displayName ?? status.name
        let session = SecondDisplaySession(adb: adb, transport: transport, name: name, serial: UInt32(peer) + 1,
                                           kind: .external, monitor: monitor, userClicked: showAlert,
                                           host: hostCallbacks(peer: peer, kind: .external))
        attach(session, target: target)
        session.onMonitorState = { [weak self] isLocked, _, _ in self?.locked[peer] = isLocked }
        session.start()
    }

    func externalNote(_ peer: UInt16) -> ExternalMonitorNote {
        guard let status = statuses[peer] else { return .none }
        let target = MonitorTarget(peer: peer, kind: .external)
        let decision = decision(peer)
        var input = ExternalMonitorNote.Input(choiceOn: status.isExternalMonitorOn, monitor: status.externalMonitor,
                                              adbReachable: cameras.transport(peer) != nil)
        if let monitor = status.externalMonitor, dexBlocked[peer] == monitor.line { input.dexOn = true }
        if case .wait(.capReached) = decision { input.capReached = true }
        if case .wait(.screenRecording) = decision { input.screenRecordingMissing = true }
        switch states[target] {
        case let .starting(text)?:
            input.starting = updated.contains(target) ? .updated : .phase(text)
        case .running?:
            if let session = sessions[target] {
                input.running = .init(width: session.streamSize.width, height: session.streamSize.height,
                                      overUSB: session.overUSB, locked: locked[peer] ?? false)
            }
        case nil:
            if updated.contains(target) { input.starting = .updated }
            if let text = failureTexts[peer] ?? errors[target].map(ExternalMonitorNote.FailureText.message) {
                let manual = (failures[peer]?.inRow ?? 0) >= ExternalMonitorStart.maxFailuresInRow
                input.failure = (text, manual ? .manual : .automatic)
            }
        }
        return ExternalMonitorNote.make(input)
    }

    private func attach(_ session: SecondDisplaySession, target: MonitorTarget) {
        sessions[target] = session
        states[target] = .starting(String(localized: "Starting…"))
        session.onPhase = { [weak self, weak session] phase in
            guard let self, let session, self.sessions[target] === session else { return }
            switch phase {
            case let .starting(text):
                self.states[target] = .starting(text)
            case .running:
                self.states[target] = .running
                self.updated.remove(target)
                if target.kind == .external {
                    self.failures[target.peer] = nil
                    self.mirrorWatches[target.peer] = MirrorWatch(runningSince: ProcessInfo.processInfo.systemUptime)
                }
                self.applyBitrates(peer: target.peer)
                self.restartEnded(peer: target.peer, after: target)
            }
        }
        session.onResized = { [weak self, weak session] in
            guard let self, let session, self.sessions[target] === session else { return }
            self.objectWillChange.send()
            self.applyBitrates(peer: target.peer)
        }
        session.onEnd = { [weak self, weak session] end in
            guard let self, let session, self.sessions[target] === session else { return }
            self.ended(target, end)
        }
    }

    private func ended(_ target: MonitorTarget, _ end: SecondDisplaySession.End) {
        let peer = target.peer
        logger.info("display \(target.kind == .screen ? "screen" : "external", privacy: .public) ended: \(end.message ?? (end.updated ? "updated" : "stopped"), privacy: .public)")
        let reachedRunning = states[target] == .running
        sessions[target] = nil
        states[target] = nil
        if target.kind == .screen { layout.setMonitor(false, peer: peer) }
        errors[target] = end.message
        if !reachedRunning, !end.updated {
            for kind in restarts.installerEnded(peer: peer) { updated.remove(MonitorTarget(peer: peer, kind: kind)) }
        }
        if end.updated { updated.insert(target) } else { updated.remove(target) }
        switch target.kind {
        case .screen:
            if end.reason == .decoder { decoderEnded.insert(peer) }
            if end.needsScreenRecording { screenRecordingNeeded.insert(peer) }
        case .external:
            externalEnded(peer, end)
        }
        applyBitrates(peer: peer)
    }

    private func externalEnded(_ peer: UInt16, _ end: SecondDisplaySession.End) {
        locked[peer] = nil
        mirrorWatches[peer] = nil
        guard !end.byUser, !end.updated else { return }
        let line = statuses[peer]?.externalMonitor?.line
        if end.needsScreenRecording { return }
        switch end.reason {
        case .displayRemoved?:
            removed[peer] = line
            errors[MonitorTarget(peer: peer, kind: .external)] = nil
            return
        case .dexOn?:
            dexBlocked[peer] = line
            return
        default:
            break
        }
        let previous = failures[peer]?.inRow ?? 0
        failures[peer] = ExternalMonitorStart.Failure(at: Date(), inRow: previous + 1, line: line,
                                                      adbEpoch: statuses[peer]?.adbEpoch ?? 0)
        failureTexts[peer] = end.mirror ? .mirror : end.message.map(ExternalMonitorNote.FailureText.message)
    }

    private func hostCallbacks(peer: UInt16, kind: MonitorTarget.Kind) -> SecondDisplaySession.Host {
        var host = SecondDisplaySession.Host()
        host.acquireReceiver = { [weak self] in await self?.acquireReceiver(peer) }
        host.releaseReceiver = { [weak self] in self?.releaseReceiver(peer) }
        host.endOtherForUpdate = { [weak self] in await self?.endOtherForUpdate(peer: peer, installing: kind) }
        return host
    }

    private func acquireReceiver(_ peer: UInt16) async {
        guard receiverLocks.contains(peer) else {
            receiverLocks.insert(peer)
            return
        }
        await withCheckedContinuation { receiverWaiters[peer, default: []].append($0) }
    }

    private func releaseReceiver(_ peer: UInt16) {
        if var waiters = receiverWaiters[peer], !waiters.isEmpty {
            let next = waiters.removeFirst()
            receiverWaiters[peer] = waiters
            next.resume()
        } else {
            receiverLocks.remove(peer)
        }
    }

    private func endOtherForUpdate(peer: UInt16, installing: MonitorTarget.Kind) async {
        let otherKind: MonitorTarget.Kind = installing == .screen ? .external : .screen
        let other = MonitorTarget(peer: peer, kind: otherKind)
        guard let session = sessions[other] else { return }
        let name = layout.arrangement.devices.first { $0.hostPeerID == peer }?.displayName ?? statuses[peer]?.name ?? ""
        restarts.mark(peer: peer, name: name, kind: otherKind)
        session.endForUpdate()
        for _ in 0..<40 where sessions[other] != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    private func restartEnded(peer: UInt16, after target: MonitorTarget) {
        guard let entry = restarts.reachedRunning(peer: peer, kind: target.kind) else { return }
        if entry.kinds.contains(.screen), target.kind != .screen {
            startScreen(peer: peer, name: entry.name, byClick: false)
        }
    }

    private func applyBitrates(peer: UInt16) {
        let running = [MonitorTarget.Kind.screen, .external].compactMap { kind -> SecondDisplaySession? in
            guard let session = sessions[MonitorTarget(peer: peer, kind: kind)], states[MonitorTarget(peer: peer, kind: kind)] == .running,
                  session.pixels > 0 else { return nil }
            return session
        }
        guard !running.isEmpty else { return }
        let rates = SecondDisplay.bitrates(running.map { (overUSB: $0.overUSB, pixels: $0.pixels) })
        for (session, rate) in zip(running, rates) { session.setBitrate(rate) }
        if running.count > 1 {
            logger.info("display: bitrates \(rates.map { String(format: "%.1f", Double($0) / 1e6) }.joined(separator: " + "), privacy: .public) Mbit/s")
        }
    }

    private let logger = Logger(subsystem: "com.universalkm.UniversalKM", category: "display")

    func update(_ status: AndroidStatus) {
        statuses = Dictionary(uniqueKeysWithValues: status.devices.map { ($0.peerID, $0) })
        for (peer, device) in statuses {
            let reachable = cameras.transport(peer) != nil
            let previous = seenPolls[peer] ?? 0
            removed[peer] = ExternalMonitorStart.retained(removed[peer], monitor: device.externalMonitor, adbReachable: reachable,
                                                          polledAt: device.monitorPolledAt, previousPolledAt: previous)
            dexBlocked[peer] = ExternalMonitorStart.retained(dexBlocked[peer], monitor: device.externalMonitor, adbReachable: reachable,
                                                             polledAt: device.monitorPolledAt, previousPolledAt: previous)
            if reachable { seenPolls[peer] = max(previous, device.monitorPolledAt) }
            checkMirror(peer)
            evaluate(peer)
        }
    }

    private func tick() {
        for peer in statuses.keys { evaluate(peer) }
    }

    private func checkMirror(_ peer: UInt16) {
        let target = MonitorTarget(peer: peer, kind: .external)
        guard states[target] == .running, var watch = mirrorWatches[peer], let status = statuses[peer] else { return }
        let end = watch.observe(pollStartedAt: status.monitorPolledAt, showsMirror: status.externalMonitor?.showsMirror,
                                locked: locked[peer] ?? false)
        mirrorWatches[peer] = watch
        if end { sessions[target]?.endForMirror() }
    }

    func stopAll() {
        timer?.invalidate()
        let active = Array(sessions.values)
        let commands = active.flatMap { $0.beginTerminate() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        for session in active { session.endTerminate() }
        guard let adb = cameras.adb, !commands.isEmpty else { return }
        let group = DispatchGroup()
        for command in commands {
            group.enter()
            adb.run(command, timeout: 1.0, on: .global()) { _ in group.leave() }
        }
        _ = group.wait(timeout: .now() + 1.1)
    }
}
