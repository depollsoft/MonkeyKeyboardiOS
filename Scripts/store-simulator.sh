#!/usr/bin/env bash
# Devices shared by the App Store screenshot and video scripts.
create_simulator() {
  local type spec device runtime
  case "$1" in
    iphone) type="iPhone-18-Pro-Max" ;;
    medium) type="iPhone-18-Pro" ;;
    ipad) type="iPad-Pro-13-inch-M5-12GB" ;;
    duo) type="iPhone-Duo" ;;
    *) echo "Unknown device: $1" >&2; return 2 ;;
  esac
  # The newest runtime that can run this device.
  spec="$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
wanted = "com.apple.CoreSimulator.SimDeviceType." + sys.argv[1]
found = [
    (tuple(map(int, r["version"].split("."))), r["identifier"])
    for r in json.load(sys.stdin)["runtimes"]
    if r["isAvailable"] and any(d["identifier"] == wanted for d in r.get("supportedDeviceTypes", []))
]
if not found:
    sys.exit(f"No simulator runtime supports {sys.argv[1]}. Add one in Xcode > Settings > Components.")
print(wanted, max(found)[1])
' "$type")" || return 1
  read -r device runtime <<<"$spec"
  xcrun simctl create "MonkeyBoard Store $1" "$device" "$runtime"
}

# prepare_display <udid> <light|dark>
prepare_display() {
  local udid="$1" appearance="$2"
  if [[ "$(xcrun simctl ui "$udid" appearance)" != "$appearance" ]]; then
    # iOS 27 simulators keep showing the old appearance until they restart.
    xcrun simctl ui "$udid" appearance "$appearance"
    xcrun simctl shutdown "$udid"
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" >/dev/null
  fi
  xcrun simctl status_bar "$udid" override --time 9:41 --batteryState discharging --batteryLevel 100 \
    --wifiBars 3 --cellularBars 4 --cellularMode active
}
