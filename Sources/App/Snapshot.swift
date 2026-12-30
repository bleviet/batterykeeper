import AppKit

/// Renders the panel with sample data to PNG files, so the design can be checked without installing anything.
func snapshot(to directory: String) {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var holding = Status()
    holding.target = 70
    holding.registered = 70
    holding.awake = true
    holding.history = (0..<288).filter { !(90..<130).contains($0) }.map { i in
        let p = i < 90 ? 96 - i / 4 : min(70, 48 + (i - 130) / 2)
        return Sample(t: now.timeIntervalSince1970 - Double(287 - i) * 300, p: p, plugged: true)
    }
    var t = Telemetry()
    t.percent = 70; t.plugged = true; t.cycles = 269; t.health = 86
    t.temperature = 29.4; t.systemWatts = 8.3; t.adapterWatts = 9.1

    var hot = holding
    hot.heatHold = 58; hot.target = 58; hot.settings.lidClosed = true
    var hotT = t
    hotT.percent = 58; hotT.temperature = 38.6; hotT.systemWatts = 21.7; hotT.adapterWatts = 22.9

    var above = t
    above.percent = 92; above.batteryWatts = -6.2; above.adapterWatts = 0.1

    let cases: [(String, Status?, Telemetry)] = [("holding", holding, t), ("hot", hot, hotT), ("above", holding, above), ("nohelper", nil, t)]
    for (name, status, telemetry) in cases {
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let c = PanelController()
            let v = c.view
            c.update(status, telemetry, now: now)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: v.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            let backdrop = NSBox()
            backdrop.boxType = .custom
            backdrop.borderWidth = 0
            backdrop.fillColor = .windowBackgroundColor
            backdrop.contentViewMargins = .zero
            backdrop.contentView = v
            window.contentView = backdrop
            window.setContentSize(v.fittingSize)
            window.layoutIfNeeded()
            let size = backdrop.bounds.size
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
            rep.size = size
            backdrop.cacheDisplay(in: backdrop.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(directory)/\(name)-\(mode).png"))
        }
    }
}
