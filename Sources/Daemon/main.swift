import Foundation

let usage = """
usage: batterykeeper [command]
  status               show battery, limit and sleep state (default)
  limit <50-100>       set the charge limit; 100 turns it off
  full | full off      charge to 100% once, or cancel that
  awake on|off         stay awake while plugged in
  lid on|off           stay awake with the lid closed too
  battery on|off       stay awake on battery too, down to 20%
  heat on|off          pause charging while the battery is hot
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func onOff(_ s: String?) -> Bool {
    switch s {
    case "on": return true
    case "off": return false
    default: fail(usage)
    }
}

func show(_ s: Status) {
    func yes(_ b: Bool) -> String { b ? "on" : "off" }
    if let t = Telemetry.read(SMC()) {
        let temp = t.temperature.map { String(format: ", %.1f °C", $0) } ?? ""
        print("Battery      \(t.percent)%, \(t.plugged ? "plugged in" : "on battery")\(temp)")
    }
    print("Limit        \(s.settings.limit)%\(s.topUp ? " (charging to full once)" : "")")
    print("macOS limit  \(s.registered.map { "\($0)%" } ?? "none registered")")
    print("Stay awake   \(yes(s.settings.keepAwake)), active now: \(yes(s.awake))")
    print("Lid closed   \(yes(s.settings.lidClosed)), active now: \(yes(s.sleepDisabled))")
    print("On battery   \(yes(s.settings.onBattery)), down to \(Policy.batteryFloor)%")
    print("Heat pause   \(yes(s.settings.heatGuard))\(s.heatHold.map { ", holding at \($0)%" } ?? "")")
    if let e = s.error { print("Problem      \(e)") }
}

let args = Array(CommandLine.arguments.dropFirst())
var request = Request("set")
switch args.first ?? "status" {
case "daemon":
    guard geteuid() == 0, args.count == 3, args[1] == "--owner", let owner = uid_t(args[2]) else {
        fail("batterykeeper: the daemon is started by launchd")
    }
    Daemon(owner: owner).start()
case "restore":
    guard geteuid() == 0 else { fail("batterykeeper: restore needs root") }
    Daemon.restore()
    exit(0)
case "status":
    request = Request("status")
case "limit":
    guard args.count == 2, let n = Int(args[1]), Settings.limitRange.contains(n) else { fail(usage) }
    request.limit = n
case "full": request.topUp = args.count > 1 ? onOff(args[1]) : true
case "awake": request.keepAwake = onOff(args.dropFirst().first)
case "lid": request.lidClosed = onOff(args.dropFirst().first)
case "battery": request.onBattery = onOff(args.dropFirst().first)
case "heat": request.heatGuard = onOff(args.dropFirst().first)
default: fail(usage)
}
guard let reply = send(request) else { fail("batterykeeper: the helper is not running or refused this user") }
show(reply)
