#!/usr/bin/env bash
# Use one harness but each revision's own decoder, vocabulary and weights.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
revision=""
if [[ "${1:-}" == --revision ]]; then
    revision="$(git -C "$root" rev-parse --verify --end-of-options "${2:?Supply a Git revision}^{commit}")"
    shift 2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/monkeyboard-swipes.XXXXXX")"
files=("$work/benchmark")
cleanup() {
    rm -f -- "${files[@]}"
    rmdir "$work"
}
trap cleanup EXIT

flags=(-o benchmark)
sources=(SwipeDecoder.swift EnglishPredictor.swift ContextModel.swift)
if [[ -z "$revision" && -f "$root/Keyboard/KeyboardLanguage.swift" ]] ||
    { [[ -n "$revision" ]] && git -C "$root" cat-file -e "$revision:Keyboard/KeyboardLanguage.swift" 2>/dev/null; }; then
    sources+=(KeyboardLanguage.swift)
fi
resources=(English.txt ContextModel.bin EnglishPredictor.bin)
if [[ -z "$revision" && -f "$root/Keyboard/SwipeModel.swift" ]] ||
    { [[ -n "$revision" ]] && git -C "$root" cat-file -e "$revision:Keyboard/SwipeModel.swift" 2>/dev/null; }; then
    flags+=(-D HAS_SWIPE_MODEL)
    sources+=(SwipeModel.swift)
    resources+=(SwipeModel.bin)
fi

for name in "${sources[@]}" "${resources[@]}"; do
    files+=("$work/$name")
    if [[ -n "$revision" ]]; then
        git -C "$root" show "$revision:Keyboard/$name" > "$work/$name"
    else
        cp "$root/Keyboard/$name" "$work/$name"
    fi
done

# Stable relative source names let Swift reuse jobs across temporary directories.
(
    cd "$work"
    "$root/Scripts/benchmark-swiftc.sh" "${flags[@]}" "${sources[@]}" "$root/Scripts/benchmark-swipes.swift"
)
"$work/benchmark" "$@"
