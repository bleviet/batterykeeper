# BatteryKeeper for Mac

A small menu bar app that lets a MacBook run plugged in around the clock, for example as a CI node.

- Limits charging to 50–100%. Drag the marker on the battery.
- Keeps the Mac awake while plugged in, optionally with the lid closed and the display off, and for 10 minutes after power loss.
- Optionally stays awake on battery too, until 20% charge or 45 °C.
- Pauses charging while the battery is hot (38 °C, resumes at 35 °C).
- Charges to 100% once when you need it.
- Shows power flow, battery health and the last 24 hours.

Needs an Apple silicon MacBook on macOS 27 and the Xcode Command Line Tools.

    ./install.sh      # build and install, asks for your password
    ./uninstall.sh    # remove and restore the previous settings
    ./build.sh        # build and run the tests only

Everything also works over SSH: `batterykeeper status`, `batterykeeper limit 60`, `batterykeeper full`, `batterykeeper lid on`.

## How it works

On macOS 27 only Apple-signed code may pause charging. A root helper therefore sets macOS's own charge limit through
the preferences that PowerUIAgent reads, which also accept values below the 80% offered in System Settings. macOS
enforces the limit itself, including during sleep. These preferences are private, so a macOS update can break this;
the helper refuses to touch them on other major versions, and `batterykeeper status` shows the limit macOS really registered.

The helper listens on a local socket and answers only root and the user who installed it. It does no networking.
The app reads sensors only while its panel is open.

`BatteryKeeper --snapshot <folder>` renders the panel with sample data to PNG files.

The preference mechanism was learned from the open-source projects batt and ampere; no code was copied.

## License

[MIT](LICENSE)
