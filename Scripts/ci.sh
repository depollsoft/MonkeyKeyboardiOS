#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  cat <<'EOF'
Usage: Scripts/ci.sh [options]

Modes (combine any; default with no mode flags runs --unit --ui --archive):
  --delivery               Validate fastlane Ruby files, scripts, and plists
  --unit                   Build and run KeyboardTests on an iPhone simulator
  --unit-catalyst          Build and run KeyboardTests natively on Mac Catalyst (parallel, no simulator)
  --ui                     Build and run KeyboardUITests on an iPhone simulator
  --archive                Build and verify an unsigned Release iOS archive

Options:
  --only-testing <spec>    Pass -only-testing:<spec> to test runs (repeatable)
  --skip-testing <spec>    Pass -skip-testing:<spec> to test runs (repeatable)
  --derived-data <path>    Override DerivedData (local test-only runs reuse build/ci/DerivedData)
  --module-cache <path>    Clang module cache path (CLANG_MODULE_CACHE_PATH)
  --result-bundle <path>   Explicit .xcresult path (when running one test mode)
  --archive-path <path>    Explicit .xcarchive path (default: temp directory)
  --ci-archive             Use DEBUG_INFORMATION_FORMAT=dwarf and SWIFT_COMPILATION_MODE=singlefile
  --retry-ui <count>       Retry failing UI tests up to <count> iterations (default: 1)
  --unit-opt <level>       Override SWIFT_OPTIMIZATION_LEVEL for unit tests (e.g. -O)
  -h, --help               Show this help
EOF
}

run_delivery=0
run_unit=0
run_unit_catalyst=0
run_ui=0
run_archive=0
ci_archive="${MB_CI_FAST_ARCHIVE:-0}"
retry_ui="${MB_UI_TEST_ITERATIONS:-1}"
unit_opt="${MB_UNIT_SWIFT_OPT:-}"
derived_data=""
module_cache="${MB_MODULE_CACHE_DIR:-}"
result_bundle=""
archive_path=""
only_testing=()
skip_testing=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --delivery) run_delivery=1; shift ;;
    --unit) run_unit=1; shift ;;
    --unit-catalyst) run_unit_catalyst=1; shift ;;
    --ui) run_ui=1; shift ;;
    --archive) run_archive=1; shift ;;
    --only-testing) only_testing+=("$2"); shift 2 ;;
    --skip-testing) skip_testing+=("$2"); shift 2 ;;
    --derived-data) derived_data="$2"; shift 2 ;;
    --module-cache) module_cache="$2"; shift 2 ;;
    --result-bundle) result_bundle="$2"; shift 2 ;;
    --archive-path) archive_path="$2"; shift 2 ;;
    --ci-archive) ci_archive=1; shift ;;
    --retry-ui) retry_ui="$2"; shift 2 ;;
    --unit-opt) unit_opt="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ $run_delivery -eq 0 && $run_unit -eq 0 && $run_unit_catalyst -eq 0 && $run_ui -eq 0 && $run_archive -eq 0 ]]; then
  run_unit=1
  run_ui=1
  run_archive=1
fi

if [[ -n "${DEVELOPER_DIR:-}" && ! -d "$DEVELOPER_DIR" ]]; then
  echo "::warning::Configured DEVELOPER_DIR ($DEVELOPER_DIR) does not exist; falling back to system default Xcode." >&2
  unset DEVELOPER_DIR
fi

now_sec() {
  echo "$SECONDS"
}

elapsed_sec() {
  echo "$(( $2 - $1 ))"
}

work="$(mktemp -d "${TMPDIR:-/tmp}/monkeyboard.XXXXXX")"
if [[ -z "$derived_data" ]]; then
  derived_data="$work/DerivedData"
  # Reuse local test builds, but never share an active Xcode build database.
  # Hold the lock through test-without-building so another run can't replace its products.
  if [[ "${CI:-false}" == "false" && $run_archive -eq 0 ]] &&
     (( run_unit || run_unit_catalyst || run_ui )) &&
     mkdir -p build/ci && exec 9>>build/ci/build.lock && lockf -s -t 0 9; then
    derived_data="$PWD/build/ci/DerivedData"
  fi
fi
if [[ -z "$archive_path" ]]; then
  archive_path="$work/MonkeyBoard.xcarchive"
fi

common_build_flags=(
  COMPILER_INDEX_STORE_ENABLE=NO
)
if [[ -n "$module_cache" ]]; then
  mkdir -p "$module_cache"
  common_build_flags+=("CLANG_MODULE_CACHE_PATH=$module_cache")
fi

simulator=""
used_simulator=0

cleanup() {
  # Shut down the simulator cleanly on CI so lingering DTServiceHub/CoreSimulator
  # processes do not stall GitHub Actions "Complete job" orphan cleanup.
  if [[ "$used_simulator" -eq 1 && -n "$simulator" && "${CI:-false}" == "true" ]]; then
    python3 - "$simulator" <<'PY' >/dev/null 2>&1 || true
import subprocess, sys
try:
    subprocess.run(["xcrun", "simctl", "shutdown", sys.argv[1]], timeout=10, check=False)
except subprocess.TimeoutExpired:
    pass
PY
  fi
}
trap cleanup EXIT

run_delivery_checks() {
  local t0 t1
  t0="$(now_sec)"
  echo "==> Validating delivery configuration"
  ruby -c fastlane/Fastfile
  ruby -c fastlane/delivery.rb
  ruby -c fastlane/release_notes.rb
  ruby Scripts/test-delivery.rb
  ruby Scripts/test-store-previews.rb
  python3 -m unittest Scripts/test-fetch-pr-commits.py
  python3 -m unittest Scripts/test-find-merge-queue-run.py
  python3 -m unittest Scripts/test-report-xcresult.py
  python3 Scripts/test-language-text.py
  python3 -m unittest Scripts/test-archive-entitlements.py
  python3 -m unittest Scripts/test-check-store-screenshots.py Scripts/test-store-listing.py Scripts/test-store-previews.py
  python3 Scripts/check-store-screenshots.py fastlane/screenshots/en-US
  plutil -lint \
    App/Info.plist \
    Extension/Info.plist \
    Keyboard/PrivacyInfo.xcprivacy \
    fastlane/CloudExport.plist \
    fastlane/CloudAdHocExport.plist
  t1="$(now_sec)"
  echo "[timing] delivery_checks=$(elapsed_sec "$t0" "$t1")s"
}

select_simulator() {
  if [[ -n "${SIMULATOR_UDID:-}" ]]; then
    echo "$SIMULATOR_UDID"
    return
  fi
  local sdk_version
  sdk_version="$(xcrun --sdk iphonesimulator --show-sdk-version 2>/dev/null || echo "")"
  xcrun simctl list devices available -j | IS_CI="${CI:-false}" SDK_VERSION="$sdk_version" PREFERRED_RUNTIME="${SIMULATOR_RUNTIME:-}" python3 -c '
import json, os, re, sys

def parse_ver(raw):
    nums = [int(n) for n in re.findall(r"\d+", raw)]
    while len(nums) > 1 and nums[-1] == 0:
        nums.pop()
    return tuple(nums)

is_ci = os.environ.get("IS_CI", "").lower() == "true"
sdk_raw = os.environ.get("SDK_VERSION", "").strip()
sdk_ver = parse_ver(sdk_raw) if sdk_raw else ()
preferred_raw = os.environ.get("PREFERRED_RUNTIME", "").strip()
preferred_ver = parse_ver(preferred_raw) if preferred_raw else ()

choices = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if ".iOS-" not in runtime:
        continue
    raw_nums = tuple(map(int, re.findall(r"\d+", runtime)))
    version = parse_ver(runtime)
    if not raw_nums or raw_nums[0] < 18:
        continue
    if preferred_ver:
        runtime_match = (version == preferred_ver)
    else:
        runtime_match = (not sdk_ver) or (version <= sdk_ver)
    for device in devices:
        model = device["deviceTypeIdentifier"].split(".")[-1]
        if model.startswith("iPhone-"):
            prefer_booted = (not is_ci) and (device.get("state") == "Booted")
            choices.append((
                runtime_match,
                "Duo" not in model,
                version,
                prefer_booted,
                model.endswith("-Pro"),
                model,
                device["udid"],
                device.get("name", model),
                ".".join(map(str, raw_nums)),
            ))

if not choices:
    sys.exit("No compatible iPhone simulator found")
best = max(choices)
print(f"{best[6]}|{best[7]}|iOS {best[8]}")
'
}

shutdown_simulator() {
  local udid="$1"
  if [[ -z "$udid" ]]; then
    return
  fi
  python3 - "$udid" <<'PY' >/dev/null 2>&1 || true
import subprocess, sys
try:
    subprocess.run(["xcrun", "simctl", "shutdown", sys.argv[1]], timeout=15, check=False)
except subprocess.TimeoutExpired:
    pass
PY
}

# Turn off simulator services the tests never use. This writes the file that
# `launchctl disable` keeps for each simulator, because it has to be in place
# before the first boot: running launchctl afterwards competes with the startup
# load it is meant to prevent and takes over four minutes on a CI runner.
# If a future Xcode ignores the file, tests still run, only slower.
disable_unused_simulator_services() {
  python3 - "$1" Scripts/ci-simulator-disabled-jobs.txt <<'PY'
import plistlib, sys
from pathlib import Path

udid, jobs_path = sys.argv[1:]
lines = (line.strip() for line in Path(jobs_path).read_text(encoding="utf-8").splitlines())
jobs = [line for line in lines if line and not line.startswith("#")]
directory = Path(f"/private/var/tmp/com.apple.CoreSimulator.SimDevice.{udid}")
directory.mkdir(mode=0o700, exist_ok=True)
(directory / "disabled.plist").write_bytes(plistlib.dumps(dict.fromkeys(jobs, True)))
print(f"Turned off {len(jobs)} unused simulator services")
PY
}

is_runner_init_infra_failure() {
  local log_path="$1"
  python3 - "$log_path" <<'PY'
import re, sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace") if Path(sys.argv[1]).is_file() else ""
case_re = re.compile(r"Test [Cc]ase '[^']+' (?:passed|failed|skipped)")
infra_re = re.compile(
    r"failed to initialize for UI testing|Timed out waiting for AX|DTServiceHubClient|The test runner hung"
)
if not case_re.search(text) and infra_re.search(text):
    sys.exit(0)
sys.exit(1)
PY
}

run_test_suite() {
  local kind="$1"
  local scheme="$2"
  local label="$3"
  local destination="$4"
  local xcresult="$5"
  local parallel_mode="$6"
  shift 6
  local extra_build_flags=("$@")

  local t_build0 t_build1 t_test0 t_test1 build_status=0 status=0
  local build_log="$work/${kind}-build.log"
  local test_log="$work/${kind}-test.log"
  local boot_file="$work/${kind}-boot.sec"
  local filter_args=()
  for spec in "${only_testing[@]+"${only_testing[@]}"}"; do
    filter_args+=("-only-testing:$spec")
  done
  for spec in "${skip_testing[@]+"${skip_testing[@]}"}"; do
    filter_args+=("-skip-testing:$spec")
  done

  local parallel_args=(-parallel-testing-enabled NO)
  if [[ "$parallel_mode" == "catalyst" ]]; then
    parallel_args=(-parallel-testing-enabled YES -parallel-testing-worker-count 4)
  fi

  local retry_args=()
  if [[ "$kind" == "ui" && "$retry_ui" -gt 1 ]]; then
    retry_args=(-retry-tests-on-failure -test-iterations "$retry_ui")
  fi

  echo "==> Building $label (scheme $scheme)"
  t_build0="$(now_sec)"
  xcodebuild \
    -project MonkeyBoard.xcodeproj \
    -scheme "$scheme" \
    -derivedDataPath "$derived_data" \
    -destination "$destination" \
    -enableCodeCoverage NO \
    "${common_build_flags[@]}" \
    "${extra_build_flags[@]+"${extra_build_flags[@]}"}" \
    -quiet \
    build-for-testing >"$build_log" 2>&1 || build_status=$?
  t_build1="$(now_sec)"
  echo "[timing] ${kind}_build=$(elapsed_sec "$t_build0" "$t_build1")s"
  if [[ $build_status -ne 0 ]]; then
    python3 Scripts/report-xcresult.py --log "$build_log" --status "$build_status" "$work/missing-build.xcresult" "$label (build)" || true
    echo "Build log preserved at $build_log" >&2
    return "$build_status"
  elif [[ -s "$build_log" ]]; then
    cat "$build_log"
  fi

  local attempt
  for attempt in 1 2; do
    rm -rf "$xcresult" "$boot_file"
    if [[ "$attempt" -eq 1 ]]; then
      echo "==> Running $label ($destination)"
    else
      echo "==> Retrying $label ($destination) after simulator runner init failure (attempt 2/2)"
    fi
    t_test0="$(now_sec)"
    if xcodebuild \
      -project MonkeyBoard.xcodeproj \
      -scheme "$scheme" \
      -derivedDataPath "$derived_data" \
      -destination "$destination" \
      "${parallel_args[@]}" \
      -enableCodeCoverage NO \
      -resultBundlePath "$xcresult" \
      -collect-test-diagnostics never \
      "${retry_args[@]+"${retry_args[@]}"}" \
      "${filter_args[@]+"${filter_args[@]}"}" \
      test-without-building 2>&1 \
      | python3 -u -c '
import re, sys, time

log_path, boot_path = sys.argv[1], sys.argv[2]
milestone_re = re.compile(
    r"Testing started|Test Suite \x27(?:All|Selected) tests\x27 started|DTServiceHubClient|: error: |failed \(|failed on |Failing tests:|\*\* TEST EXECUTE|Testing failed:"
)
boot_re = re.compile(r"Test Suite \x27(?:All|Selected) tests\x27 started")
t0 = time.monotonic()
boot_recorded = False

with open(log_path, "w", encoding="utf-8", errors="replace") as out:
    for line in sys.stdin:
        out.write(line)
        if milestone_re.search(line):
            elapsed = time.monotonic() - t0
            print(f"  [+{elapsed:5.1f}s] {line.rstrip()}", flush=True)
            if not boot_recorded and boot_re.search(line):
                boot_recorded = True
                with open(boot_path, "w", encoding="utf-8") as bf:
                    bf.write(f"{elapsed:.1f}\n")
' "$test_log" "$boot_file"
    then
      status=0
    else
      status=${PIPESTATUS[0]}
    fi
    t_test1="$(now_sec)"
    if [[ -f "$boot_file" ]]; then
      echo "[timing] ${kind}_boot=$(cat "$boot_file")s"
    fi
    echo "[timing] ${kind}_test=$(elapsed_sec "$t_test0" "$t_test1")s"

    if [[ $status -eq 0 ]]; then
      break
    fi
    if [[ "$attempt" -eq 1 && "$parallel_mode" != "catalyst" && -n "$simulator" ]] \
      && is_runner_init_infra_failure "$test_log"; then
      echo "::warning::Simulator/test-runner initialization failed with 0 executed tests; shutting down simulator and retrying once."
      shutdown_simulator "$simulator"
      sleep 2
      continue
    fi
    break
  done

  python3 Scripts/report-xcresult.py --log "$test_log" --status "$status" "$xcresult" "$label" || true
  if [[ $status -ne 0 ]]; then
    echo "Result bundle preserved at $xcresult (log: $test_log)" >&2
    return "$status"
  fi
}

run_archive_check() {
  local t0 t1 t2
  local extra_flags=()
  if [[ "$ci_archive" == "1" ]]; then
    # CI verifies the unsigned bundle and discards the archive, so compile files
    # in parallel (singlefile) and skip dsymutil. Archives that ship keep wholemodule + dSYM.
    extra_flags+=(DEBUG_INFORMATION_FORMAT=dwarf SWIFT_COMPILATION_MODE=singlefile)
  fi
  rm -rf "$archive_path"
  echo "==> Building unsigned Release iOS archive"
  t0="$(now_sec)"
  xcodebuild \
    -project MonkeyBoard.xcodeproj \
    -scheme MonkeyBoard \
    -derivedDataPath "$derived_data" \
    -destination 'generic/platform=iOS' \
    -configuration Release \
    -archivePath "$archive_path" \
    DEVELOPMENT_TEAM=43AWMS3YJX \
    CODE_SIGNING_ALLOWED=NO \
    "${common_build_flags[@]}" \
    "${extra_flags[@]+"${extra_flags[@]}"}" \
    -quiet \
    archive
  t1="$(now_sec)"
  echo "[timing] archive_build=$(elapsed_sec "$t0" "$t1")s"

  python3 Scripts/verify-archive.py "$archive_path"
  t2="$(now_sec)"
  echo "[timing] archive_verify=$(elapsed_sec "$t1" "$t2")s"
}

overall_t0="$(now_sec)"

if [[ $run_delivery -eq 1 ]]; then
  run_delivery_checks
fi

if [[ $run_unit -eq 1 || $run_unit_catalyst -eq 1 || $run_ui -eq 1 || $run_archive -eq 1 ]]; then
  xcodebuild -version
fi

if [[ $run_unit -eq 1 || $run_ui -eq 1 ]]; then
  sim_t0="$(now_sec)"
  sim_info="$(select_simulator)"
  simulator="${sim_info%%|*}"
  used_simulator=1
  sim_t1="$(now_sec)"
  echo "Selected simulator: $sim_info"
  echo "[timing] sim_select=$(elapsed_sec "$sim_t0" "$sim_t1")s"
  # Before any suite boots the simulator, including unit tests run ahead of UI tests.
  if [[ $run_ui -eq 1 && "${CI:-false}" == "true" ]]; then
    shutdown_simulator "$simulator"
    disable_unused_simulator_services "$simulator" \
      || echo "::warning::Could not turn off unused simulator services."
  fi
fi

if [[ $run_unit_catalyst -eq 1 ]]; then
  unit_xcresult="${result_bundle:-$work/UnitTests-Catalyst.xcresult}"
  unit_flags=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO)
  if [[ -n "$unit_opt" ]]; then
    unit_flags+=("SWIFT_OPTIMIZATION_LEVEL=$unit_opt")
  fi
  catalyst_dest="platform=macOS,arch=$(uname -m),variant=Mac Catalyst"
  run_test_suite "unit" "KeyboardTests" "Unit Tests (Mac Catalyst)" "$catalyst_dest" "$unit_xcresult" "catalyst" "${unit_flags[@]}"
fi

if [[ $run_unit -eq 1 ]]; then
  if [[ -n "$result_bundle" && $run_unit_catalyst -eq 0 ]]; then
    unit_xcresult="$result_bundle"
  else
    unit_xcresult="$work/UnitTests.xcresult"
  fi
  unit_flags=()
  if [[ -n "$unit_opt" ]]; then
    unit_flags+=("SWIFT_OPTIMIZATION_LEVEL=$unit_opt")
  fi
  run_test_suite "unit" "KeyboardTests" "Unit Tests" "platform=iOS Simulator,id=$simulator" "$unit_xcresult" "serial" "${unit_flags[@]+"${unit_flags[@]}"}"
fi

if [[ $run_ui -eq 1 ]]; then
  if [[ -n "$result_bundle" && $run_unit -eq 0 && $run_unit_catalyst -eq 0 ]]; then
    ui_xcresult="$result_bundle"
  else
    ui_xcresult="$work/UITests.xcresult"
  fi
  run_test_suite "ui" "KeyboardUITests" "UI Tests" "platform=iOS Simulator,id=$simulator" "$ui_xcresult" "serial"
fi

if [[ $run_archive -eq 1 ]]; then
  run_archive_check
fi

overall_t1="$(now_sec)"
echo "[timing] total=$(elapsed_sec "$overall_t0" "$overall_t1")s"
