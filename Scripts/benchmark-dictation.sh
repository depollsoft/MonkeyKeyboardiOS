#!/usr/bin/env bash
# Score the checkout or an earlier revision against the same local fixtures.
set -euo pipefail
cd "$(dirname "$0")/.."

revision=""
if [[ "${1:-}" == --revision ]]; then
    revision="$(git rev-parse --verify --end-of-options "${2:?Supply a Git revision}^{commit}")"
    shift 2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/monkeyboard-dictation.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# The cleaner now uses the language and swipe lexicon, which depend on the
# rest of the keyboard. Keep the harness and fixtures from the checkout.
if [[ -n "$revision" ]]; then
    git archive "$revision" 'Keyboard/*.swift' | tar -xf - -C "$work"
    sources=("$work"/Keyboard/*.swift)
else
    sources=(Keyboard/*.swift)
fi

sdk="$(xcrun --sdk macosx --show-sdk-path)"
swiftc -O -j 6 -swift-version 6 -sdk "$sdk" -target "$(uname -m)-apple-ios18.0-macabi" \
    -F "$sdk/System/iOSSupport/System/Library/Frameworks" -I "$sdk/System/iOSSupport/usr/include" \
    "${sources[@]}" Scripts/benchmark-dictation.swift -o "$work/benchmark"

echo "Text examples"
"$work/benchmark" Tests/DictationExamples.tsv "$@"
echo "Recorded speech transcripts"
"$work/benchmark" Tests/DictationSpeech.tsv --speech "$@"
