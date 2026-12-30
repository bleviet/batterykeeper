import AppKit
import IOKit
import IOKit.pwr_mgt
import os

/// Turns the display off when the lid closes while BatteryKeeper keeps the Mac awake.
/// macOS normally does that as part of going to sleep, which is switched off then.
final class LidWatcher {
    // kIOPMMessageClamshellStateChange, a macro Swift cannot import.
    private static let stateChange: UInt32 = 0xE003_4100
    private let log = Logger(subsystem: "com.bleviet.batterykeeper", category: "lid")
    private var notifier: io_object_t = 0
    private var wasClosed = powerFlag("AppleClamshellState")

    init() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(root) }
        let result = IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { ctx, _, message, _ in
            guard message == LidWatcher.stateChange else { return }
            Unmanaged<LidWatcher>.fromOpaque(ctx!).takeUnretainedValue().changed()
        }, Unmanaged.passUnretained(self).toOpaque(), &notifier)
        if result != KERN_SUCCESS { log.error("Cannot watch the lid: \(result)") }
    }

    private func changed() {
        let closed = powerFlag("AppleClamshellState")
        guard closed != wasClosed else { return }
        wasClosed = closed
        log.notice("Lid \(closed ? "closed" : "opened", privacy: .public)")
        guard closed else { return }
        // Give macOS a moment to rearrange displays, and ignore a lid that is opened again at once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [log] in
            guard powerFlag("AppleClamshellState"), powerFlag("SleepDisabled") else { return }
            guard !Self.externalDisplay else {
                log.notice("Display left on: an external display is connected")
                return
            }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["displaysleepnow"]
            do { try p.run(); log.notice("Display turned off") } catch { log.error("Cannot turn the display off") }
        }
    }

    private static var externalDisplay: Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return false }
        return ids.prefix(Int(n)).contains { CGDisplayIsBuiltin($0) == 0 }
    }
}
