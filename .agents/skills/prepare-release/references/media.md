# Capture and review

Run from the repository root on a Mac with Xcode and the matching simulator runtimes.
Check `Scripts/store-screenshots.sh --help` and `xcrun simctl list runtimes`. The script selects
the latest compatible runtime per device. For Duo, check `HINGECTL` or the default executable
at `~/.agents/skills/iphone-duo-simulator/scripts/hingectl`. Use the real folded and open poses.
If a device is unavailable, preserve its files and report the missing work.

## Storefront

Edit scenes and expected keyboard output in `UITests/StoreScreenshots.swift`. Edit captions,
pointers and layout in `Scripts/render-store-screenshots.swift`. The capture uses a private
clipboard and temporary simulators. Keep assertions for the text shown and use fictional sample
data. Dictation supplies a transcript for cleanup. Reduce Motion keeps the swipe trail visible.

Pick the command that fits. A fresh checkout needs captures before rendering.

```bash
Scripts/store-screenshots.sh
# Or refresh selected devices
Scripts/store-screenshots.sh --device medium --device iphone
# Or rerender a caption from matching cached scenes
Scripts/store-screenshots.sh --render-only --device duo --only 02_
```

Use `--render-only` only when the raw scenes in `build/store-screenshots/raw-v2/` match the app
and test revision. When in doubt, recapture. Use a fresh `--output` directory under `build/`
for experiments and compare the expected filenames with the actual output. A partial run
can pass validation with unrelated files already present. Copy only verified changes into
`fastlane/screenshots/en-US/`.

| Flag | Filename suffix | Apple display type | Current PNGs |
| --- | --- | --- | --- |
| `medium` | `iphone_6_3` | `APP_IPHONE_61` | 8 at 1206 × 2622 |
| `iphone` | `iphone_6_9` | `APP_IPHONE_67` | 8 at 1320 × 2868 |
| `ipad` | `ipad_13` | `APP_IPAD_PRO_3GEN_129` | 6 at 2752 × 2064 |
| `duo` | `iphone_duo` | `APP_IPHONE_DUO` | 8 at 2853 × 2007 |

Run `python3 Scripts/check-store-screenshots.py fastlane/screenshots/en-US` for PNG checks
and `Scripts/ci.sh --delivery` for complete numbered sets. Inspect every changed image at
store scale and full size. Check the first three images tell a coherent story, pointers
land on the right controls, captions and keys remain legible, and paid tools say
“With MonkeyBoard Pro”. Check that the claims still hold in the installed keyboard.

## App previews

Check the iPhone and iPad cuts under `fastlane/app-previews/en-US` with
`Scripts/store-previews.sh --check`. After a scene or UI change, follow the
[recording instructions](../../../../fastlane/Delivery.md#app-previews-and-portrait-promo).
Check the gestures on each device, the cleanup result, the Pro labels and the four-second
poster frame. The branded MP4 under `store/demo-videos/ads` is for marketing only.

## Pro review screenshots

Use this path when the purchase screen or offer changes. Choose a disposable 6.9-inch iPhone
simulator with the US storefront. Set `udid` to its identifier. The focused test uses
`Tests/MonkeyBoard.storekit` and a private clipboard. Other Paste integration tests use the
general pasteboard, which can sync to the Mac. Run those in isolated CI.

```bash
set -e
mkdir -p build
out=$(mktemp -d "$PWD/build/pro-review.XXXXXX")
SIMULATOR_UDID="${udid:?choose a 6.9-inch test simulator}" Scripts/ci.sh --ui \
  --only-testing KeyboardUITests/KeyboardFeaturesUITests/testProOffersAreInCompanionAndEditorRemainsFree \
  --result-bundle "$out/Pro.xcresult"
xcrun xcresulttool export attachments --path "$out/Pro.xcresult" --output-path "$out/attachments"
```

After the test passes, match `Pro annual`, `Pro monthly` and `Pro lifetime` in
`attachments/manifest.json` to their exported filenames. Exclude the playground header.
Confirm the selected plan, currency, renewal or one-time wording, trial conditions and
Restore Purchases. Check 1320 × 2868 PNG dimensions. Save each image in its own
`fastlane/pro/Annual`, `Monthly` or `Lifetime` directory as `MonkeyBoard-Pro-<Plan>.png`.
Keep them out of the public screenshot sets.
