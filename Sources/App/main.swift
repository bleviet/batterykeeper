import AppKit
import IOKit.ps

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let io = DispatchQueue(label: "batterykeeper.io", qos: .userInitiated)
    private let lid = LidWatcher()
    private var popover: NSPopover?
    private var panel: PanelController?
    private var timer: Timer?
    private var smc: SMC?
    private var icon: (percent: Int, plugged: Bool)?

    func applicationDidFinishLaunching(_ n: Notification) {
        item.button?.target = self
        item.button?.action = #selector(toggle)
        refreshIcon()
        if CommandLine.arguments.contains("--open") { DispatchQueue.main.async { self.toggle() } }
        // While the panel is closed only this notification and the lid wake the app.
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            Unmanaged<AppDelegate>.fromOpaque(ctx!).takeUnretainedValue().refreshIcon()
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    private func refreshIcon() {
        guard let t = Telemetry.read(nil), icon == nil || icon! != (t.percent, t.plugged) else { return }
        icon = (t.percent, t.plugged)
        item.button?.image = statusIcon(percent: t.percent, plugged: t.plugged)
        item.button?.setAccessibilityLabel("BatteryKeeper, battery \(t.percent)%\(t.plugged ? ", plugged in" : "")")
    }

    @objc private func toggle() {
        if let popover { popover.performClose(nil); return }
        guard let button = item.button else { return }
        let panel = PanelController()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.hasFullSizeContent = true
        popover.contentViewController = panel
        popover.delegate = self
        self.panel = panel
        self.popover = popover
        smc = SMC()
        panel.onRequest = { [weak self] in self?.exchange($0) }
        _ = panel.view
        panel.update(send(Request("status")), Telemetry.read(smc) ?? Telemetry())
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.exchange(Request("status")) }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func popoverDidClose(_ n: Notification) {
        timer?.invalidate()
        timer = nil
        panel = nil
        popover = nil
        smc = nil
    }

    private func exchange(_ request: Request) {
        io.async { [weak self] in
            let status = send(request)
            DispatchQueue.main.async {
                guard let self, let panel = self.panel, let t = Telemetry.read(self.smc) else { return }
                panel.update(status, t)
            }
        }
    }
}

func statusIcon(percent: Int, plugged: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 25, height: 14), flipped: false) { _ in
        NSColor.black.set()
        let shell = NSBezierPath(roundedRect: NSRect(x: 0.75, y: 1.75, width: 20.5, height: 10.5), xRadius: 3.4, yRadius: 3.4)
        shell.lineWidth = 1.2
        shell.stroke()
        NSBezierPath(roundedRect: NSRect(x: 22.6, y: 5, width: 1.6, height: 4), xRadius: 0.8, yRadius: 0.8).fill()
        let w = 17.2 * CGFloat(percent) / 100
        NSBezierPath(roundedRect: NSRect(x: 2.4, y: 3.4, width: max(w, 2), height: 7.2), xRadius: 1.8, yRadius: 1.8).fill()
        if plugged { // A notch cut out of the middle: the battery is being held.
            let ctx = NSGraphicsContext.current!
            ctx.compositingOperation = .destinationOut
            NSRect(x: 9.2, y: 0, width: 3.6, height: 14).fill()
            ctx.compositingOperation = .sourceOver
            NSBezierPath(roundedRect: NSRect(x: 10.2, y: 0.5, width: 1.6, height: 13), xRadius: 0.8, yRadius: 0.8).fill()
        }
        return true
    }
    image.isTemplate = true
    return image
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments.dropFirst().first == "--snapshot" {
    snapshot(to: CommandLine.arguments[2])
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.run()
