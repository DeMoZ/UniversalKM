import CoreGraphics
import Foundation
import Testing
@testable import UniversalKMCore

// MacBook 1512×982 (main) with a 2560×1440 monitor to its right, tops aligned.
private let laptop = DisplayInfo(uuid: "laptop", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), isMain: true)
private let monitor = DisplayInfo(uuid: "monitor", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440))

private func phone(_ side: DisplaySide, on display: DisplayInfo = laptop, offset: Double = 0.5,
                   orientation: DeviceOrientation = .portrait) -> PlacedDevice {
    PlacedDevice(name: "Pixel", kind: .phone, orientation: orientation, anchorDisplayUUID: display.uuid, side: side, offset: offset)
}

private func zoneLength(_ zone: HandoffZone) -> Double {
    zone.segments.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
}

// MARK: Size and default placement

@Test func phoneAndTabletSizes() {
    let phone = ArrangementLayout.size(kind: .phone, orientation: .portrait, mainDisplayHeight: 982)
    #expect(abs(Double(phone.height) - 982.0 / 3) < 0.01)
    #expect(abs(Double(phone.width) - 982.0 / 3 * 9 / 19.5) < 0.01)
    let tablet = ArrangementLayout.size(kind: .tablet, orientation: .landscape, mainDisplayHeight: 982)
    #expect(abs(Double(tablet.width) - 491) < 0.01)
    #expect(abs(Double(tablet.height) - 491 * 0.75) < 0.01)
}

@Test func defaultPlacementIsRightOfRightmostCentred() {
    let size = ArrangementLayout.size(kind: .phone, orientation: .portrait, mainDisplayHeight: 982)
    let snap = ArrangementLayout.defaultPlacement(size: size, displays: [laptop, monitor], occupied: [])
    #expect(snap.displayUUID == "monitor")
    #expect(snap.side == .right)
    #expect(snap.rect.minX == monitor.frame.maxX)
    #expect(abs(Double(snap.rect.midY) - Double(monitor.frame.midY)) < 0.5)
}

@Test func secondDeviceDefaultDoesNotOverlapFirst() {
    let size = ArrangementLayout.size(kind: .phone, orientation: .portrait, mainDisplayHeight: 982)
    let first = ArrangementLayout.defaultPlacement(size: size, displays: [laptop], occupied: [])
    let second = ArrangementLayout.defaultPlacement(size: size, displays: [laptop], occupied: [first.rect])
    #expect(!second.rect.insetBy(dx: 0.5, dy: 0.5).intersects(first.rect))
    #expect(second.side == .right)   // next to the first one on the same edge
}

// MARK: Zones

@Test func zoneOnEachOfTheFourSides() throws {
    for side in DisplaySide.allCases {
        let device = phone(side, offset: 0.2)
        let layout = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [device]), displays: [laptop]).first)
        #expect(layout.zone.side == side)
        #expect(!layout.zone.isEmpty, "\(side)")
        let extent = side == .left || side == .right ? Double(layout.rect.height) : Double(layout.rect.width)
        #expect(abs(zoneLength(layout.zone) - extent) < 0.01, "\(side)")
    }
}

@Test func portraitAndLandscapeZonesDiffer() throws {
    let portrait = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [phone(.left, offset: 0.1)]), displays: [laptop]).first)
    let landscape = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [phone(.left, offset: 0.1, orientation: .landscape)]), displays: [laptop]).first)
    #expect(zoneLength(portrait.zone) > zoneLength(landscape.zone) * 2)
}

@Test func edgeAdjacentToAnotherDisplayIsExcluded() throws {
    // The monitor's left edge touches the laptop between y 0…982. A tablet at the left of the monitor
    // across that part keeps only the rest of its side as a zone.
    let device = PlacedDevice(name: "P", kind: .tablet, anchorDisplayUUID: "monitor", side: .left, offset: 0.5)
    let layout = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [device]), displays: [laptop, monitor]).first)
    // The tablet starts at y 720; the laptop covers 0…982 of that edge → only 982 up to the tablet's
    // (or the edge's) end remains.
    #expect(layout.zone.segments.count == 1)
    #expect(abs(layout.zone.segments[0].lowerBound - 982) < 0.01)
    #expect(abs(layout.zone.segments[0].upperBound - min(Double(layout.rect.maxY), Double(monitor.frame.maxY))) < 0.01)
}

@Test func missingAnchorUsesDefaultAndIsTemporary() throws {
    let device = phone(.top, on: monitor)
    let layout = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [device]), displays: [laptop]).first)
    #expect(layout.isTemporary)
    #expect(layout.rect.minX == laptop.frame.maxX)
    #expect(layout.zone.displayUUID == "laptop")
    #expect(layout.device.anchorDisplayUUID == "monitor")   // the model is untouched
}

@Test func twoDevicesOnOneEdgeHaveSeparateZones() throws {
    let a = phone(.right, offset: 0.0)
    let b = phone(.right, offset: 0.6)
    let layouts = ArrangementLayout.layout(DeviceArrangement(devices: [a, b]), displays: [laptop])
    let za = try #require(layouts.first?.zone.segments.first)
    let zb = try #require(layouts.last?.zone.segments.first)
    #expect(za.upperBound <= zb.lowerBound)
}

// MARK: Snapping

@Test func droppedAtEachEdgeSticksFlush() throws {
    let size = ArrangementLayout.size(kind: .phone, orientation: .portrait, mainDisplayHeight: 982)
    let left = try #require(ArrangementLayout.snap(CGRect(x: -200, y: 600, width: size.width, height: size.height), displays: [laptop], occupied: []))
    #expect(left.side == .left)
    #expect(left.rect.maxX == laptop.frame.minX)
    #expect(left.rect.maxY <= laptop.frame.maxY)          // slid up to stay on the edge
    let top = try #require(ArrangementLayout.snap(CGRect(x: 600, y: -400, width: size.width, height: size.height), displays: [laptop], occupied: []))
    #expect(top.side == .top)
    #expect(top.rect.maxY == laptop.frame.minY)
}

@Test func droppedOverDisplayMovesToNearestFreeEdge() throws {
    let size = ArrangementLayout.size(kind: .phone, orientation: .portrait, mainDisplayHeight: 982)
    // Over the right part of the laptop: the right edge is the monitor, so it cannot go there.
    let snap = try #require(ArrangementLayout.snap(CGRect(x: 1400, y: 300, width: size.width, height: size.height),
                                                   displays: [laptop, monitor], occupied: []))
    #expect(!snap.rect.insetBy(dx: 0.5, dy: 0.5).intersects(laptop.frame))
    #expect(!snap.rect.insetBy(dx: 0.5, dy: 0.5).intersects(monitor.frame))
}

@Test func snapDoesNotOverlapAnotherDevice() throws {
    let size = ArrangementLayout.size(kind: .phone, orientation: .portrait, mainDisplayHeight: 982)
    let first = ArrangementLayout.rect(size: size, display: laptop.frame, side: .right, offset: 0.3)
    let snap = try #require(ArrangementLayout.snap(first.offsetBy(dx: 10, dy: 20), displays: [laptop], occupied: [first]))
    #expect(!snap.rect.insetBy(dx: 0.5, dy: 0.5).intersects(first))
    #expect(snap.side == .right)
}

@Test func offsetIsAFractionOfTheEdge() throws {
    let size = ArrangementLayout.size(kind: .phone, orientation: .portrait, mainDisplayHeight: 982)
    let snap = try #require(ArrangementLayout.snap(CGRect(x: 1600, y: 491, width: size.width, height: size.height), displays: [laptop], occupied: []))
    #expect(snap.side == .right)
    #expect((0...1).contains(snap.offset))
    #expect(abs(snap.offset - 491.0 / 982) < 0.01 || snap.rect.maxY == laptop.frame.maxY)
}

// MARK: Model

@Test func jsonRoundTrip() throws {
    var arrangement = DeviceArrangement(devices: [phone(.left, offset: 0.25, orientation: .landscape)])
    arrangement.devices[0].pointerSpeed = 0.5
    arrangement.devices[0].hostPeerID = 3
    let data = try JSONEncoder().encode(arrangement)
    #expect(try JSONDecoder().decode(DeviceArrangement.self, from: data) == arrangement)
}

@Test func newDeviceTakesFirstUnboundHost() {
    var arrangement = DeviceArrangement(devices: [phone(.right)])
    let first = arrangement.bindHosts(subscribed: [5])
    #expect(first)
    #expect(arrangement.devices[0].hostPeerID == 5)
    let again = arrangement.bindHosts(subscribed: [5])
    #expect(!again)                                       // already bound
}

@Test func twoWaitingDevicesBindInOrderOfAdding() {
    let a = phone(.right), b = phone(.left)
    var arrangement = DeviceArrangement(devices: [a, b])
    arrangement.bindHosts(subscribed: [7, 2])
    #expect(arrangement.devices.map(\.hostPeerID) == [7, 2])
}

@Test func rebindResetsAndUnknownHostsAreOffered() {
    var arrangement = DeviceArrangement(devices: [phone(.right)])
    arrangement.bindHosts(subscribed: [1])
    #expect(arrangement.unboundHosts(subscribed: [1, 4]) == [4])
    arrangement.rebind(arrangement.devices[0].id)
    #expect(arrangement.devices[0].hostPeerID == nil)
    #expect(arrangement.unboundHosts(subscribed: [4]).isEmpty)   // a device waits: it will take host 4
}

@Test func atMostThreeDevices() {
    let arrangement = DeviceArrangement(devices: [phone(.right), phone(.left), phone(.top)])
    #expect(!arrangement.canAddDevice)
}

// MARK: Zone detector

@Test func zoneHitOnAllFourSidesMovingOutward() throws {
    for side in DisplaySide.allCases {
        let layout = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [phone(side, offset: 0.3)]), displays: [laptop]).first)
        let mid = (layout.zone.segments[0].lowerBound + layout.zone.segments[0].upperBound) / 2
        let (point, out): (CGPoint, CGVector) = switch side {
        case .right: (CGPoint(x: 1511.5, y: mid), CGVector(dx: 3, dy: 0))
        case .left: (CGPoint(x: 0, y: mid), CGVector(dx: -3, dy: 0))
        case .top: (CGPoint(x: mid, y: 0), CGVector(dx: 0, dy: -3))
        case .bottom: (CGPoint(x: mid, y: 981.5), CGVector(dx: 0, dy: 3))
        }
        #expect(HandoffZoneDetector.device(at: point, delta: out, zones: [layout.zone], displays: [laptop]) == layout.device.id, "\(side)")
        // Along the edge or inward: no hit.
        let along = side == .left || side == .right ? CGVector(dx: 0, dy: 3) : CGVector(dx: 3, dy: 0)
        #expect(HandoffZoneDetector.device(at: point, delta: along, zones: [layout.zone], displays: [laptop]) == nil)
        #expect(HandoffZoneDetector.device(at: point, delta: CGVector(dx: -out.dx, dy: -out.dy), zones: [layout.zone], displays: [laptop]) == nil)
    }
}

@Test func sameEdgeOutsideZoneDoesNotHit() throws {
    let layout = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [phone(.right, offset: 0.6)]), displays: [laptop]).first)
    #expect(HandoffZoneDetector.device(at: CGPoint(x: 1511.5, y: 50), delta: CGVector(dx: 5, dy: 0),
                                       zones: [layout.zone], displays: [laptop]) == nil)
}

@Test func borderBetweenDisplaysDoesNotHit() throws {
    // A tablet left of the monitor: the part of that edge shared with the laptop is not a zone.
    let device = PlacedDevice(name: "T", kind: .tablet, anchorDisplayUUID: "monitor", side: .left, offset: 0.5)
    let layout = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [device]), displays: [laptop, monitor]).first)
    #expect(HandoffZoneDetector.device(at: CGPoint(x: 1512, y: 900), delta: CGVector(dx: -4, dy: 0),
                                       zones: [layout.zone], displays: [laptop, monitor]) == nil)
    #expect(HandoffZoneDetector.device(at: CGPoint(x: 1512, y: 1100), delta: CGVector(dx: -4, dy: 0),
                                       zones: [layout.zone], displays: [laptop, monitor]) == device.id)
}

@Test func pickTheDeviceOfTheZone() throws {
    let right = phone(.right), left = phone(.left)
    let layouts = ArrangementLayout.layout(DeviceArrangement(devices: [right, left]), displays: [laptop])
    let zones = layouts.map(\.zone)
    #expect(HandoffZoneDetector.device(at: CGPoint(x: 0, y: 600), delta: CGVector(dx: -2, dy: 0), zones: zones, displays: [laptop]) == left.id)
    #expect(HandoffZoneDetector.device(at: CGPoint(x: 1511.5, y: 600), delta: CGVector(dx: 2, dy: 0), zones: zones, displays: [laptop]) == right.id)
}

// MARK: Corner between two displays

@Test func deviceInCornerTakesInputThroughBothEdges() throws {
    // As on the user's desk: the laptop below a wide monitor; a tablet right of the laptop, under the monitor.
    let laptop = DisplayInfo(uuid: "laptop", frame: CGRect(x: 0, y: 0, width: 1440, height: 900), isMain: true)
    let wide = DisplayInfo(uuid: "wide", frame: CGRect(x: -996, y: -1440, width: 3440, height: 1440))
    let tablet = PlacedDevice(name: "Планшет", kind: .tablet, anchorDisplayUUID: "laptop", side: .right, offset: 0)
    let layout = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [tablet]), displays: [laptop, wide]).first)
    #expect(layout.zones.count == 2)
    #expect(layout.zones.map(\.side) == [.right, .bottom])
    #expect(layout.zones[1].displayUUID == "wide")
    // Right edge of the laptop and the bottom edge of the monitor above the tablet both hand off.
    let viaRight = HandoffZoneDetector.zone(at: CGPoint(x: 1439.5, y: 100), delta: CGVector(dx: 3, dy: 0),
                                            zones: layout.zones, displays: [laptop, wide])
    #expect(viaRight?.side == .right)
    let viaBottom = HandoffZoneDetector.zone(at: CGPoint(x: 1500, y: -0.5), delta: CGVector(dx: 0, dy: 3),
                                             zones: layout.zones, displays: [laptop, wide])
    #expect(viaBottom?.side == .bottom)
    #expect(viaBottom?.deviceID == tablet.id)
    // The part of the monitor's bottom edge above the laptop is not a zone: there the cursor goes to the laptop.
    #expect(HandoffZoneDetector.zone(at: CGPoint(x: 700, y: -0.5), delta: CGVector(dx: 0, dy: 3),
                                     zones: layout.zones, displays: [laptop, wide]) == nil)
}

@Test func deviceOnOneEdgeHasOneZone() throws {
    let layout = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [phone(.right, offset: 0.4)]), displays: [laptop]).first)
    #expect(layout.zones.count == 1)
    #expect(layout.zones[0] == layout.zone)
}

// MARK: Device size (task 3.9)

@Test func proportionsFromPointsThenPixelsThenKind() {
    var tablet = PlacedDevice(name: "T", kind: .tablet, anchorDisplayUUID: "laptop", side: .right, offset: 0)
    #expect(abs(tablet.aspectRatio - 4.0 / 3.0) < 1e-9)
    tablet.screenPixels = CGSize(width: 1600, height: 2560)
    #expect(abs(tablet.aspectRatio - 1.6) < 1e-9)
    tablet.screenPoints = CGSize(width: 1280, height: 800)            // points win over pixels
    #expect(abs(tablet.aspectRatio - 1.6) < 1e-9)
    tablet.screenPoints = CGSize(width: 1194, height: 834)
    #expect(abs(tablet.aspectRatio - 1194.0 / 834.0) < 1e-9)
}

@Test func longSideFromMillimetresAndDisplayDensity() {
    let display = DisplayInfo(uuid: "d", frame: CGRect(x: 0, y: 0, width: 1440, height: 900), millimetersPerPoint: 0.25)
    var phone = PlacedDevice(name: "P", kind: .phone, anchorDisplayUUID: "d", side: .right, offset: 0)
    phone.longSideMillimeters = 160
    let size = ArrangementLayout.size(of: phone, on: display)
    #expect(abs(Double(size.height) - 640) < 1e-9)                      // 160 mm / 0.25 mm per point
    #expect(abs(Double(size.width) - 640 * 9 / 19.5) < 1e-9)
    phone.orientation = .landscape
    #expect(abs(Double(ArrangementLayout.size(of: phone, on: display).width) - 640) < 1e-9)
}

@Test func resolutionChangeKeepsPhysicalSize() {
    // The same 30 cm-tall laptop screen at two resolutions (as when a monitor is attached).
    let sharp = DisplayInfo(uuid: "l", frame: CGRect(x: 0, y: 0, width: 1680, height: 1050), millimetersPerPoint: 196.0 / 1050)
    let large = DisplayInfo(uuid: "l", frame: CGRect(x: 0, y: 0, width: 1440, height: 900), millimetersPerPoint: 196.0 / 900)
    let tablet = PlacedDevice(name: "T", kind: .tablet, anchorDisplayUUID: "l", side: .right, offset: 0)
    let a = ArrangementLayout.size(of: tablet, on: sharp), b = ArrangementLayout.size(of: tablet, on: large)
    // Relative to the display height the tablet stays the same.
    #expect(abs(Double(a.height) / 1050 - Double(b.height) / 900) < 1e-9)
}

@Test func resizingConvertsPointsBackToMillimetres() {
    let display = DisplayInfo(uuid: "d", frame: CGRect(x: 0, y: 0, width: 1440, height: 900), millimetersPerPoint: 0.2)
    #expect(abs(ArrangementLayout.longSideMillimeters(forLongSidePoints: 1000, on: display) - 200) < 1e-9)
    #expect(ArrangementLayout.longSideMillimeters(forLongSidePoints: 10, on: display) == PlacedDevice.longSideRange.lowerBound)
}

@Test func oldSavedArrangementStillDecodes() throws {
    // JSON written by 0.1.0, before the size fields existed.
    let json = #"{"devices":[{"id":"7A1D0B4E-9C1F-4C2D-8E0A-2B6F3C9D1E5A","name":"Планшет","kind":"tablet","orientation":"portrait","anchorDisplayUUID":"B0583346","side":"right","offset":0.4,"pointerSpeed":1,"hostPeerID":1}]}"#
    let arrangement = try JSONDecoder().decode(DeviceArrangement.self, from: Data(json.utf8))
    #expect(arrangement.devices[0].screenPoints == nil)
    #expect(arrangement.devices[0].effectiveLongSideMillimeters == 250)
}

@Test func androidAndChameleonHostsShareTheArrangement() throws {
    var registry = AndroidPeerRegistry()
    let given = registry.peerID(for: "R28M303RHET")
    let phonePeer = try #require(given)
    var arrangement = DeviceArrangement(devices: [phone(.right)])
    // A waiting device takes the Android phone that shows up, as it would a Chameleon host.
    arrangement.bindHosts(subscribed: [phonePeer])
    #expect(arrangement.devices[0].hostPeerID == 0x8000)
    // A Chameleon host next to it is offered, the bound phone is not.
    #expect(arrangement.unboundHosts(subscribed: [phonePeer, 3]) == [3])
    // The binding survives saving with the arrangement.
    let decoded = try JSONDecoder().decode(DeviceArrangement.self, from: JSONEncoder().encode(arrangement))
    #expect(decoded.device(boundTo: 0x8000)?.id == arrangement.devices[0].id)
}

// MARK: Keyboard and mouse switch

@Test func inputIsOnByDefaultAndTheSwitchIsSaved() throws {
    // Saved before the switch existed: no "inputEnabled" key → on.
    var device = phone(.right)
    #expect(device.isInputOn)
    let old = try JSONEncoder().encode(DeviceArrangement(devices: [device]))
    #expect(!String(decoding: old, as: UTF8.self).contains("inputEnabled"))
    #expect(try JSONDecoder().decode(DeviceArrangement.self, from: old).devices[0].isInputOn)
    device.inputEnabled = false
    let saved = try JSONEncoder().encode(DeviceArrangement(devices: [device]))
    #expect(try JSONDecoder().decode(DeviceArrangement.self, from: saved).devices[0].isInputOn == false)
}

// MARK: Displays that do not accept devices (an external monitor of a device)

private let hdmi = DisplayInfo(uuid: "hdmi", frame: CGRect(x: 1512, y: 0, width: 2560, height: 500), acceptsDevices: false)

@Test func snapNextToAMonitorDisplayLandsOnAMacDisplay() throws {
    let size = ArrangementLayout.size(kind: .phone, orientation: .portrait, mainDisplayHeight: 982)
    let snap = try #require(ArrangementLayout.snap(CGRect(x: 4100, y: 100, width: size.width, height: size.height),
                                                   displays: [laptop, hdmi], occupied: []))
    #expect(snap.displayUUID == "laptop")
}

@Test func temporaryDeviceIsNeverPlacedOnAMonitorDisplay() throws {
    let device = PlacedDevice(name: "P", kind: .phone, anchorDisplayUUID: "gone", side: .right, offset: 0.5)
    let layout = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [device]), displays: [laptop, hdmi]).first)
    #expect(layout.isTemporary)
    #expect(layout.zone.displayUUID == "laptop")
    let anchored = PlacedDevice(name: "P", kind: .phone, anchorDisplayUUID: "hdmi", side: .right, offset: 0.5)
    let moved = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [anchored]), displays: [laptop, hdmi]).first)
    #expect(moved.isTemporary)
    #expect(moved.zone.displayUUID == "laptop")
    #expect(moved.zones.allSatisfy { $0.displayUUID != "hdmi" })
}

@Test func zoneIsCutWhereAMonitorDisplayTouches() throws {
    let device = phone(.right, offset: 0.3)
    let layout = try #require(ArrangementLayout.layout(DeviceArrangement(devices: [device]), displays: [laptop, hdmi]).first)
    let bounds = layout.zone.segments
    #expect(!bounds.isEmpty)
    #expect(bounds.allSatisfy { $0.lowerBound >= 499.5 })
    #expect(zoneLength(layout.zone) < Double(layout.rect.height))
}

@Test func layoutsWithoutMonitorDisplaysAreUnchanged() throws {
    let plain = DisplayInfo(uuid: "laptop", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), isMain: true, acceptsDevices: true)
    #expect(plain == laptop)
    let device = phone(.right)
    let a = ArrangementLayout.layout(DeviceArrangement(devices: [device]), displays: [laptop])
    let b = ArrangementLayout.layout(DeviceArrangement(devices: [device]), displays: [plain])
    #expect(a == b)
}
