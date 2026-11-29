import Foundation

/// What the user chose for the Wi‑Fi of each Android device (android-wifi-link): on, off, or nothing
/// yet. The choice changes only by a click (`set`) and by seeing a device with no choice on Wi‑Fi
/// (`seenOnWiFi`); a lost connection never touches it. Devices are known by serial number.
public struct AndroidWiFiChoices: Equatable, Sendable {
    public private(set) var on: Set<String>
    public private(set) var off: Set<String>
    /// The saved "on" list was missing and was built from the saved addresses: store it right away.
    public let migrated: Bool

    public init(on: Set<String> = [], off: Set<String> = []) {
        self.on = on
        self.off = off
        migrated = false
    }

    /// From the saved settings. `storedOn == nil` is the first start of a version that has the list:
    /// every device with a saved Wi‑Fi address that the user did not switch off becomes "on". The
    /// address is saved only when the device was on Wi‑Fi, so "never switched on" stays unset.
    public init(storedOn: [String]?, storedOff: [String], addressed: Set<String>) {
        off = Set(storedOff)
        if let storedOn {
            on = Set(storedOn)
            migrated = false
        } else {
            on = addressed.subtracting(off)
            migrated = true
        }
    }

    /// "Off" wins when a serial number is in both lists (an older version switched it off after the migration).
    public func isOff(_ key: String) -> Bool { off.contains(key) }
    public func isOn(_ key: String) -> Bool { on.contains(key) && !off.contains(key) }

    /// The user's click.
    public mutating func set(_ value: Bool, for key: String) {
        if value {
            on.insert(key)
            off.remove(key)
        } else {
            off.insert(key)
            on.remove(key)
        }
    }

    /// The device was found on Wi‑Fi. Without a choice it becomes "on"; returns whether anything changed.
    @discardableResult
    public mutating func seenOnWiFi(_ key: String) -> Bool {
        guard !on.contains(key), !off.contains(key) else { return false }
        on.insert(key)
        return true
    }
}

/// The line under the Wi‑Fi switch of a device (design D5).
public enum AndroidWiFiNote: Equatable, Sendable {
    /// Wi‑Fi is off: no line.
    case none
    /// The cable is in and the app is switching Wi‑Fi back on.
    case restoring
    case connected
    /// The phone restarted: the saved address refuses adb, the cable is needed once.
    case needsCable
    case unreachable

    public static func make(isOn: Bool, connected: Bool, restoring: Bool, needsCable: Bool) -> AndroidWiFiNote {
        guard isOn else { return .none }
        if restoring { return .restoring }
        if connected { return .connected }
        if needsCable { return .needsCable }
        return .unreachable
    }
}

/// Bringing Wi‑Fi back through the cable (design D6).
public enum AndroidWiFiRecovery {
    /// How long a cable without Wi‑Fi is waited for, so the usual reconnect by address and mDNS can work.
    public static let settle: TimeInterval = 10
    /// Between two checks of one device.
    public static let interval: TimeInterval = 60
    public static let tcpipPort = 5555

    public enum Action: Equatable, Sendable {
        case nothing
        /// adbd already listens on TCP: `adb connect` only, no restart of adbd.
        case connect
        /// `adb tcpip`.
        case tcpip
    }

    /// Whether to look at the phone on the cable now. `cableWithoutWiFiSince` is when a cable was
    /// first seen without a network transport (nil: not the case now).
    public static func shouldCheck(isOn: Bool, hasCable: Bool, hasNetwork: Bool, cableWithoutWiFiSince: TimeInterval?,
                                   tcpipRunning: Bool, lastCheck: TimeInterval?, now: TimeInterval) -> Bool {
        guard isOn, hasCable, !hasNetwork, !tcpipRunning, let since = cableWithoutWiFiSince else { return false }
        guard now - since >= settle else { return false }
        if let lastCheck, now - lastCheck < interval { return false }
        return true
    }

    /// What to do from `getprop service.adb.tcp.port` and the `wlan0` address.
    /// A failed `getprop` (`propertyRead == false`) says nothing about adbd: do nothing.
    public static func action(propertyRead: Bool = true, tcpPort: String, hasWLANAddress: Bool) -> Action {
        guard propertyRead, hasWLANAddress else { return .nothing }
        return Int(tcpPort.trimmingCharacters(in: .whitespacesAndNewlines)) == tcpipPort ? .connect : .tcpip
    }
}
