#!/bin/zsh
# Builds and installs BatteryKeeper. Run as yourself; it asks for your password for the root helper.
set -euo pipefail
cd "${0:A:h}"
[[ $EUID -ne 0 ]] || { echo "Run this without sudo."; exit 1; }
[[ $(sw_vers -productVersion) == 27.* && $(uname -m) == arm64 ]] || { echo "BatteryKeeper needs macOS 27 on Apple silicon."; exit 1; }

./build.sh

helper=/Library/PrivilegedHelperTools/com.bleviet.batterykeeper.helper
daemon=/Library/LaunchDaemons/com.bleviet.batterykeeper.helper.plist
agent=~/Library/LaunchAgents/com.bleviet.batterykeeper.plist
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cat > $tmp/daemon.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>Label</key><string>com.bleviet.batterykeeper.helper</string>
	<key>ProgramArguments</key><array><string>$helper</string><string>daemon</string><string>--owner</string><string>$UID</string></array>
	<key>RunAtLoad</key><true/>
	<key>KeepAlive</key><true/>
</dict></plist>
P
cat > $tmp/agent.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>Label</key><string>com.bleviet.batterykeeper</string>
	<key>ProgramArguments</key><array><string>/Applications/BatteryKeeper.app/Contents/MacOS/BatteryKeeper</string></array>
	<key>RunAtLoad</key><true/>
</dict></plist>
P
plutil -lint -s $tmp/daemon.plist $tmp/agent.plist

launchctl bootout gui/$UID/com.bleviet.batterykeeper 2>/dev/null || true
sudo launchctl bootout system/com.bleviet.batterykeeper.helper 2>/dev/null || true
sudo mkdir -p /Library/PrivilegedHelperTools /usr/local/bin "/Library/Application Support/BatteryKeeper"
sudo install -o root -g wheel -m 755 build/batterykeeper $helper
sudo install -o root -g wheel -m 644 $tmp/daemon.plist $daemon
sudo ln -sfn $helper /usr/local/bin/batterykeeper
sudo rm -rf /Applications/BatteryKeeper.app
sudo ditto build/BatteryKeeper.app /Applications/BatteryKeeper.app
sudo chown -R root:wheel /Applications/BatteryKeeper.app
mkdir -p ~/Library/LaunchAgents
install -m 644 $tmp/agent.plist $agent

# bootout finishes asynchronously, so a reinstall may need a moment.
for i in 1 2 3 4 5; do sudo launchctl bootstrap system $daemon 2>/dev/null && break; sleep 1; done
for i in 1 2 3 4 5; do launchctl bootstrap gui/$UID $agent 2>/dev/null && break; sleep 1; done
sleep 5
echo
$helper status
