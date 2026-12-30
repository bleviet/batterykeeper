import AppKit

/// bahonavi brand colors. Cyan informs, the orange-pink gradient marks what you can act on.
enum Palette {
    static let background = pair(0x050811, 0xE8ECF5)
    static let heading = pair(0xF3F6FC, 0x070A16)
    static let text = pair(0xD4DEEE, 0x0D1120)
    static let muted = pair(0x7A8FA8, 0x3D5370)
    static let accent = pair(0x00F2FE, 0x006EA3)
    static let accentDeep = pair(0x4FACFE, 0x005E9E)
    static let warm = pair(0xFFA751, 0xB06000)
    static let line = pair(0xFFFFFF, 0x000000, 0.10, 0.14)
    static let track = pair(0xFFFFFF, 0x000000, 0.10, 0.09)
    static let brand = rgb(0xFF512F)
    static let brand2 = rgb(0xDD2476)

    private static func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    private static func pair(_ dark: Int, _ light: Int, _ darkAlpha: CGFloat = 1, _ lightAlpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { a in
            a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark, darkAlpha) : rgb(light, lightAlpha)
        }
    }
}

/// Fills the whole popover, including its arrow.
final class BackgroundView: NSView {
    override func draw(_ dirty: NSRect) {
        Palette.background.setFill()
        bounds.fill()
    }
}

/// A switch in brand colors. NSButton supplies keyboard and VoiceOver behavior.
final class BrandSwitch: NSButton {
    init() {
        super.init(frame: .zero)
        setButtonType(.switch)
        title = ""
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 38, height: 22) }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11).fill() }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .switch }

    override func draw(_ dirty: NSRect) {
        let on = state == .on, alpha: CGFloat = isEnabled ? 1 : 0.4
        NSGraphicsContext.current?.cgContext.setAlpha(alpha)
        (on ? Palette.accent : Palette.track).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11).fill()
        (on ? Palette.background : Palette.muted).setFill()
        NSBezierPath(ovalIn: NSRect(x: on ? bounds.maxX - 19 : 3, y: 3, width: 16, height: 16)).fill()
    }
}

/// The one call to action, filled with the brand gradient.
final class BrandButton: NSButton {
    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 34) }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 17, yRadius: 17).fill() }

    override func draw(_ dirty: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: 17, yRadius: 17)
        if isEnabled {
            NSGradient(starting: Palette.brand, ending: Palette.brand2)?.draw(in: shape, angle: isFlipped ? 20 : -20)
            if isHighlighted { NSColor.black.withAlphaComponent(0.18).setFill(); shape.fill() }
        } else {
            Palette.track.setFill()
            shape.fill()
        }
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: isEnabled ? NSColor.white : Palette.muted,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}

/// A battery whose body is also the slider for the charge limit.
final class GaugeView: NSView {
    var percent = 0 { didSet { if percent != oldValue { changed() } } }
    var limit = 70 { didSet { if limit != oldValue { changed() } } }
    var warm = false { didSet { needsDisplay = true } }
    var enabled = true { didSet { needsDisplay = true; window?.invalidateCursorRects(for: self) } }
    /// Called while dragging (false) and when the value is final (true).
    var onChange: ((Int, Bool) -> Void)?
    private(set) var dragging = false

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 74) }
    override var acceptsFirstResponder: Bool { enabled }
    override var focusRingMaskBounds: NSRect { body }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: body, xRadius: 13, yRadius: 13).fill() }

    private var body: NSRect { NSRect(x: 0, y: 18, width: bounds.width - 7, height: 44) }
    private var inner: NSRect { body.insetBy(dx: 4, dy: 4) }
    private func x(_ p: Int) -> CGFloat { inner.minX + inner.width * CGFloat(p) / 100 }

    private func changed() {
        needsDisplay = true
        setAccessibilityValue(limit)
    }

    override func draw(_ dirty: NSRect) {
        Palette.track.setFill()
        NSBezierPath(roundedRect: body, xRadius: 13, yRadius: 13).fill()
        NSBezierPath(roundedRect: NSRect(x: body.maxX + 2.5, y: body.midY - 8, width: 4, height: 16), xRadius: 2, yRadius: 2).fill()

        // Charge
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: inner, xRadius: 9, yRadius: 9).addClip()
        let color = warm ? Palette.warm : Palette.accent
        let charge = NSRect(x: inner.minX, y: inner.minY, width: x(min(percent, limit)) - inner.minX, height: inner.height)
        NSGradient(starting: warm ? color : Palette.accentDeep, ending: color)?.draw(in: charge, angle: 0)
        if percent > limit { // Charge above the limit is on its way out.
            color.withAlphaComponent(0.35).setFill()
            NSRect(x: x(limit), y: inner.minY, width: x(percent) - x(limit), height: inner.height).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // Limit marker
        let mx = min(x(limit), inner.maxX - 1.5)
        let marker = NSRect(x: mx - 2.5, y: body.minY - 5, width: 5, height: body.height + 10)
        Palette.background.setFill() // Keeps the marker apart from the charge.
        NSBezierPath(roundedRect: marker.insetBy(dx: -2, dy: 0), xRadius: 4.5, yRadius: 4.5).fill()
        let shape = NSBezierPath(roundedRect: marker, xRadius: 2.5, yRadius: 2.5)
        if enabled {
            NSGradient(starting: Palette.brand, ending: Palette.brand2)?.draw(in: shape, angle: -90)
        } else {
            Palette.muted.setFill()
            shape.fill()
        }

        // Scale
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: Palette.muted,
        ]
        for p in stride(from: 50, through: 100, by: 10) {
            let s = NSAttributedString(string: "\(p)", attributes: style)
            let w = s.size().width
            s.draw(at: NSPoint(x: min(x(p) - w / 2, bounds.width - 7 - w), y: 0))
        }
    }

    override func resetCursorRects() { if enabled { addCursorRect(body, cursor: .resizeLeftRight) } }

    private func track(_ e: NSEvent, final: Bool) {
        let p = convert(e.locationInWindow, from: nil).x
        let raw = (p - inner.minX) / inner.width * 100
        set(Int(raw.rounded()), final: final)
    }

    private func set(_ value: Int, final: Bool) {
        let v = min(max(value, Settings.limitRange.lowerBound), Settings.limitRange.upperBound)
        if v != limit, v % 10 == 0 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default) }
        limit = v
        onChange?(v, final)
    }

    override func mouseDown(with e: NSEvent) {
        guard enabled else { return }
        dragging = true
        track(e, final: false)
    }
    override func mouseDragged(with e: NSEvent) { if dragging { track(e, final: false) } }
    override func mouseUp(with e: NSEvent) {
        guard dragging else { return }
        dragging = false
        track(e, final: true)
    }
    override func keyDown(with e: NSEvent) {
        switch e.specialKey {
        case .leftArrow, .downArrow: set(limit - 1, final: true)
        case .rightArrow, .upArrow: set(limit + 1, final: true)
        default: super.keyDown(with: e)
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { "Charge limit" }
    override func accessibilityValue() -> Any? { limit }
    override func isAccessibilityEnabled() -> Bool { enabled }
    override func accessibilityPerformIncrement() -> Bool { set(limit + 1, final: true); return true }
    override func accessibilityPerformDecrement() -> Bool { set(limit - 1, final: true); return true }
}

/// Charge over the last 24 hours. Gaps mean the Mac was asleep or off.
final class HistoryView: NSView {
    var samples: [Sample] = [] { didSet { if samples != oldValue { needsDisplay = true } } }
    var limit = 70 { didSet { if limit != oldValue { needsDisplay = true } } }
    var now = Date()

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 58) }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? {
        guard let lo = samples.map(\.p).min(), let hi = samples.map(\.p).max() else { return "No charge history yet" }
        return "Charge over the last 24 hours, between \(lo) and \(hi) percent"
    }

    override func draw(_ dirty: NSRect) {
        let plot = NSRect(x: 0, y: 14, width: bounds.width, height: bounds.height - 16)
        func y(_ p: Int) -> CGFloat { plot.minY + plot.height * CGFloat(p) / 100 }
        let end = now.timeIntervalSince1970, span = 86_400.0

        Palette.line.setFill()
        NSRect(x: 0, y: plot.minY, width: plot.width, height: 1).fill()

        var runs: [[NSPoint]] = []
        var last = -Double.infinity
        for s in samples where s.t > end - span {
            let pt = NSPoint(x: plot.width * CGFloat((s.t - (end - span)) / span), y: y(s.p))
            if s.t - last > 900 || runs.isEmpty { runs.append([]) }
            runs[runs.count - 1].append(pt)
            last = s.t
        }
        for run in runs {
            let line = NSBezierPath()
            line.move(to: run[0])
            run.dropFirst().forEach(line.line)
            if run.count == 1 { line.line(to: NSPoint(x: run[0].x + 1, y: run[0].y)) }
            let area = line.copy() as! NSBezierPath
            area.line(to: NSPoint(x: line.currentPoint.x, y: plot.minY))
            area.line(to: NSPoint(x: run[0].x, y: plot.minY))
            area.close()
            Palette.accent.withAlphaComponent(0.16).setFill()
            area.fill()
            line.lineWidth = 1.5
            line.lineJoinStyle = .round
            Palette.accent.setStroke()
            line.stroke()
        }

        if limit < 100 {
            let guide = NSBezierPath()
            guide.move(to: NSPoint(x: 0, y: y(limit)))
            guide.line(to: NSPoint(x: plot.width, y: y(limit)))
            guide.setLineDash([2, 3], count: 2, phase: 0)
            Palette.muted.setStroke()
            guide.stroke()
        }

        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: Palette.muted]
        NSAttributedString(string: "24 hours ago", attributes: style).draw(at: .zero)
        let label = NSAttributedString(string: "Now", attributes: style)
        label.draw(at: NSPoint(x: bounds.width - label.size().width, y: 0))
    }
}

func label(_ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = Palette.text) -> NSTextField {
    let l = NSTextField(labelWithString: "")
    l.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
    l.textColor = color
    l.lineBreakMode = .byTruncatingTail
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return l
}

/// A value above its caption.
final class Stat: NSStackView {
    private let value = label(15, .medium)

    init(_ caption: String) {
        super.init(frame: .zero)
        let c = label(11, .regular, Palette.muted)
        c.stringValue = caption
        orientation = .vertical
        alignment = .leading
        spacing = 1
        addArrangedSubview(value)
        addArrangedSubview(c)
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ text: String?, color: NSColor = Palette.text) {
        value.stringValue = text ?? "–"
        value.textColor = color
    }
}

/// A title, one line of explanation and a switch.
final class ToggleRow: NSStackView {
    let toggle = BrandSwitch()
    var onToggle: ((Bool) -> Void)?

    init(_ title: String, _ detail: String) {
        super.init(frame: .zero)
        let t = label(13), d = label(11, .regular, Palette.muted)
        t.stringValue = title
        d.stringValue = detail
        let text = NSStackView(views: [t, d])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        toggle.target = self
        toggle.action = #selector(flip)
        toggle.setAccessibilityLabel(title)
        toggle.setAccessibilityHelp(detail)
        addArrangedSubview(text)
        addArrangedSubview(NSView())
        addArrangedSubview(toggle)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func flip() { onToggle?(toggle.state == .on) }

    func set(_ on: Bool, enabled: Bool) {
        toggle.state = on ? .on : .off
        toggle.isEnabled = enabled
    }
}
