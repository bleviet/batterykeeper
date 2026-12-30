import AppKit

/// Everything inside the popover. Exists only while the popover is open.
final class PanelController: NSViewController {
    static let width: CGFloat = 332

    private let percent = label(40, .semibold, Palette.heading)
    private let headline = label(13, .medium, Palette.heading)
    private let detail = label(12, .regular, Palette.muted)
    private let gauge = GaugeView()
    private let adapter = Stat("From adapter"), system = Stat("Mac uses"), battery = Stat("Battery")
    private let history = HistoryView()
    private let awake = ToggleRow("Stay awake", "While plugged in, plus 10 min on battery")
    private let lid = ToggleRow("Even with the lid closed", "Leave space around the Mac for airflow")
    private let mobile = ToggleRow("Even on battery", "Until 20% charge or 45 °C")
    private let heat = ToggleRow("Pause charging when hot", "From 38 °C until the battery is back at 35 °C")
    private let full = BrandButton()
    private let facts = label(11, .regular, Palette.muted)
    private var status: Status?
    private var telemetry = Telemetry()

    var onRequest: ((Request) -> Void)?

    override func loadView() {
        let head = NSStackView(views: [percent, stack([headline, detail], spacing: 2)])
        head.spacing = 14
        percent.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stats = NSStackView(views: [adapter, system, battery])
        stats.distribution = .fillEqually

        full.target = self
        full.action = #selector(toggleFull)

        let quit = NSButton(title: "Quit", target: NSApp, action: #selector(NSApplication.terminate(_:)))
        quit.isBordered = false
        quit.font = .systemFont(ofSize: 11)
        quit.contentTintColor = Palette.muted
        quit.toolTip = "Closes the menu bar item. The limit stays active."
        let footer = NSStackView(views: [facts, NSView(), quit])

        let root = stack([head, gauge, stats, history, stack([awake, lid, mobile, heat], spacing: 12), full, footer], spacing: 18)
        root.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 14, right: 18)
        root.setCustomSpacing(12, after: head)
        root.setCustomSpacing(12, after: full)
        for v in root.arrangedSubviews { v.widthAnchor.constraint(equalToConstant: Self.width - 36).isActive = true }
        for v in [awake, lid, mobile, heat] { v.widthAnchor.constraint(equalToConstant: Self.width - 36).isActive = true }
        root.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        let background = BackgroundView()
        background.addSubview(root)
        root.translatesAutoresizingMaskIntoConstraints = false
        let safe = background.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: safe.topAnchor), root.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: safe.leadingAnchor), root.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
        ])
        view = background

        gauge.onChange = { [unowned self] value, final in
            history.limit = value
            describe()
            if final { send { $0.limit = value } }
        }
        awake.onToggle = { [unowned self] on in send { $0.keepAwake = on } }
        lid.onToggle = { [unowned self] on in send { $0.lidClosed = on } }
        mobile.onToggle = { [unowned self] on in send { $0.onBattery = on } }
        heat.onToggle = { [unowned self] on in send { $0.heatGuard = on } }
    }

    private func stack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        return s
    }

    private func send(_ fill: (inout Request) -> Void) {
        var r = Request("set")
        fill(&r)
        onRequest?(r)
    }

    @objc private func toggleFull() { send { $0.topUp = !(status?.topUp ?? false) } }

    func update(_ status: Status?, _ t: Telemetry, now: Date = Date()) {
        self.status = status
        telemetry = t
        let s = status?.settings ?? Settings()
        let connected = status != nil

        percent.stringValue = "\(t.percent)%"
        gauge.percent = t.percent
        gauge.enabled = connected
        if !gauge.dragging { gauge.limit = s.limit }
        gauge.warm = status?.heatHold != nil
        history.now = now
        history.limit = gauge.limit
        history.samples = status?.history ?? []

        func watts(_ w: Double?) -> String? { w.map { String(format: "%.1f W", abs($0) < 0.05 ? 0 : $0) } }
        adapter.set(t.plugged ? watts(t.adapterWatts) : "Unplugged")
        system.set(watts(t.systemWatts))
        battery.set((t.batteryWatts > 0.05 ? "+" : "") + watts(t.batteryWatts)!)

        awake.set(s.keepAwake, enabled: connected)
        lid.set(s.lidClosed && s.keepAwake, enabled: connected && s.keepAwake)
        mobile.set(s.onBattery && s.keepAwake, enabled: connected && s.keepAwake)
        heat.set(s.heatGuard, enabled: connected)
        full.title = status?.topUp == true ? "Stop charging to 100%" : "Charge to 100% once"
        full.isEnabled = connected && (status?.topUp == true || (t.percent < 100 && s.limit < 100))

        facts.stringValue = [
            t.temperature.map { String(format: "%.0f °C", $0) },
            t.health.map { "\($0)% health" },
            "\(t.cycles) cycles",
        ].compactMap { $0 }.joined(separator: "   ")
        describe()
    }

    private func describe() {
        let limit = gauge.limit
        headline.textColor = Palette.heading
        guard let s = status else {
            headline.stringValue = "Helper not running"
            detail.stringValue = "Run install.sh to set it up"
            return
        }
        if let error = s.error {
            headline.stringValue = "Needs attention"
            headline.textColor = Palette.warm
            detail.stringValue = error
            return
        }
        let t = telemetry
        if !t.plugged {
            headline.stringValue = "On battery"
        } else if s.heatHold != nil {
            headline.stringValue = "Cooling down"
        } else if t.charging {
            headline.stringValue = s.topUp ? "Charging to 100%" : "Charging"
        } else if t.percent > limit, t.batteryWatts < -0.5 {
            headline.stringValue = "Easing down to \(limit)%"
        } else {
            headline.stringValue = "Holding"
        }
        if gauge.dragging || s.topUp || s.heatHold != nil || limit == 100 {
            detail.stringValue = limit == 100 ? "No charge limit" : "Limit \(limit)%"
        } else if s.registered == s.target {
            detail.stringValue = "Limit \(limit)%, active in macOS"
        } else {
            detail.stringValue = "Limit \(limit)%, waiting for macOS"
        }
    }
}
