#!/usr/bin/env bash
# Build and run the multi-language typing and swipe benchmark harness for any language.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -lt 2 ]]; then
    echo "Usage: Scripts/benchmark-multilingual.sh <lang> <sentences.txt> [options...]" >&2
    exit 2
fi
lang="$1"
input="$2"
shift 2

work="$(mktemp -d "${TMPDIR:-/tmp}/monkeyboard-multilang.XXXXXX")"
cleanup() {
    rm -rf "$work"
}
trap cleanup EXIT

# Copy all bundled resources for the requested language (plus English baseline if needed)
for f in Keyboard/*.txt Keyboard/*.bin; do
    [[ -f "$f" ]] && cp "$f" "$work/"
done

sdk="$(xcrun --sdk macosx --show-sdk-path)"
Scripts/benchmark-swiftc.sh -j 6 -sdk "$sdk" -target "$(uname -m)-apple-ios18.0-macabi" \
    -F "$sdk/System/iOSSupport/System/Library/Frameworks" -I "$sdk/System/iOSSupport/usr/include" \
    Keyboard/*.swift Scripts/benchmark-multilingual.swift -o "$work/benchmark"

"$work/benchmark" "$lang" "$input" "$@" 2> >(grep -vF 'com.apple.TextInput.rdt' >&2)
