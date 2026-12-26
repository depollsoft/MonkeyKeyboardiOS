#!/usr/bin/env bash
# Cache compiler jobs only. Each run still links a fresh executable next to
# the selected revision's resources and scores the supplied data from scratch.
set -euo pipefail

cache="${HOME:-}/Library/Caches/MonkeyBoard/Swift"
set -- -O -swift-version 6 "$@"
if [[ "${MB_BENCHMARK_CACHE:-1}" != 0 && -n "${HOME:-}" ]] &&
    swiftc -help-hidden | grep -F -- '-cache-compile-job' >/dev/null &&
    mkdir -p "$cache" 2>/dev/null && [[ -w "$cache" ]]; then
    # Concurrent cold builds can race to populate the same compiler cache key.
    # Only lock the compilation step, so replays can still run in parallel.
    exec lockf -k "$cache/build.lock" swiftc -explicit-module-build -cache-compile-job -cas-path "$cache" "$@"
fi
exec swiftc "$@"
