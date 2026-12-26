#!/usr/bin/env bash
# Captures, annotates and checks the App Store screenshots.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  cat <<'EOF'
Usage: Scripts/store-screenshots.sh [options]

Runs the practice keyboard on temporary simulators, then frames and annotates what it captured.
Uses a private clipboard and removes only the simulators it creates.

  --device <name>   medium (6.3"), iphone (6.9"), ipad or duo. Repeat to select multiple sizes.
                    The default is all four.
  --render-only     Change the design or copy without capturing again
  --only <text>     Render only files whose name contains <text>, such as 02_ or ipad
  --output <path>   Where to save (default: fastlane/screenshots/en-US)
  -h, --help        Show this help

The copy and design are in Scripts/render-store-screenshots.swift. What happens on screen is in
UITests/StoreScreenshots.swift. Raw captures stay in build/store-screenshots/raw-v2.

The iPhone Duo needs hingectl to fold its simulator. Set HINGECTL if it isn't in
~/.agents/skills/iphone-duo-simulator/scripts.
EOF
}

devices=()
render_only=0
only=""
output="fastlane/screenshots/en-US"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --device)
      [[ "${2:-}" =~ ^(medium|iphone|ipad|duo)$ ]] || { echo "Unknown device: ${2:-}" >&2; exit 2; }
      devices+=("$2"); shift 2 ;;
    --render-only) render_only=1; shift ;;
    --only) only="$2"; shift 2 ;;
    --output) output="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done
[[ ${#devices[@]} -gt 0 ]] || devices=(medium iphone ipad duo)

hingectl="${HINGECTL:-$HOME/.agents/skills/iphone-duo-simulator/scripts/hingectl}"
build="$PWD/build/store-screenshots"
# Older captures show different messages. Never put the new captions on them.
raw="$build/raw-v2"
logs="$build/logs"
work="$(mktemp -d "${TMPDIR:-/tmp}/monkeyboard-store.XXXXXX")"
mkdir -p "$raw" "$logs"

cleanup() {
  # Only the simulators this run created are listed here.
  if [[ -f "$work/simulators" ]]; then
    while read -r udid; do
      xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
      xcrun simctl delete "$udid" >/dev/null 2>&1 || true
    done <"$work/simulators"
  fi
  rm -rf "$work"
}
trap cleanup EXIT

light_themes="theme.light.iterm2-iterm2-solarized-light,theme.light.iterm2-catppuccin-latte"
dark_themes="theme.dark.iterm2-dracula,theme.dark.iterm2-gruvbox-dark,theme.dark.iterm2-nord"

source Scripts/store-simulator.sh

prepare() {
  local udid="$1"
  prepare_display "$@"
  # With Reduce Motion on, the keyboard keeps the whole swipe trail on screen until the finger lifts.
  xcrun simctl spawn "$udid" defaults write com.apple.Accessibility ReduceMotionEnabled -bool true
}

# fold <udid> <open|closed>
fold() {
  "$hingectl" "$1" "$2"
  sleep 5
}

# capture <device> <udid> <light|dark> <scenes>
capture() {
  local device="$1" udid="$2" appearance="$3" scenes="$4" attempt log
  # A busy Mac can drop a synthesized touch. Every scene checks its text, so that fails and retries.
  for attempt in 1 2 3; do
    log="$logs/$device-$appearance-${scenes%%,*}-$attempt.log"
    if TEST_RUNNER_MB_SCREENSHOT_DIR="$raw/$device" TEST_RUNNER_MB_SCREENSHOT_SCENES="$scenes" \
      xcodebuild test-without-building \
        -project MonkeyBoard.xcodeproj -scheme KeyboardUITests -derivedDataPath "$build/DerivedData" \
        -destination "platform=iOS Simulator,id=$udid" -parallel-testing-enabled NO \
        -collect-test-diagnostics never -resultBundlePath "$work/$device-$appearance-$RANDOM.xcresult" \
        -only-testing:KeyboardUITests/StoreScreenshots/testCapture >"$log" 2>&1; then
      echo "  $device: captured ${scenes//,/, }"
      return
    fi
    echo "  $device: attempt $attempt failed. $(grep -am1 'error:' "$log" | sed 's/.*error: //' || true)" >&2
  done
  echo "  $device: gave up. See $logs" >&2
  return 1
}

capture_device() {
  local device="$1" udid="$2"
  rm -rf "${raw:?}/$device"
  mkdir -p "$raw/$device"
  prepare "$udid" light
  case "$device" in
    iphone|medium)
      capture "$device" "$udid" light "symbols,swipe,autocorrect,dictation,onehanded,$light_themes"
      prepare "$udid" dark
      capture "$device" "$udid" dark "privacy,clipboard,$dark_themes"
      ;;
    ipad)
      capture ipad "$udid" light "symbols,swipe,autocorrect,dictation,$light_themes"
      prepare "$udid" dark
      capture ipad "$udid" dark "privacy,$dark_themes"
      ;;
    duo)
      fold "$udid" closed
      capture duo "$udid" light "folded"
      fold "$udid" open
      capture duo "$udid" light "unfolded,symbols,swipe,autocorrect,dictation,$light_themes"
      prepare "$udid" dark
      fold "$udid" open
      capture duo "$udid" dark "privacy,clipboard,$dark_themes"
      ;;
  esac
}

if [[ $render_only -eq 0 ]]; then
  if [[ " ${devices[*]} " == *" duo "* && ! -x "$hingectl" ]]; then
    echo "The iPhone Duo needs hingectl, which isn't at $hingectl." >&2
    echo "Set HINGECTL, or choose devices with --device medium --device iphone --device ipad." >&2
    exit 1
  fi
  echo "==> Building"
  xcodebuild -project MonkeyBoard.xcodeproj -scheme KeyboardUITests -derivedDataPath "$build/DerivedData" \
    -destination 'generic/platform=iOS Simulator' ARCHS="$(uname -m)" COMPILER_INDEX_STORE_ENABLE=NO \
    -quiet build-for-testing >"$logs/build.log" 2>&1 || { grep 'error:' "$logs/build.log" >&2; exit 1; }

  echo "==> Starting simulators"
  udids=()
  for device in "${devices[@]}"; do
    udid="$(create_simulator "$device")"
    echo "$udid" >>"$work/simulators"
    udids+=("$udid")
    # First boots are heavy, so take them one at a time.
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" >/dev/null
  done

  echo "==> Capturing"
  jobs=()
  for index in "${!devices[@]}"; do
    capture_device "${devices[$index]}" "${udids[$index]}" &
    jobs+=("$!")
  done
  failed=0
  for job in "${jobs[@]}"; do wait "$job" || failed=1; done
  [[ $failed -eq 0 ]] || exit 1
fi

echo "==> Rendering"
xcrun swiftc -O -swift-version 5 -parse-as-library Scripts/render-store-screenshots.swift -o "$work/render"
# A run for some devices, or some images, only has to produce those.
expected=()
for device in "${devices[@]}"; do
  case "$device" in
    medium) name="iphone_6_3" ;;
    iphone) name="iphone_6_9" ;;
    ipad) name="ipad_13" ;;
    duo) name="iphone_duo" ;;
  esac
  "$work/render" "$raw" "$output" App/AppIcon.icon/Assets/monkey.svg "$name" "$only"
  expected+=(--device "$name")
done
[[ -z "$only" ]] || expected=(--partial)

python3 Scripts/check-store-screenshots.py "$output" "${expected[@]}"
