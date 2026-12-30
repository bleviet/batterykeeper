import Foundation

/// What the user asked for. Persisted by the daemon.
struct Settings: Codable, Equatable {
    static let limitRange = 50...100

    var limit = 70
    var keepAwake = true
    var lidClosed = false
    var onBattery = false
    var heatGuard = true

    mutating func apply(_ r: Request) {
        if let v = r.limit { limit = min(max(v, Self.limitRange.lowerBound), Self.limitRange.upperBound) }
        if let v = r.keepAwake { keepAwake = v }
        if let v = r.lidClosed { lidClosed = v }
        if let v = r.onBattery { onBattery = v }
        if let v = r.heatGuard { heatGuard = v }
    }
}

extension Settings {
    /// Fields missing from an older state file keep their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        limit = try c.decodeIfPresent(Int.self, forKey: .limit) ?? limit
        keepAwake = try c.decodeIfPresent(Bool.self, forKey: .keepAwake) ?? keepAwake
        lidClosed = try c.decodeIfPresent(Bool.self, forKey: .lidClosed) ?? lidClosed
        onBattery = try c.decodeIfPresent(Bool.self, forKey: .onBattery) ?? onBattery
        heatGuard = try c.decodeIfPresent(Bool.self, forKey: .heatGuard) ?? heatGuard
    }
}

/// The part of the battery state that decisions depend on.
struct Reading {
    var percent: Int
    var plugged: Bool
    var temperature: Double?
}

/// Pure decision logic: no I/O and no clock, so all of it can be tested.
struct Policy: Codable, Equatable {
    static let hotAt = 38.0
    static let coolAt = 35.0
    /// Below this level charging matters more than temperature.
    static let heatFloor = 20
    /// On battery the Mac may sleep again at this charge, or at this temperature (it may be in a bag).
    static let batteryFloor = 20
    static let batteryTooHot = 45.0
    /// How long the Mac stays awake after losing power, so a short outage does not kill a CI job.
    static let outageGrace: TimeInterval = 10 * 60

    var topUp = false
    /// Charge level held while the battery is too warm.
    var heatHold: Int?
    var wasPlugged = false
    var unpluggedAt: Date?

    struct Decision: Equatable {
        /// 100 means no limit.
        var target: Int
        var awake: Bool
        var disableSleep: Bool
    }

    mutating func decide(_ s: Settings, _ r: Reading, now: Date) -> Decision {
        if r.plugged {
            unpluggedAt = nil
        } else if wasPlugged {
            unpluggedAt = now
            topUp = false
        }
        wasPlugged = r.plugged
        if r.percent >= 100 { topUp = false }

        if !s.heatGuard || !r.plugged || r.percent < Self.heatFloor {
            heatHold = nil
        } else if let t = r.temperature {
            if t >= Self.hotAt, heatHold == nil { heatHold = min(r.percent, 99) }
            if t <= Self.coolAt { heatHold = nil }
        }

        let wanted = topUp ? 100 : s.limit
        let inGrace = unpluggedAt.map { now.timeIntervalSince($0) < Self.outageGrace } ?? false
        let batteryOK = s.onBattery && r.percent > Self.batteryFloor && (r.temperature ?? 0) < Self.batteryTooHot
        let awake = s.keepAwake && (r.plugged || inGrace || batteryOK)
        return Decision(target: min(wanted, heatHold ?? 100),
                        awake: awake,
                        disableSleep: awake && s.lidClosed)
    }
}

struct Request: Codable {
    var cmd: String
    var limit: Int?
    var keepAwake: Bool?
    var lidClosed: Bool?
    var onBattery: Bool?
    var heatGuard: Bool?
    var topUp: Bool?

    init(_ cmd: String) { self.cmd = cmd }
}

struct Sample: Codable, Equatable {
    var t: Double
    var p: Int
    var plugged: Bool
}

struct Status: Codable {
    var settings = Settings()
    var topUp = false
    var heatHold: Int?
    var target = 100
    var awake = false
    var sleepDisabled = false
    /// The limit macOS itself reports as registered. nil when none is registered.
    var registered: Int?
    var error: String?
    var history: [Sample] = []
}

/// Finds the active manual charge limit in `pmset -g battlimit`, which prints one `{ key = value; }` row per policy.
func parseBattLimit(_ text: String) -> Int? {
    for row in text.components(separatedBy: "{").dropFirst() {
        var fields: [String: String] = [:]
        for pair in row.components(separatedBy: "}")[0].components(separatedBy: ";") {
            let kv = pair.components(separatedBy: "=").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if kv.count == 2 { fields[kv[0]] = kv[1].trimmingCharacters(in: ["\""]) }
        }
        if fields["chargeSocLimitReason"] == "manualChargeLimit", fields["Terminated"] != "1",
           let soc = fields["chargeSocLimitSoc"].flatMap(Int.init), (1...100).contains(soc) {
            return soc
        }
    }
    return nil
}
