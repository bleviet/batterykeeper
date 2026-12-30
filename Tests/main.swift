import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failures += 1; print("FAIL line \(line): \(what)") }
}
let t0 = Date(timeIntervalSince1970: 1_000_000)
func r(_ p: Int, _ plugged: Bool = true, _ temp: Double? = 25) -> Reading { Reading(percent: p, plugged: plugged, temperature: temp) }

do { // limit
    var p = Policy()
    check(p.decide(Settings(), r(40), now: t0).target == 70, "default limit")
}
do { // top-up ends at 100 and on unplug, but may be requested while unplugged
    var p = Policy(); let s = Settings()
    p.topUp = true
    check(p.decide(s, r(60, false), now: t0).target == 100, "top-up survives being requested on battery")
    check(p.decide(s, r(60), now: t0).target == 100, "top-up while charging")
    check(p.decide(s, r(100), now: t0).target == 70, "top-up ends when full")
    p.topUp = true
    _ = p.decide(s, r(80), now: t0)
    check(p.decide(s, r(80, false), now: t0).target == 70, "top-up ends on unplug")
}
do { // heat with hysteresis
    var p = Policy(); var s = Settings()
    check(p.decide(s, r(50, true, 38), now: t0).target == 50, "hot pauses at current level")
    check(p.decide(s, r(49, true, 36), now: t0).target == 50, "hold is stable between thresholds")
    check(p.decide(s, r(49, true, nil), now: t0).target == 50, "missing sensor keeps the hold")
    check(p.decide(s, r(49, true, 35), now: t0).target == 70, "resumes when cool")
    check(p.decide(s, r(90, true, 40), now: t0).target == 70, "hot above limit never raises the target")
    p = Policy()
    check(p.decide(s, r(10, true, 40), now: t0).target == 70, "nearly empty battery always charges")
    p.topUp = true
    check(p.decide(s, r(60, true, 40), now: t0).target == 60, "heat beats top-up")
    s.heatGuard = false
    check(p.decide(s, r(60, true, 40), now: t0).target == 100, "heat guard off")
}
do { // awake and outage grace
    var p = Policy(); var s = Settings()
    check(!p.decide(s, r(60, false), now: t0).awake, "no awake when started on battery")
    check(p.decide(s, r(60), now: t0).awake, "awake on power")
    check(!p.decide(s, r(60), now: t0).disableSleep, "lid sleep untouched by default")
    s.lidClosed = true
    check(p.decide(s, r(60), now: t0).disableSleep, "lid mode")
    check(p.decide(s, r(60, false), now: t0).disableSleep, "outage grace starts")
    check(p.decide(s, r(60, false), now: t0 + 599).awake, "outage grace holds")
    let after = p.decide(s, r(60, false), now: t0 + 600)
    check(!after.awake && !after.disableSleep, "outage grace ends")
    s.keepAwake = false
    check(!p.decide(s, r(60), now: t0).disableSleep, "lid mode needs keep awake")
}
do { // on battery
    var p = Policy(); var s = Settings()
    s.lidClosed = true; s.onBattery = true
    let d = p.decide(s, r(60, false), now: t0)
    check(d.awake && d.disableSleep, "lid closed on battery")
    check(p.decide(s, r(21, false), now: t0 + 9999).awake, "awake above the floor")
    check(!p.decide(s, r(20, false), now: t0).disableSleep, "sleeps at the floor")
    check(!p.decide(s, r(60, false, 45), now: t0).disableSleep, "sleeps when too hot")
    check(p.decide(s, r(60, false, nil), now: t0).awake, "missing sensor does not end it")
    let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"limit":60,"keepAwake":true,"lidClosed":true,"heatGuard":false}"#.utf8))
    check(old.limit == 60 && old.lidClosed && !old.heatGuard && !old.onBattery, "older state file")
}
do { // requests
    var s = Settings(); var q = Request("set")
    q.limit = 5; s.apply(q); check(s.limit == 50, "clamps low")
    q.limit = 900; s.apply(q); check(s.limit == 100, "clamps high")
    check(s.keepAwake, "absent fields stay")
}
do { // pmset
    let row = "{ Terminated = 0; chargeSocLimitDrain = 1; chargeSocLimitOwner = 123; chargeSocLimitReason = manualChargeLimit; chargeSocLimitSoc = 55; }"
    check(parseBattLimit("Battery level limits:\n(\n\(row)\n)") == 55, "registered")
    check(parseBattLimit("No battery level limits set\n") == nil, "none")
    check(parseBattLimit("Battery level limits: (\(row.replacingOccurrences(of: "Terminated = 0", with: "Terminated = 1")))") == nil, "terminated")
    check(parseBattLimit("Battery level limits: (\(row.replacingOccurrences(of: "manual", with: "other")), \(row))") == 55, "skips other policies")
}
print(failures == 0 ? "All tests passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
