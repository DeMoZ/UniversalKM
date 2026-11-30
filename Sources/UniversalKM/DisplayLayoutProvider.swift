import AppKit
import CoreGraphics
import os
import UniversalKMCore
import UniversalKMDisplay

/// Active displays in the system arrangement (design D14): global CG bounds, stable UUIDs, the main
/// display. Refreshes on CGDisplayRegisterReconfigurationCallback.
@MainActor
final class DisplayLayoutProvider {
    private let log = Logger(subsystem: "com.universalkm.UniversalKM", category: "displays")
    private(set) var displays: [DisplayInfo] = []
    var onChange: (([DisplayInfo]) -> Void)?

    init() {
        displays = Self.read()
        let context = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback({ _, flags, context in
            // Called once before and once after a change; read the result after it.
            guard !flags.contains(.beginConfigurationFlag), let context else { return }
            let provider = Unmanaged<DisplayLayoutProvider>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in provider.refresh() }
        }, context)
    }

    func refresh() {
        let new = Self.read()
        guard new != displays else { return }
        displays = new
        log.info("displays: \(new.map { "\($0.uuid.prefix(8)) \(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))×\(Int($0.frame.height))\($0.isMain ? " main" : "")" }.joined(separator: "; "), privacy: .public)")
        onChange?(new)
    }

    static func read() -> [DisplayInfo] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).compactMap { id in
            // The virtual display of a device used as a monitor is not a place for devices (add-android-second-display D9).
            let isExternal = UKMVirtualDisplay.isExternalMonitorDisplayID(id)
            if UKMVirtualDisplay.isVirtualDisplayID(id), !isExternal { return nil }
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
                  let string = CFUUIDCreateString(nil, uuid) as String?
            else { return nil }
            let bounds = CGDisplayBounds(id)
            // Physical size: the device rectangles keep their real size whatever the display resolution.
            let millimeters = CGDisplayScreenSize(id)
            let perPoint = millimeters.height > 0 && bounds.height > 0 ? Double(millimeters.height / bounds.height) : nil
            return DisplayInfo(uuid: string, frame: bounds, isMain: CGDisplayIsMain(id) != 0, millimetersPerPoint: perPoint,
                               acceptsDevices: !isExternal)
        }
    }
}
