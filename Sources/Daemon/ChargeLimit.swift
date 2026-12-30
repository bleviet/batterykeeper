import Foundation
import notify

/// Steers macOS's own charge limit.
///
/// On macOS 27 only Apple-signed code may pause charging. PowerUIAgent does that for the System Settings limit and
/// reads its target from root's preferences, which accept values below the 80% that System Settings offers.
enum ChargeLimit {
    private static let domain = "com.apple.smartcharging.topoffprotection" as CFString
    private static let stateKey = "MCLFeatureState" as CFString
    private static let limitKey = "mclLimitValue" as CFString

    struct Saved: Codable, Equatable {
        var state: Int?
        var limit: Int?
    }

    static var supported: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 }

    static func read() -> Saved {
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        func int(_ key: CFString) -> Int? {
            (CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? NSNumber)?.intValue
        }
        return Saved(state: int(stateKey), limit: int(limitKey))
    }

    static func write(_ saved: Saved) -> Bool {
        func set(_ key: CFString, _ value: Int?) {
            CFPreferencesSetValue(key, value.map { $0 as CFNumber }, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        set(stateKey, saved.state)
        set(limitKey, saved.limit)
        return CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            && notify_post("com.apple.smartcharging.defaultschanged") == UInt32(NOTIFY_STATUS_OK)
    }

    static func preferences(for target: Int) -> Saved {
        target >= 100 ? Saved(state: 0, limit: nil) : Saved(state: 1, limit: target)
    }

    /// True while the user's one-time "charge to full" from the macOS battery menu is running.
    static var systemFullCharge: Bool {
        var token: Int32 = 0
        guard notify_register_check("com.apple.system.powersources.chargingtofulloverride", &token) == UInt32(NOTIFY_STATUS_OK)
        else { return false }
        defer { notify_cancel(token) }
        var state: UInt64 = 0
        return notify_get_state(token, &state) == UInt32(NOTIFY_STATUS_OK) && state != 0
    }

    /// The limit powerd is really enforcing.
    static func registered() -> Int? {
        run("/usr/bin/pmset", ["-g", "battlimit"]).flatMap(parseBattLimit)
    }

    /// Asks PowerUIAgent for a regular 80% limit, which wakes the feature up if it was never used on this Mac.
    static func activateFeature() {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW) != nil,
              let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type else { return }
        let initSel = NSSelectorFromString("initWithClientName:")
        let setSel = NSSelectorFromString("setMCLLimit:error:")
        guard cls.instancesRespond(to: initSel), cls.instancesRespond(to: setSel),
              let raw = (cls as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject,
              let client = raw.perform(initSel, with: "batterykeeper")?.takeUnretainedValue() as? NSObject
        else { return }
        typealias SetLimit = @convention(c) (AnyObject, Selector, UInt8, UnsafeMutablePointer<NSError?>?) -> Bool
        _ = unsafeBitCast(client.method(for: setSel), to: SetLimit.self)(client, setSel, 80, nil)
    }
}

@discardableResult
func run(_ path: String, _ args: [String]) -> String? {
    let p = Process()
    let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
}
