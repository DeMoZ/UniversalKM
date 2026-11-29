import Testing
@testable import UniversalKMCore

@Suite("AndroidWiFiChoices")
struct AndroidWiFiChoiceTests {
    @Test func clickOnAndOff() {
        var choices = AndroidWiFiChoices()
        choices.set(true, for: "A")
        #expect(choices.isOn("A") && !choices.isOff("A"))
        choices.set(false, for: "A")
        #expect(!choices.isOn("A") && choices.isOff("A"))
        choices.set(true, for: "A")
        #expect(choices.isOn("A") && !choices.isOff("A"))
    }

    @Test func seenOnWiFiDoesNotOverrideChoice() {
        var choices = AndroidWiFiChoices(on: ["A"], off: ["B"])
        let a = choices.seenOnWiFi("A")
        let b = choices.seenOnWiFi("B")
        #expect(!a && !b)
        #expect(choices.isOff("B") && !choices.isOn("B"))
        let c = choices.seenOnWiFi("C")
        #expect(c && choices.isOn("C"))
        let again = choices.seenOnWiFi("C")
        #expect(!again)
    }

    @Test func offWinsWhenInBoth() {
        let choices = AndroidWiFiChoices(on: ["A"], off: ["A"])
        #expect(choices.isOff("A") && !choices.isOn("A"))
    }

    @Test func migration() {
        let choices = AndroidWiFiChoices(storedOn: nil, storedOff: ["B"], addressed: ["A", "B"])
        #expect(choices.migrated)
        #expect(choices.isOn("A"))
        #expect(choices.isOff("B") && !choices.isOn("B"))
        // Never switched on: no address, no choice.
        #expect(!choices.isOn("C") && !choices.isOff("C"))
    }

    @Test func migrationRunsOnce() {
        let choices = AndroidWiFiChoices(storedOn: [], storedOff: [], addressed: ["A"])
        #expect(!choices.migrated)
        #expect(!choices.isOn("A"))
    }
}

@Suite("AndroidWiFiNote")
struct AndroidWiFiNoteTests {
    @Test func offHasNoLine() {
        #expect(AndroidWiFiNote.make(isOn: false, connected: true, restoring: true, needsCable: true) == .none)
    }

    @Test func priority() {
        #expect(AndroidWiFiNote.make(isOn: true, connected: true, restoring: true, needsCable: true) == .restoring)
        #expect(AndroidWiFiNote.make(isOn: true, connected: true, restoring: false, needsCable: true) == .connected)
        #expect(AndroidWiFiNote.make(isOn: true, connected: false, restoring: false, needsCable: true) == .needsCable)
        #expect(AndroidWiFiNote.make(isOn: true, connected: false, restoring: false, needsCable: false) == .unreachable)
    }
}

@Suite("AndroidWiFiRecovery")
struct AndroidWiFiRecoveryTests {
    private func check(isOn: Bool = true, cable: Bool = true, network: Bool = false, since: Double? = 0,
                       running: Bool = false, last: Double? = nil, now: Double = 20) -> Bool {
        AndroidWiFiRecovery.shouldCheck(isOn: isOn, hasCable: cable, hasNetwork: network, cableWithoutWiFiSince: since,
                                        tcpipRunning: running, lastCheck: last, now: now)
    }

    @Test func checksAfterSettle() {
        #expect(check())
        #expect(check(now: 10))
    }

    @Test func notWhenOffOrUnset() {
        // "Off" and "not set" both arrive here as isOn == false.
        #expect(!check(isOn: false))
    }

    @Test func notBeforeSettle() {
        #expect(!check(now: 9.9))
        #expect(!check(since: nil))
    }

    @Test func notWithoutCableOrWithNetworkOrRunning() {
        #expect(!check(cable: false))
        #expect(!check(network: true))
        #expect(!check(running: true))
    }

    @Test func throttled() {
        #expect(!check(last: 0, now: 59.9))
        #expect(check(last: 0, now: 60))
    }

    @Test func actionFromPortAndAddress() {
        #expect(AndroidWiFiRecovery.action(tcpPort: "5555\n", hasWLANAddress: true) == .connect)
        #expect(AndroidWiFiRecovery.action(tcpPort: "", hasWLANAddress: true) == .tcpip)
        #expect(AndroidWiFiRecovery.action(tcpPort: "-1", hasWLANAddress: true) == .tcpip)
        #expect(AndroidWiFiRecovery.action(tcpPort: "5555", hasWLANAddress: false) == .nothing)
        #expect(AndroidWiFiRecovery.action(tcpPort: "", hasWLANAddress: false) == .nothing)
        // A failed getprop is not "adbd is not on TCP".
        #expect(AndroidWiFiRecovery.action(propertyRead: false, tcpPort: "", hasWLANAddress: true) == .nothing)
        #expect(AndroidWiFiRecovery.action(propertyRead: false, tcpPort: "5555", hasWLANAddress: true) == .nothing)
    }
}
