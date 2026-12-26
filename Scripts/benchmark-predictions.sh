#!/usr/bin/env bash
# Compare the same samples using each revision's own keyboard and bundled models.
set -euo pipefail
cd "$(dirname "$0")/.."
revision=""
if [[ "${1:-}" == --revision ]]; then
    revision="$(git rev-parse --verify --end-of-options "${2:?Supply a Git revision}^{commit}")"
    shift 2
fi

case "${1:-}" in
    -h|--help)
        cat <<'USAGE'
Usage: Scripts/benchmark-predictions.sh [--revision COMMIT] [input] [options]
  No input    Replay Tests/TypingMessages.txt with --varied --taps --progressive
  Input       Topical-Chat JSON, one message per line (.txt), or replay JSON
  Options     --varied --taps --progressive --show-changes --show-misses
  Replay      --recorded [--show-misses]
See Keyboard/Words.md for dataset preparation and metrics.
USAGE
        exit 0
        ;;
    ""|--show-misses|--show-changes)
        set -- Tests/TypingMessages.txt --varied --taps --progressive "$@"
        ;;
esac
if [[ ! -f "$1" ]]; then
    echo "No such input file: $1 (see --help)" >&2
    exit 2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/monkeyboard-predictions.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# Keep the source paths stable for Swift's compiler cache. Use the checkout's
# harness with the full shared keyboard and resources of the selected revision.
root="$PWD"
source_dir="$root"
if [[ -n "$revision" ]]; then
    git archive "$revision" 'Keyboard/*.swift' | tar -xf - -C "$work"
    source_dir="$work"
fi
resources=(English.txt ContextModel.bin EnglishPredictor.bin)
if [[ -n "$revision" ]]; then
    if git cat-file -e "$revision:Keyboard/SwipeModel.bin" 2>/dev/null; then resources+=(SwipeModel.bin); fi
elif [[ -f Keyboard/SwipeModel.bin ]]; then
    resources+=(SwipeModel.bin)
fi
for name in "${resources[@]}"; do
    if [[ -n "$revision" ]]; then
        git show "$revision:Keyboard/$name" > "$work/$name"
    else
        cp "Keyboard/$name" "$work/$name"
    fi
done

sdk="$(xcrun --sdk macosx --show-sdk-path)"
(
    cd "$source_dir"
    "$root/Scripts/benchmark-swiftc.sh" -j 6 -sdk "$sdk" -target "$(uname -m)-apple-ios18.0-macabi" \
        -F "$sdk/System/iOSSupport/System/Library/Frameworks" -I "$sdk/System/iOSSupport/usr/include" \
        Keyboard/*.swift "$root/Scripts/benchmark-predictions.swift" -o "$work/benchmark"
)
# Some macOS releases log a failed personal dictionary lookup on every
# UITextChecker call in command-line tools. Leave other diagnostics visible.
"$work/benchmark" "$@" 2> >(grep -vF 'com.apple.TextInput.rdt' >&2)
