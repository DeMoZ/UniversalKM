import Foundation
import Testing
@testable import UniversalKMCore

private func fixture(_ name: String) throws -> String {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/adb/\(name)")
    return try String(contentsOf: url, encoding: .utf8)
}

private func monitor(id: Int = 10, name: String = "HDMI Screen", width: Int = 2560, height: Int = 1600) -> ExternalMonitor {
    ExternalMonitor(displayId: id, name: name, width: width, height: height, refreshHz: 60, modes: [], showsMirror: false)
}

@Suite struct ExternalMonitorParseTests {
    @Test func oldFixtureGivesTheMonitor() throws {
        let m = try #require(ExternalMonitors.parse(try fixture("dumpsys-display-hdmi.txt")))
        #expect(m.name == "HDMI Screen")
        #expect(m.displayId == 9)
        #expect(m.width == 2560 && m.height == 1600)
        #expect(abs(m.refreshHz - 60.011116) < 0.0001)
        #expect(m.modes.map(\.id) == [18, 19, 20, 21, 22])
        #expect(m.modes[1].width == 720 && m.modes[1].height == 480)
        #expect(m.showsMirror == nil)
    }

    @Test func mirrorFixture() throws {
        let m = try #require(ExternalMonitors.parse(try fixture("dumpsys-display-hdmi-mirror.txt")))
        #expect(m.showsMirror == true)
    }

    @Test func presentationFixture() throws {
        let m = try #require(ExternalMonitors.parse(try fixture("dumpsys-display-hdmi-presentation.txt")))
        #expect(m.showsMirror == false)
        #expect(m.displayId == 11)
        #expect(m.modes.first?.id == 28)
    }

    @Test func replugIsTheSameMonitorButANewLine() throws {
        let a = try #require(ExternalMonitors.parse(try fixture("dumpsys-display-hdmi.txt")))
        let b = try #require(ExternalMonitors.parse(try fixture("dumpsys-display-hdmi-presentation.txt")))
        #expect(a.isSameMonitor(as: b))
        #expect(a.line != b.line)
        #expect(a.line == a.line)
    }

    @Test func builtInScreenIsNeverAMonitor() throws {
        let text = try fixture("dumpsys-display-hdmi.txt").split(separator: "\n").first.map(String.init) ?? ""
        #expect(text.contains("Built-in Screen"))
        #expect(ExternalMonitors.parse(text) == nil)
    }

    @Test func twoPresentationLinesGiveTheFirst() throws {
        let lines = try fixture("dumpsys-display-hdmi.txt").split(separator: "\n").map(String.init)
        let second = lines[1].replacingOccurrences(of: "HDMI Screen", with: "Other").replacingOccurrences(of: "displayId 9", with: "displayId 12")
        let m = try #require(ExternalMonitors.parse(lines[0] + "\n" + lines[1] + "\n" + second))
        #expect(m.name == "HDMI Screen")
        #expect(m.displayId == 9)
    }

    @Test func garbageAndEmptyGiveNone() {
        #expect(ExternalMonitors.parse("") == nil)
        #expect(ExternalMonitors.parse("not a dump\n\u{0}\u{1}") == nil)
        #expect(ExternalMonitors.parse("mBaseDisplayInfo=DisplayInfo{\"X\", displayId ?, FLAG_PRESENTATION, real a x b") == nil)
        #expect(ExternalMonitors.parse("mBaseDisplayInfo=DisplayInfo{\"X\", displayId 3\", FLAG_PRESENTATION, real 0 x 0, ") == nil)
    }
}

@Suite struct ExternalMonitorStartTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func input(_ edit: (inout ExternalMonitorStart.Input) -> Void = { _ in }) -> ExternalMonitorStart.Input {
        var i = ExternalMonitorStart.Input(choiceOn: true, monitor: monitor(), adbReachable: true, now: now)
        edit(&i)
        return i
    }

    @Test func startsWhenEverythingHolds() {
        #expect(ExternalMonitorStart.decide(input()) == .start(showAlert: false))
    }

    @Test func eachMissingConditionHasItsOwnReason() {
        #expect(ExternalMonitorStart.decide(input { $0.choiceOn = false }) == .idle)
        #expect(ExternalMonitorStart.decide(input { $0.sessionRunning = true }) == .idle)
        #expect(ExternalMonitorStart.decide(input { $0.adbReachable = false }) == .wait(.noAdb))
        #expect(ExternalMonitorStart.decide(input { $0.monitor = nil }) == .wait(.noMonitor))
        #expect(ExternalMonitorStart.decide(input { $0.sessionsTotal = 4 }) == .wait(.capReached))
        #expect(ExternalMonitorStart.decide(input { $0.dexBlockedLine = $0.monitor?.line }) == .wait(.dexOn))
        #expect(ExternalMonitorStart.decide(input { $0.screenRecordingAllowed = false }) == .wait(.screenRecording))
    }

    @Test func theDevicesScreenSessionIsNotAnInput() {
        let without = ExternalMonitorStart.decide(input { $0.sessionsTotal = 0 })
        let with = ExternalMonitorStart.decide(input { $0.sessionsTotal = 1 })
        #expect(without == with)
    }

    @Test func capOfFour() {
        #expect(ExternalMonitorStart.decide(input { $0.sessionsTotal = 4 }) == .wait(.capReached))
        #expect(ExternalMonitorStart.decide(input { $0.sessionsTotal = 3 }) == .start(showAlert: false))
    }

    @Test func failureWaitsThirtySeconds() {
        let failure = ExternalMonitorStart.Failure(at: now.addingTimeInterval(-10), inRow: 1, line: monitor().line, adbEpoch: 0)
        #expect(ExternalMonitorStart.decide(input { $0.failure = failure }) == .wait(.retryIn(seconds: 20)))
        let later = ExternalMonitorStart.Failure(at: now.addingTimeInterval(-30), inRow: 2, line: monitor().line, adbEpoch: 0)
        #expect(ExternalMonitorStart.decide(input { $0.failure = later }) == .start(showAlert: false))
    }

    @Test func mirrorEndCountsAsAFailure() {
        let failure = ExternalMonitorStart.Failure(at: now.addingTimeInterval(-1), inRow: 1, line: monitor().line, adbEpoch: 0)
        #expect(ExternalMonitorStart.decide(input { $0.failure = failure }) == .wait(.retryIn(seconds: 29)))
    }

    @Test func thirdFailureWaitsForAChange() {
        let failure = ExternalMonitorStart.Failure(at: now.addingTimeInterval(-3600), inRow: 3, line: monitor().line, adbEpoch: 0)
        #expect(ExternalMonitorStart.decide(input { $0.failure = failure }) == .wait(.needsChange))
        #expect(ExternalMonitorStart.decide(input { $0.failure = failure; $0.monitor = monitor(id: 11) }) == .start(showAlert: false))
        #expect(ExternalMonitorStart.decide(input { $0.failure = failure; $0.adbEpoch = 1 }) == .start(showAlert: false))
        #expect(ExternalMonitorStart.decide(input { $0.failure = failure; $0.clicked = true }) == .start(showAlert: false))
    }

    @Test func removedMonitorWaitsForANewLine() {
        let line = monitor().line
        #expect(ExternalMonitorStart.decide(input { $0.removedLine = line }) == .wait(.noMonitor))
        #expect(ExternalMonitorStart.decide(input { $0.removedLine = line; $0.monitor = monitor(id: 11) }) == .start(showAlert: false))
    }

    @Test func dexWaitsForTheLineToChange() {
        let line = monitor().line
        #expect(ExternalMonitorStart.decide(input { $0.dexBlockedLine = line }) == .wait(.dexOn))
        #expect(ExternalMonitorStart.decide(input { $0.dexBlockedLine = line; $0.monitor = monitor(id: 11) }) == .start(showAlert: false))
    }

    @Test func screenRecordingNeedsAClick() {
        #expect(ExternalMonitorStart.decide(input { $0.screenRecordingAllowed = false }) == .wait(.screenRecording))
        #expect(ExternalMonitorStart.decide(input { $0.screenRecordingAllowed = false; $0.clicked = true }) == .start(showAlert: true))
        #expect(ExternalMonitorStart.decide(input { $0.clicked = true }) == .start(showAlert: false))
    }
}

@Suite struct ExternalMonitorNoteTests {
    private func note(_ edit: (inout ExternalMonitorNote.Input) -> Void) -> ExternalMonitorNote {
        var i = ExternalMonitorNote.Input(choiceOn: true, monitor: monitor(), adbReachable: true)
        edit(&i)
        return ExternalMonitorNote.make(i)
    }

    private let run = ExternalMonitorNote.Running(width: 2560, height: 1600, overUSB: false, locked: false)

    @Test func offRow() {
        #expect(note { $0.choiceOn = false } == .off(name: "HDMI Screen", width: 2560, height: 1600))
        #expect(note { $0.choiceOn = false; $0.monitor = nil } == .none)
    }

    @Test func oneValuePerBranch() {
        #expect(note { $0.adbReachable = false } == .noAdb)
        #expect(note { $0.capReached = true } == .capReached)
        #expect(note { $0.monitor = nil } == .noMonitor)
        #expect(note { $0.dexOn = true } == .dexOn)
        #expect(note { $0.screenRecordingMissing = true } == .screenRecording)
        #expect(note { $0.starting = .phase("Connecting…") } == .starting(.phase("Connecting…")))
        #expect(note { $0.starting = .updated } == .starting(.updated))
        #expect(note { _ in } == .starting(.pending))
        #expect(note { $0.running = run } == .running(width: 2560, height: 1600, overUSB: false, reduced: false))
        #expect(note { $0.running = ExternalMonitorNote.Running(width: 2560, height: 1600, overUSB: true, locked: true) } == .locked)
        #expect(note { $0.failure = (.mirror, .automatic) } == .failed(.mirror, .automatic))
        #expect(note { $0.failure = (.message("x"), .manual) } == .failed(.message("x"), .manual))
    }

    @Test func reducedWhenTheStreamIsSmaller() {
        let small = ExternalMonitorNote.Running(width: 1920, height: 1200, overUSB: true, locked: false)
        #expect(note { $0.running = small } == .running(width: 1920, height: 1200, overUSB: true, reduced: true))
    }

    @Test func priorities() {
        #expect(note { $0.adbReachable = false; $0.capReached = true; $0.monitor = nil; $0.dexOn = true } == .noAdb)
        #expect(note { $0.capReached = true; $0.monitor = nil; $0.dexOn = true } == .capReached)
        #expect(note { $0.monitor = nil; $0.dexOn = true; $0.screenRecordingMissing = true } == .noMonitor)
        #expect(note { $0.dexOn = true; $0.screenRecordingMissing = true; $0.starting = .pending } == .dexOn)
        #expect(note { $0.screenRecordingMissing = true; $0.starting = .pending; $0.failure = (.mirror, .automatic) } == .screenRecording)
        #expect(note { $0.starting = .pending; $0.failure = (.mirror, .automatic) } == .starting(.pending))
        #expect(note { $0.running = ExternalMonitorNote.Running(width: 1, height: 1, overUSB: true, locked: true); $0.failure = (.mirror, .automatic) } == .locked)
        #expect(note { $0.running = run; $0.failure = (.mirror, .automatic) } == .running(width: 2560, height: 1600, overUSB: false, reduced: false))
    }

    @Test func runningIsNotHiddenByTheCap() {
        #expect(note { $0.capReached = true; $0.running = run } == .running(width: 2560, height: 1600, overUSB: false, reduced: false))
    }

    @Test func pickerLines() {
        #expect(ExternalMonitorNote.pickerLine(capReached: true, updated: true, decoderEnded: true) == .capReached)
        #expect(ExternalMonitorNote.pickerLine(capReached: false, updated: true, decoderEnded: true) == .updated)
        #expect(ExternalMonitorNote.pickerLine(capReached: false, updated: false, decoderEnded: true) == .decoderBusy)
        #expect(ExternalMonitorNote.pickerLine(capReached: false, updated: false, decoderEnded: false) == nil)
    }
}

private func observe(_ watch: inout MirrorWatch, pollStartedAt: TimeInterval, showsMirror: Bool?, locked: Bool) -> Bool {
    watch.observe(pollStartedAt: pollStartedAt, showsMirror: showsMirror, locked: locked)
}

private func reached(_ restarts: inout UpdateRestarts, peer: UInt16, kind: DisplayKind) -> UpdateRestarts.Entry? {
    restarts.reachedRunning(peer: peer, kind: kind)
}

@Suite struct MirrorWatchTests {
    @Test func needsTwoPollsInARow() {
        var watch = MirrorWatch(runningSince: 100)
        #expect(!observe(&watch, pollStartedAt: 105, showsMirror: true, locked: false))
        #expect(observe(&watch, pollStartedAt: 110, showsMirror: true, locked: false))
    }

    @Test func samePollCountsOnce() {
        var watch = MirrorWatch(runningSince: 100)
        #expect(!observe(&watch, pollStartedAt: 105, showsMirror: true, locked: false))
        #expect(!observe(&watch, pollStartedAt: 105, showsMirror: true, locked: false))
        #expect(!observe(&watch, pollStartedAt: 105, showsMirror: true, locked: false))
    }

    @Test func pollsFromBeforeRunningAreIgnored() {
        var watch = MirrorWatch(runningSince: 100)
        #expect(!observe(&watch, pollStartedAt: 99, showsMirror: true, locked: false))
        #expect(!observe(&watch, pollStartedAt: 100, showsMirror: true, locked: false))
        #expect(!observe(&watch, pollStartedAt: 101, showsMirror: true, locked: false))
    }

    @Test func aGoodPollOrLockResetsTheCount() {
        var watch = MirrorWatch(runningSince: 0)
        #expect(!observe(&watch, pollStartedAt: 5, showsMirror: true, locked: false))
        #expect(!observe(&watch, pollStartedAt: 10, showsMirror: false, locked: false))
        #expect(!observe(&watch, pollStartedAt: 15, showsMirror: true, locked: false))
        #expect(!observe(&watch, pollStartedAt: 20, showsMirror: true, locked: true))
        #expect(!observe(&watch, pollStartedAt: 25, showsMirror: true, locked: false))
        #expect(observe(&watch, pollStartedAt: 30, showsMirror: true, locked: false))
        #expect(!observe(&watch, pollStartedAt: 35, showsMirror: nil, locked: false))
    }
}

@Suite struct UpdateRestartsTests {
    @Test func screenRestartsWhenTheInstallerRuns() {
        var restarts = UpdateRestarts()
        restarts.mark(peer: 1, name: "Phone", kind: .screen)
        #expect(reached(&restarts, peer: 1, kind: .screen) == nil)
        let entry = reached(&restarts, peer: 1, kind: .external)
        #expect(entry?.kinds == [.screen])
        #expect(entry?.name == "Phone")
        #expect(reached(&restarts, peer: 1, kind: .external) == nil)
    }

    @Test func aFailedInstallerDropsTheRestart() {
        var restarts = UpdateRestarts()
        restarts.mark(peer: 1, name: "Phone", kind: .screen)
        restarts.installerEnded(peer: 1)
        #expect(reached(&restarts, peer: 1, kind: .external) == nil)
    }

    @Test func aUserActionCancelsOnlyThatKind() {
        var restarts = UpdateRestarts()
        restarts.mark(peer: 1, name: "Phone", kind: .screen)
        restarts.mark(peer: 1, name: "Phone", kind: .external)
        restarts.cancel(peer: 1, kind: .screen)
        #expect(restarts.entries[1]?.kinds == [.external])
        restarts.cancel(peer: 1, kind: .external)
        #expect(restarts.entries.isEmpty)
        restarts.cancel(peer: 2, kind: .screen)
        #expect(restarts.entries.isEmpty)
    }

    @Test func installerEndedReturnsWhatItDropped() {
        var restarts = UpdateRestarts()
        restarts.mark(peer: 1, name: "Phone", kind: .screen)
        restarts.mark(peer: 1, name: "Phone", kind: .external)
        #expect(restarts.installerEnded(peer: 1) == [.screen, .external])
        #expect(restarts.installerEnded(peer: 1).isEmpty)
    }

    @Test func devicesAreIndependent() {
        var restarts = UpdateRestarts()
        restarts.mark(peer: 1, name: "A", kind: .screen)
        restarts.installerEnded(peer: 2)
        #expect(reached(&restarts, peer: 1, kind: .external)?.name == "A")
    }
}

@Suite struct StaleMonitorMarksTests {
    private func monitor(id: Int) -> ExternalMonitor {
        ExternalMonitor(displayId: id, name: "HDMI", width: 2560, height: 1600, refreshHz: 60, modes: [], showsMirror: false)
    }

    @Test func keptWhileTheSameMonitorIsReported() {
        let m = monitor(id: 9)
        #expect(ExternalMonitorStart.retained(m.line, monitor: m) == m.line)
    }

    @Test func clearedWhenNoMonitorOrAnotherLine() {
        let m = monitor(id: 9)
        #expect(ExternalMonitorStart.retained(m.line, monitor: nil) == nil)
        #expect(ExternalMonitorStart.retained(m.line, monitor: monitor(id: 10)) == nil)
        #expect(ExternalMonitorStart.retained(nil, monitor: m) == nil)
    }

    @Test func keptWhenAdbDoesNotAnswerOrThePollIsOld() {
        let m = monitor(id: 9)
        #expect(ExternalMonitorStart.retained(m.line, monitor: nil, adbReachable: false, polledAt: 20, previousPolledAt: 10) == m.line)
        #expect(ExternalMonitorStart.retained(m.line, monitor: nil, adbReachable: true, polledAt: 10, previousPolledAt: 10) == m.line)
        #expect(ExternalMonitorStart.retained(m.line, monitor: nil, adbReachable: true, polledAt: 20, previousPolledAt: 10) == nil)
        #expect(ExternalMonitorStart.retained(m.line, monitor: m, adbReachable: true, polledAt: 20, previousPolledAt: 10) == m.line)
    }
}
