import Foundation

public enum DisplayKind: Hashable, Sendable {
    case screen, external
}

public struct ExternalMonitor: Equatable, Sendable {
    public struct Mode: Equatable, Sendable {
        public var id: Int
        public var width: Int
        public var height: Int
        public var refreshHz: Double
    }

    public struct Line: Equatable, Sendable {
        public var displayId: Int
        public var name: String
        public var width: Int
        public var height: Int
    }

    public var displayId: Int
    public var name: String
    public var width: Int
    public var height: Int
    public var refreshHz: Double
    public var modes: [Mode]
    public var showsMirror: Bool?

    public var line: Line { Line(displayId: displayId, name: name, width: width, height: height) }

    public func isSameMonitor(as other: ExternalMonitor) -> Bool {
        name == other.name && width == other.width && height == other.height
    }
}

public enum ExternalMonitors {
    public static let command =
        #"dumpsys display | grep -E "mBaseDisplayInfo=DisplayInfo\{|DisplayDeviceInfo\{|mCurrentLayerStack=""#

    public static func parse(_ text: String) -> ExternalMonitor? {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        for line in lines where line.contains("mBaseDisplayInfo=DisplayInfo{") && line.contains("FLAG_PRESENTATION") {
            if let monitor = monitor(from: line, in: lines) { return monitor }
        }
        return nil
    }

    private static func monitor(from line: String, in lines: [String]) -> ExternalMonitor? {
        guard let name = capture(#"DisplayInfo\{"([^"]*)""#, in: line)?.first,
              let id = capture(#"displayId (\d+)"#, in: line)?.first.flatMap({ Int($0) }),
              let real = capture(#"real (\d+) x (\d+)"#, in: line), real.count == 2,
              let width = Int(real[0]), let height = Int(real[1]), width > 0, height > 0
        else { return nil }
        let modes = allCaptures(#"\{id=(\d+), width=(\d+), height=(\d+), fps=([0-9.]+)"#, in: line).compactMap { m -> ExternalMonitor.Mode? in
            guard m.count == 4, let id = Int(m[0]), let w = Int(m[1]), let h = Int(m[2]), let fps = Double(m[3]) else { return nil }
            return ExternalMonitor.Mode(id: id, width: w, height: h, refreshHz: fps)
        }
        let currentID = capture(#", mode (\d+),"#, in: line)?.first.flatMap { Int($0) }
        let hz = modes.first { $0.id == currentID }?.refreshHz ?? modes.first?.refreshHz ?? 0
        return ExternalMonitor(displayId: id, name: name, width: width, height: height, refreshHz: hz, modes: modes,
                               showsMirror: showsMirror(name: name, in: lines))
    }

    private static func showsMirror(name: String, in lines: [String]) -> Bool? {
        guard let start = lines.firstIndex(where: { $0.contains("DisplayDeviceInfo{\"\(name)\"") }) else { return nil }
        for line in lines[(start + 1)...] {
            if line.contains("DisplayDeviceInfo{") || line.contains("mBaseDisplayInfo=") { return nil }
            if let stack = capture(#"mCurrentLayerStack=(-?\d+)"#, in: line)?.first.flatMap({ Int($0) }) {
                return stack == 0
            }
        }
        return nil
    }

    private static func capture(_ pattern: String, in text: String) -> [String]? {
        allCaptures(pattern, in: text, limit: 1).first
    }

    private static func allCaptures(_ pattern: String, in text: String, limit: Int = .max) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var out: [[String]] = []
        for match in regex.matches(in: text, range: range) {
            var groups: [String] = []
            for i in 1..<match.numberOfRanges {
                guard let r = Range(match.range(at: i), in: text) else { continue }
                groups.append(String(text[r]))
            }
            out.append(groups)
            if out.count >= limit { break }
        }
        return out
    }
}

public struct MirrorWatch: Equatable, Sendable {
    public static let pollsNeeded = 2
    private var lastPoll: TimeInterval
    private var count = 0

    public init(runningSince: TimeInterval) {
        lastPoll = runningSince
    }

    public mutating func observe(pollStartedAt poll: TimeInterval, showsMirror: Bool?, locked: Bool) -> Bool {
        guard poll > lastPoll else { return false }
        lastPoll = poll
        guard !locked, showsMirror == true else {
            count = 0
            return false
        }
        count += 1
        return count >= Self.pollsNeeded
    }
}

public struct UpdateRestarts: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var name: String
        public var kinds: Set<DisplayKind>
    }

    public private(set) var entries: [UInt16: Entry] = [:]

    public init() {}

    public mutating func mark(peer: UInt16, name: String, kind: DisplayKind) {
        var entry = entries[peer] ?? Entry(name: name, kinds: [])
        entry.kinds.insert(kind)
        entries[peer] = entry
    }

    public mutating func cancel(peer: UInt16, kind: DisplayKind) {
        guard var entry = entries[peer] else { return }
        entry.kinds.remove(kind)
        entries[peer] = entry.kinds.isEmpty ? nil : entry
    }

    @discardableResult
    public mutating func installerEnded(peer: UInt16) -> Set<DisplayKind> {
        let dropped = entries[peer]?.kinds ?? []
        entries[peer] = nil
        return dropped
    }

    public mutating func reachedRunning(peer: UInt16, kind: DisplayKind) -> Entry? {
        guard let entry = entries[peer], entry.kinds.contains(where: { $0 != kind }) else { return nil }
        entries[peer] = nil
        return entry
    }
}

public enum ExternalMonitorStart {
    public static func retained(_ line: ExternalMonitor.Line?, monitor: ExternalMonitor?) -> ExternalMonitor.Line? {
        guard let line, monitor?.line == line else { return nil }
        return line
    }

    /// A mark is judged only by a poll that adb really answered after the one seen before.
    public static func retained(_ line: ExternalMonitor.Line?, monitor: ExternalMonitor?, adbReachable: Bool,
                                polledAt: TimeInterval, previousPolledAt: TimeInterval) -> ExternalMonitor.Line? {
        guard adbReachable, polledAt > previousPolledAt else { return line }
        return retained(line, monitor: monitor)
    }

    public static let retryDelay: TimeInterval = 30
    public static let maxFailuresInRow = 3

    public struct Failure: Equatable, Sendable {
        public var at: Date
        public var inRow: Int
        public var line: ExternalMonitor.Line?
        public var adbEpoch: Int

        public init(at: Date, inRow: Int, line: ExternalMonitor.Line?, adbEpoch: Int) {
            self.at = at
            self.inRow = inRow
            self.line = line
            self.adbEpoch = adbEpoch
        }
    }

    public struct Input: Sendable {
        public var choiceOn: Bool
        public var monitor: ExternalMonitor?
        public var adbReachable: Bool
        public var adbEpoch: Int
        public var sessionRunning: Bool
        public var sessionsTotal: Int
        public var failure: Failure?
        public var dexBlockedLine: ExternalMonitor.Line?
        public var removedLine: ExternalMonitor.Line?
        public var screenRecordingAllowed: Bool
        public var clicked: Bool
        public var now: Date

        public init(choiceOn: Bool, monitor: ExternalMonitor?, adbReachable: Bool, adbEpoch: Int = 0,
                    sessionRunning: Bool = false, sessionsTotal: Int = 0, failure: Failure? = nil,
                    dexBlockedLine: ExternalMonitor.Line? = nil, removedLine: ExternalMonitor.Line? = nil,
                    screenRecordingAllowed: Bool = true,
                    clicked: Bool = false, now: Date = Date()) {
            self.choiceOn = choiceOn
            self.monitor = monitor
            self.adbReachable = adbReachable
            self.adbEpoch = adbEpoch
            self.sessionRunning = sessionRunning
            self.sessionsTotal = sessionsTotal
            self.failure = failure
            self.dexBlockedLine = dexBlockedLine
            self.removedLine = removedLine
            self.screenRecordingAllowed = screenRecordingAllowed
            self.clicked = clicked
            self.now = now
        }
    }

    public enum Wait: Equatable, Sendable {
        case noAdb
        case capReached
        case noMonitor
        case dexOn
        case retryIn(seconds: Int)
        case needsChange
        case screenRecording
    }

    public enum Decision: Equatable, Sendable {
        case idle
        case start(showAlert: Bool)
        case wait(Wait)
    }

    public static func decide(_ input: Input) -> Decision {
        guard input.choiceOn, !input.sessionRunning else { return .idle }
        guard input.adbReachable else { return .wait(.noAdb) }
        guard input.sessionsTotal < SecondDisplay.maxSessions else { return .wait(.capReached) }
        guard let monitor = input.monitor, monitor.line != input.removedLine else { return .wait(.noMonitor) }
        if let blocked = input.dexBlockedLine, blocked == monitor.line { return .wait(.dexOn) }
        if let failure = input.failure, !input.clicked {
            if failure.inRow >= maxFailuresInRow {
                if failure.line == monitor.line && failure.adbEpoch == input.adbEpoch { return .wait(.needsChange) }
            } else {
                let elapsed = input.now.timeIntervalSince(failure.at)
                if elapsed < retryDelay { return .wait(.retryIn(seconds: Int((retryDelay - elapsed).rounded(.up)))) }
            }
        }
        guard input.screenRecordingAllowed else {
            return input.clicked ? .start(showAlert: true) : .wait(.screenRecording)
        }
        return .start(showAlert: false)
    }
}

public enum ExternalMonitorNote: Equatable, Sendable {
    public enum Starting: Equatable, Sendable {
        case pending
        case phase(String)
        case updated
    }

    public enum FailureText: Equatable, Sendable {
        case mirror
        case message(String)
    }

    public enum Retry: Equatable, Sendable {
        case automatic
        case manual
    }

    case none
    case off(name: String, width: Int, height: Int)
    case noAdb
    case capReached
    case noMonitor
    case dexOn
    case screenRecording
    case starting(Starting)
    case locked
    case running(width: Int, height: Int, overUSB: Bool, reduced: Bool)
    case failed(FailureText, Retry)

    public struct Running: Equatable, Sendable {
        public var width: Int
        public var height: Int
        public var overUSB: Bool
        public var locked: Bool

        public init(width: Int, height: Int, overUSB: Bool, locked: Bool) {
            self.width = width
            self.height = height
            self.overUSB = overUSB
            self.locked = locked
        }
    }

    public struct Input: Sendable {
        public var choiceOn: Bool
        public var monitor: ExternalMonitor?
        public var adbReachable: Bool
        public var capReached: Bool
        public var dexOn: Bool
        public var screenRecordingMissing: Bool
        public var starting: Starting?
        public var running: Running?
        public var failure: (text: FailureText, retry: Retry)?

        public init(choiceOn: Bool, monitor: ExternalMonitor?, adbReachable: Bool, capReached: Bool = false,
                    dexOn: Bool = false, screenRecordingMissing: Bool = false, starting: Starting? = nil,
                    running: Running? = nil, failure: (text: FailureText, retry: Retry)? = nil) {
            self.choiceOn = choiceOn
            self.monitor = monitor
            self.adbReachable = adbReachable
            self.capReached = capReached
            self.dexOn = dexOn
            self.screenRecordingMissing = screenRecordingMissing
            self.starting = starting
            self.running = running
            self.failure = failure
        }
    }

    public static func make(_ input: Input) -> ExternalMonitorNote {
        guard input.choiceOn else {
            guard let monitor = input.monitor else { return .none }
            return .off(name: monitor.name, width: monitor.width, height: monitor.height)
        }
        if !input.adbReachable { return .noAdb }
        if input.running == nil, input.capReached { return .capReached }
        if input.monitor == nil, input.running == nil { return .noMonitor }
        if input.dexOn { return .dexOn }
        if input.screenRecordingMissing, input.running == nil { return .screenRecording }
        if let starting = input.starting { return .starting(starting) }
        if let running = input.running {
            if running.locked { return .locked }
            let reduced = input.monitor.map { running.width < $0.width || running.height < $0.height } ?? false
            return .running(width: running.width, height: running.height, overUSB: running.overUSB, reduced: reduced)
        }
        if let failure = input.failure { return .failed(failure.text, failure.retry) }
        return .starting(.pending)
    }

    public enum PickerLine: Equatable, Sendable {
        case capReached
        case updated
        case decoderBusy
    }

    public static func pickerLine(capReached: Bool, updated: Bool, decoderEnded: Bool) -> PickerLine? {
        if capReached { return .capReached }
        if updated { return .updated }
        if decoderEnded { return .decoderBusy }
        return nil
    }
}
