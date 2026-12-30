#!/bin/zsh
# Removes BatteryKeeper and puts back the charge limit and sleep setting macOS had before.
set -uo pipefail
[[ $EUID -ne 0 ]] || { echo "Run this without sudo."; exit 1; }
helper=/Library/PrivilegedHelperTools/com.bleviet.batterykeeper.helper
launchctl bootout gui/$UID/com.bleviet.batterykeeper 2>/dev/null
sudo launchctl bootout system/com.bleviet.batterykeeper.helper 2>/dev/null
sleep 2
sudo $helper restore || { echo "Could not restore the original settings; nothing was removed."; exit 1; }
rm -f ~/Library/LaunchAgents/com.bleviet.batterykeeper.plist
sudo rm -f /Library/LaunchDaemons/com.bleviet.batterykeeper.helper.plist /usr/local/bin/batterykeeper $helper
sudo rm -rf /Applications/BatteryKeeper.app "/Library/Application Support/BatteryKeeper"
echo "BatteryKeeper is removed."
