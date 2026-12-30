import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

final class Daemon {
    private struct Stored: Codable {
        var settings = Settings()
        var policy = Policy()
        /// The charge limit macOS had before BatteryKeeper first changed it.
        var original: ChargeLimit.Saved?
        /// True while BatteryKeeper is the one that turned lid-close sleep off.
        var ownsDisableSleep = false
    }

    static let directory = "/Library/Application Support/BatteryKeeper"
    private static let file = URL(fileURLWithPath: directory + "/state.json")
    private static let maxSamples = 288 // 24 h at 5 min

    private let owner: uid_t
    private let smc = SMC()
    private var stored = Stored()
    private var status = Status()
    private var assertion: IOPMAssertionID = 0
    private var lastVerified = Date.distantPast
    private var activated = false
    private var sources: [Any] = []

    init(owner: uid_t) {
        self.owner = owner
        if let data = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Stored.self, from: data) {
            stored = s
        }
    }

    // MARK: State file

    private func save() {
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: Self.file, options: .atomic)
    }

    /// Puts macOS back the way it was. Used by the uninstaller after the daemon has stopped.
    static func restore() {
        guard let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        if let original = s.original { _ = ChargeLimit.write(original) }
        if s.ownsDisableSleep { run("/usr/bin/pmset", ["-a", "disablesleep", "0"]) }
    }

    // MARK: Control loop

    func tick(now: Date = Date()) {
        guard let t = Telemetry.read(smc) else {
            status.error = "No battery found"
            return
        }
        let before = stored.policy
        let d = stored.policy.decide(stored.settings, t.reading, now: now)
        if stored.policy != before { save() }

        status.error = nil
        status.target = d.target // verify() compares against it.
        applyLimit(d.target, now: now)
        applyAwake(d)

        status.settings = stored.settings
        status.topUp = stored.policy.topUp
        status.heatHold = stored.policy.heatHold
        status.awake = d.awake

        if now.timeIntervalSince1970 - (status.history.last?.t ?? 0) >= 295 {
            status.history.append(Sample(t: now.timeIntervalSince1970, p: t.percent, plugged: t.plugged))
            if status.history.count > Self.maxSamples { status.history.removeFirst() }
        }
    }

    private func applyLimit(_ target: Int, now: Date) {
        guard ChargeLimit.supported else {
            status.error = "Charge control needs macOS 27"
            return
        }
        let current = ChargeLimit.read()
        if stored.original == nil {
            stored.original = current
            save()
        }
        // Leave the user's one-time full charge from the macOS menu alone.
        if current.state == 2, ChargeLimit.systemFullCharge { return }

        let wanted = ChargeLimit.preferences(for: target)
        let changed = (current.state ?? 0) != wanted.state || (target < 100 && current.limit != wanted.limit)
        if changed {
            guard ChargeLimit.write(wanted) else {
                status.error = "macOS did not accept the charge limit"
                return
            }
            // PowerUIAgent registers the limit asynchronously, so check again shortly.
            lastVerified = .distantPast
            for delay in [3.0, 20.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.verify(target) }
            }
        } else if status.registered != wanted.limit || now.timeIntervalSince(lastVerified) > 300 {
            // macOS can take minutes to register a limit, for example until the charger is connected.
            verify(target)
        }
    }

    private func verify(_ target: Int) {
        guard status.target == target else { return }
        lastVerified = Date()
        status.registered = ChargeLimit.registered()
        if target < 100, status.registered == nil, !activated {
            activated = true
            ChargeLimit.activateFeature()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.tick() }
        }
    }

    private func applyAwake(_ d: Policy.Decision) {
        if d.awake, assertion == 0 {
            let r = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "BatteryKeeper keeps this Mac awake" as CFString, &assertion)
            if r != kIOReturnSuccess {
                assertion = 0
                status.error = "Could not keep the Mac awake"
            }
        } else if !d.awake, assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }

        let disabled = Self.sleepDisabled
        if d.disableSleep, !disabled {
            stored.ownsDisableSleep = true
            save() // Before the change, so a crash cannot leave it on unowned.
            run("/usr/bin/pmset", ["-a", "disablesleep", "1"])
        } else if !d.disableSleep, stored.ownsDisableSleep {
            if disabled { run("/usr/bin/pmset", ["-a", "disablesleep", "0"]) }
            stored.ownsDisableSleep = false
            save()
        }
        status.sleepDisabled = Self.sleepDisabled
        if d.disableSleep, !status.sleepDisabled { status.error = "macOS did not disable lid sleep" }
    }

    private static var sleepDisabled: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "SleepDisabled" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool ?? false
    }

    // MARK: Requests

    private func handle(_ r: Request) -> Status {
        switch r.cmd {
        case "set":
            stored.settings.apply(r)
            if let v = r.topUp { stored.policy.topUp = v }
            save()
            tick()
        default:
            break
        }
        return status
    }

    private func serve(_ listener: Int32) {
        let fd = accept(listener, nil, nil)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == 0 || uid == owner else { return }
        // The listener is non-blocking and accepted sockets inherit that; timeouts need a blocking socket.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
        setTimeouts(fd, seconds: 1)
        guard let line = readLine(fd, limit: 4096),
              let request = try? JSONDecoder().decode(Request.self, from: line),
              var reply = try? JSONEncoder().encode(handle(request)) else { return }
        reply.append(0x0A)
        writeAll(fd, reply)
    }

    func start() -> Never {
        unlink(socketPath)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0, withSocketAddress(socketPath, { bind(listener, $0, $1) }) == 0, listen(listener, 8) == 0 else {
            FileHandle.standardError.write(Data("batterykeeper: cannot open \(socketPath)\n".utf8))
            exit(1)
        }
        // Anyone may connect, but only root and the owner are answered (see serve).
        chmod(socketPath, 0o666)
        _ = fcntl(listener, F_SETFL, fcntl(listener, F_GETFL) | O_NONBLOCK)
        let accepting = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .main)
        accepting.setEventHandler { [unowned self] in serve(listener) }
        accepting.resume()

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: 60, leeway: .seconds(10))
        timer.setEventHandler { [unowned self] in tick() }
        timer.resume()

        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { [unowned self] in
            // Never leave lid sleep disabled with nobody watching. The charge limit stays.
            applyAwake(Policy.Decision(target: status.target, awake: false, disableSleep: false))
            unlink(socketPath)
            exit(0)
        }
        term.resume()

        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            Unmanaged<Daemon>.fromOpaque(ctx!).takeUnretainedValue().tick()
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
        sources = [accepting, timer, term]
        withExtendedLifetime(self) { RunLoop.main.run() }
        exit(0)
    }
}
