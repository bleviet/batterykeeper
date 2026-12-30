#!/bin/zsh
# Builds build/BatteryKeeper.app and build/batterykeeper. Needs only the Xcode Command Line Tools.
set -euo pipefail
setopt no_bg_nice
cd "${0:A:h}"
mkdir -p build/cache
flags=(-swift-version 5 -O -wmo -target arm64-apple-macosx27.0 -module-cache-path build/cache)
core=(Sources/Core/*.swift)
app=build/BatteryKeeper.app

test_target() { swiftc $flags $core Tests/main.swift -o build/tests && build/tests; }
daemon_target() { swiftc $flags $core Sources/Daemon/*.swift -o build/batterykeeper && strip -x build/batterykeeper && codesign -fs - -i com.bleviet.batterykeeper.helper build/batterykeeper; }
app_target() {
  mkdir -p $app/Contents/MacOS
  cp Resources/Info.plist $app/Contents/Info.plist
  swiftc $flags $core Sources/App/*.swift -o $app/Contents/MacOS/BatteryKeeper
  strip -x $app/Contents/MacOS/BatteryKeeper
  codesign -fs - $app
}

# The three targets are independent, so build them side by side.
pids=()
test_target & pids+=$!
daemon_target & pids+=$!
[[ ${1:-} == --no-app ]] || { app_target & pids+=$!; }
for p in $pids; do wait $p; done
