import Foundation
import IOKit

/// Read-only access to the System Management Controller.
final class SMC {
    private var conn: io_connect_t = 0

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else { return nil }
    }

    deinit { IOServiceClose(conn) }

    // Offsets in the kernel's 80-byte SMC parameter struct.
    private enum Offset { static let size = 28, type = 32, result = 40, cmd = 42, bytes = 48, total = 80 }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: Offset.total)
        var n = output.count
        guard IOConnectCallStructMethod(conn, 2, input, input.count, &output, &n) == KERN_SUCCESS,
              output[Offset.result] == 0 else { return nil }
        return output
    }

    func float(_ key: String) -> Double? {
        var input = [UInt8](repeating: 0, count: Offset.total)
        input.replaceSubrange(0..<4, with: key.utf8.reversed())
        input[Offset.cmd] = 9 // key info
        guard let info = call(input) else { return nil }
        let isFloat = Array(info[Offset.type..<Offset.type + 4].reversed()) == Array("flt ".utf8)
        guard isFloat, info[Offset.size] == 4 else { return nil }
        input[Offset.size] = 4
        input[Offset.cmd] = 5 // read
        guard let out = call(input) else { return nil }
        let bits = (0..<4).reduce(UInt32(0)) { $0 | UInt32(out[Offset.bytes + $1]) << (8 * UInt32($1)) }
        let value = Double(Float(bitPattern: bits))
        return value.isFinite ? value : nil
    }
}

struct Telemetry {
    var percent = 0
    var plugged = false
    var charging = false
    var cycles = 0
    var health: Int?
    /// Positive while charging.
    var batteryWatts = 0.0
    var temperature: Double?
    var systemWatts: Double?
    var adapterWatts: Double?

    var reading: Reading { Reading(percent: percent, plugged: plugged, temperature: temperature) }

    static func read(_ smc: SMC?) -> Telemetry? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func prop(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        func int(_ key: String) -> Int? { (prop(key) as? NSNumber)?.intValue }

        guard let current = int("CurrentCapacity"), let max = int("MaxCapacity"), max > 0 else { return nil }
        var t = Telemetry()
        t.percent = current * 100 / max
        t.plugged = prop("ExternalConnected") as? Bool ?? false
        t.charging = prop("IsCharging") as? Bool ?? false
        t.cycles = int("CycleCount") ?? 0
        t.batteryWatts = Double(int("Voltage") ?? 0) * Double(int("Amperage") ?? 0) / 1e6
        if let data = prop("BatteryData") as? [String: Any],
           let design = data["DesignCapacity"] as? Int, design > 0,
           let nominal = (data["NominalChargeCapacity"] ?? data["FullChargeCapacity"]) as? Int {
            t.health = min(100, nominal * 100 / design)
        }
        t.temperature = smc?.float("TB0T").flatMap { $0 > 0 && $0 < 100 ? $0 : nil }
        t.systemWatts = smc?.float("PSTR")
        t.adapterWatts = smc?.float("PDTR")
        return t
    }
}

/// A yes/no property of the kernel's power management, such as SleepDisabled or AppleClamshellState.
func powerFlag(_ name: String) -> Bool {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard root != 0 else { return false }
    defer { IOObjectRelease(root) }
    return IORegistryEntryCreateCFProperty(root, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
}
