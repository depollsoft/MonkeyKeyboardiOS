#!/usr/bin/env bash
# Record the practice keyboard on disposable simulators, then compose the two store slots and ad.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/store-simulator.sh

usage() {
  cat <<'EOF'
Usage: Scripts/store-previews.sh [--device iphone|ipad] [--render-only | --check]

Default: capture and render both devices. The iPhone also produces the portrait promo.
  --render-only  Reuse the recordings under build/store-preview/raw
  --check        Check the finished videos without building or capturing

Checking requires Python 3, ffmpeg and ffprobe. Rendering also needs Pillow and libx264.
Capture needs Xcode and simulators for iPhone 18 Pro Max and iPad Pro 13-inch (M5).
EOF
}

mode=capture
devices=(iphone ipad)
slots=(iphone ipad promo)
while [[ $# -gt 0 ]]; do
  case "$1" in
    --device)
      case "${2:-}" in
        iphone) devices=(iphone); slots=(iphone promo) ;;
        ipad) devices=(ipad); slots=(ipad) ;;
        *) usage >&2; exit 2 ;;
      esac
      shift 2 ;;
    --check|--render-only)
      [[ "$mode" == capture ]] || { usage >&2; exit 2; }
      mode="$1"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

for tool in python3 ffmpeg ffprobe; do
  command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 1; }
done
if [[ "$mode" == --check ]]; then
  exec python3 Scripts/render-store-previews.py --check "${slots[@]}"
fi

python3 -c 'import PIL' || { echo "Install Pillow for python3 first." >&2; exit 1; }
build="$PWD/build/store-preview"
mkdir -p "$build"
udid=""
cleanup() {
  if [[ -n "$udid" ]]; then
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid"
    udid=""
  fi
}
trap cleanup EXIT

capture() {
  local device="$1" appearance="$2" attempt
  shift 2
  prepare_display "$udid" "$appearance"
  # Busy simulators occasionally drop input. A failed assertion invalidates the whole take.
  for attempt in 1 2; do
    echo "==> $device in $appearance mode, take $attempt"
    if python3 Scripts/record-store-preview.py "$udid" "$build/raw/$device" "$@"; then
      return 0
    fi
  done
  return 1
}

if [[ "$mode" == capture ]]; then
  xcodebuild -project MonkeyBoard.xcodeproj -scheme KeyboardUITests -derivedDataPath "$build/DerivedData" \
    -destination 'generic/platform=iOS Simulator' ARCHS="$(uname -m)" COMPILER_INDEX_STORE_ENABLE=NO \
    -quiet build-for-testing >"$build/build.log" 2>&1 || { tail -40 "$build/build.log" >&2; exit 1; }

  for device in "${devices[@]}"; do
    udid="$(create_simulator "$device")"
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" >/dev/null
    capture "$device" light symbols swipe correction day
    capture "$device" dark layout cleanup dusk night
    cleanup
  done
fi
python3 Scripts/render-store-previews.py "${slots[@]}"
