# Delivering MonkeyBoard

Use [prepare-release](../.agents/skills/prepare-release/SKILL.md) for release prep. Try `$prepare-release --dry-run` in Codex or `/prepare-release --dry-run` in Claude Code to preview the steps. Use `--sync` for the Apple draft. Production `--ship` submits the version for review and can lead to automatic release after approval.

## App Store Connect and Firebase records

[MonkeyBoard – Swipe & Type](https://appstoreconnect.apple.com/apps/6848937481/distribution/info) is the iOS app for this repository. Its Apple ID is `6848937481`, its immutable SKU is `MonkeyKeyboardiOS` and its primary language is English (U.S.). The Home Screen and keyboard picker use **MonkeyBoard**.

Both identifiers are registered on team `43AWMS3YJX`. Only the host app has a store record. The keyboard ships inside it.

| Target | Bundle ID |
| --- | --- |
| MonkeyBoard | `xyz.depollsoft.monkeykeyboard` |
| KeyboardExtension | `xyz.depollsoft.monkeykeyboard.keyboard` |

Firebase App Distribution uses project `monkeykeyboard` (`https://console.firebase.google.com/project/monkeykeyboard/overview`) and iOS app ID `1:419328133307:ios:8fae6075214d4f38f4c19e`. The app itself does not embed any Firebase SDK; Firebase is used only for distributing ad hoc builds to testers.

## Pro purchases

The companion app owns StoreKit transactions. The extension reads the current plan and access expiration from the existing shared Keychain group. It does not display purchase UI. The [MonkeyBoard Pro subscription group](https://appstoreconnect.apple.com/apps/6848937481/distribution/subscriptions/22735584) has two subscriptions at the same service level. Lifetime is a separate non-consumable.

| Product ID | Apple ID | US price | Offer |
| --- | --- | --- | --- |
| `xyz.depollsoft.monkeykeyboard.pro.monthly` | 6850289268 | $0.99/month | None |
| `xyz.depollsoft.monkeykeyboard.pro.annual` | 6850289399 | $7.99/year | Seven days free for eligible accounts |
| `xyz.depollsoft.monkeykeyboard.pro.lifetime` | 6850289430 | $24.99 once | None |

The UI test target uses `Tests/MonkeyBoard.storekit`. Run `Scripts/ci.sh --ui --only-testing KeyboardUITests/KeyboardFeaturesUITests` to exercise plan selection, purchase, restore, expiration and refund. The local file does not set live prices. Match it to App Store Connect after pricing changes.

Before the first release, test the signed app and installed keyboard with a sandbox account. Confirm that unlocking and restoring Pro update the keyboard, that expiry pauses clipboard history, and that basic typing works with Full Access off. Verify the [privacy policy](../PRIVACY.md) link on main and the app’s privacy URL, include the terms link in the App Store description, and attach all three products to the first app version for review. CI and TestFlight uploads do not submit them.

## What runs

Pull requests to main and merge queues run [CI](https://github.com/depollsoft/MonkeyBoardiOS/actions/workflows/ci.yml) without signing secrets. On pushes to main, [Deploy TestFlight](https://github.com/depollsoft/MonkeyBoardiOS/actions/workflows/deploy-testflight.yml) signs and delivers the unsigned release archive that the merge queue built and tested. The queue tests the exact commit it pushes to main, so delivery looks up the passing run for that SHA (`Scripts/find-merge-queue-run.py`) and does not repeat it. If there is no passing run, as with a direct push, the workflow runs CI itself and TestFlight waits for it. If there is no archive to reuse (artifacts expire after three days), it builds one. Firebase App Distribution never waits for CI. Changes confined to Markdown and screenshots skip these push and pull request runs. You can run CI alone manually, or dispatch **Deploy TestFlight** with `target` set to `all`, `testflight` or `firebase` (dispatching `firebase` skips CI).

As in MonkeySSH, the build number is Unix time in ten-second units. The version comes from the Xcode project. The TestFlight upload job ends when Apple has the build. A separate Linux job then waits for Apple to process it, adds the release notes and releases it to internal testers, so a slow build does not hold up the next upload. Nothing here submits an App Store release or invites external testers.

CI also runs on main every Monday to refresh the Xcode module caches. Branches and merge queue runs can only read caches saved by main or by themselves. To refresh them sooner, for example after changing the Xcode version, run `gh workflow run ci.yml`.

An unconfigured push shows a warning and skips the unconfigured channel without failing the other channel. A manual deployment fails if any requested inputs are missing. The job summaries show whether each upload occurred.

## Pull request previews on Firebase App Distribution

Matching MonkeySSH, pull request builds split into an unprivileged producer and a trusted default-branch consumer:

1. Adding the `ready-for-ci` label to an open, non-draft, same-repository pull request triggers [PR Preview iOS](https://github.com/depollsoft/MonkeyBoardiOS/actions/workflows/preview-ios.yml). The workflow clears `ready-for-ci` automatically once the run starts so you can re-apply it after follow-up pushes. The build job has no signing or Firebase secrets; it archives an unsigned release build, verifies the bundle with `Scripts/verify-archive.py`, uploads the immutable `.tar.gz` archive artifact and posts a status comment on the PR.
2. When **PR Preview iOS** succeeds, [Firebase Distribution](https://github.com/depollsoft/MonkeyBoardiOS/actions/workflows/firebase-distribution.yml) runs from trusted `main` code. It verifies that the PR is still open, non-draft, in this repository and still points at the artifact's commit SHA. It downloads the unsigned archive, signs it with ad hoc profiles and uploads it to Firebase App Distribution with release notes containing the PR number, title, branch, version, PR link and commits. Fork pull requests and stale runs are skipped.

Main delivery runs no longer hold a workflow-level lock across CI or TestFlight processing. The merge queue archive has no build number. Firebase build-number allocation (`deploy-monkeyboard-build-number`) serializes only the short readiness check so Firebase builds never collide, and TestFlight allocates and stamps its own strictly increasing `CFBundleVersion` inside the serialized `testflight-monkeyboard` job right before signing and uploading so App Store Connect always receives build numbers in upload order. Main Firebase distributions share the `ios-profile-maintenance` concurrency group with profile regeneration because Match mode can refresh ad hoc profiles when new tester devices are registered, and any CI on main serializes per job on `keyboard-ci-*-refs/heads/main`. PR preview distributions run read-only in Match mode and cancel only older runs for the same pull request.

## Firebase App Distribution setup

1. Open [App Distribution in the Firebase console](https://console.firebase.google.com/project/monkeykeyboard/appdistribution/app/ios:xyz.depollsoft.monkeykeyboard/releases) and click **Get started** once for the iOS app.
2. Create a tester group with alias `testers` (or set the `FIREBASE_TESTER_GROUPS` repository variable to a comma-separated list of group aliases) and add tester emails to it.
3. Create a Google Cloud service account in project `monkeykeyboard` with the **Firebase App Distribution Admin** (`roles/firebaseappdistro.admin`) role and download its JSON key.
4. Add the following repository configuration under **Settings → Secrets and variables → Actions**:

   | Kind | Name | Value |
   | --- | --- | --- |
   | Secret | `FIREBASE_SERVICE_ACCOUNT_JSON` | Service account JSON key with `roles/firebaseappdistro.admin` |
   | Variable | `FIREBASE_IOS_APP_ID` | Firebase iOS App ID (`1:419328133307:ios:8fae6075214d4f38f4c19e`) |
   | Variable (optional) | `FIREBASE_TESTER_GROUPS` | Comma-separated tester group aliases. Defaults to `testers`. |

5. **Register tester device UDIDs.** Firebase App Distribution delivers ad hoc builds, so every tester device UDID must be registered in the Apple Developer portal for team `43AWMS3YJX`. Have testers accept the Firebase invite link to collect their UDID, then add the device in Apple Developer. Apple requires at least one registered device before issuing an ad hoc profile.

## First upload with Apple cloud signing

The keyboard repository uses the [Actions variable](https://github.com/depollsoft/MonkeyBoardiOS/settings/variables/actions) `IOS_SIGNING_MODE=cloud`. The default when the variable is absent is `match`. Cloud signing uses Xcode’s [automatic provisioning and cloud-managed distribution](https://developer.apple.com/documentation/xcode-release-notes/xcode-13-release-notes). It does not require the Match password, access to the certificates repo or a local distribution certificate.

1. Open the correct team in [App Store Connect → Users and Access → Integrations](https://appstoreconnect.apple.com/access/integrations/api). Select **App Store Connect API → Team Keys**. The key needs permission for bundle ID registration and cloud-managed distribution signing. Admin permissions are team-wide. Use a dedicated key and do not revoke another app’s key. [Apple only allows one download](https://developer.apple.com/documentation/appstoreconnectapi/creating-api-keys-for-app-store-connect-api). Keep the .p8 private and backed up outside the source tree.
2. Add these [repository Actions secrets](https://github.com/depollsoft/MonkeyBoardiOS/settings/secrets/actions). Never paste the private key into chat, a pull request, or a workflow input.

   | Name | Value |
   | --- | --- |
   | `APP_STORE_CONNECT_API_KEY_ID` | The Key ID in the selected row |
   | `APP_STORE_CONNECT_API_ISSUER_ID` | Issuer ID at the top of the Team Keys page |
   | `APP_STORE_CONNECT_API_KEY_CONTENT` | Original multiline .p8 PEM, including its header and footer |

3. Run **Deploy TestFlight** on main. Check the uploaded build in [TestFlight](https://appstoreconnect.apple.com/teams/69a6de89-18b3-47e3-e053-5b8c7c11a4d1/apps/6848937481/testflight) and [Firebase App Distribution](https://console.firebase.google.com/project/monkeykeyboard/appdistribution/app/ios:xyz.depollsoft.monkeykeyboard/releases). Assign the TestFlight build to an internal tester group if automatic distribution is off.

For identifier maintenance, [Regenerate iOS Provisioning Profiles](https://github.com/depollsoft/MonkeyBoardiOS/actions/workflows/regenerate-ios-profiles.yml) on main with **task → register** verifies the team can see MonkeySSH and registers only missing identifiers. The two existing targets need no registration step.

For cloud signing, Xcode archives without credentials, then exports using `fastlane/CloudExport.plist` (`app-store-connect`) for TestFlight or `fastlane/CloudAdHocExport.plist` (`release-testing`) for Firebase App Distribution on team `43AWMS3YJX`. Temporary Apple `.p8` and Firebase credential files exist only during export or upload with owner-only permissions and are removed even if a step fails. Local Xcode builds keep automatic signing. Revisit the non-exempt encryption setting if the app starts implementing encryption.

## Matching MonkeySSH’s shared signing setup

To use the shared Match profiles instead, set `IOS_SIGNING_MODE=match` and supply the three Apple secrets above plus the following credentials. Select **task → regenerate** and **profile-type → appstore** or **adhoc** in the provisioning workflow to refresh the two MonkeyBoard profiles. Main Firebase deploys also refresh ad hoc profiles automatically (`force_for_new_devices`) when new tester devices are registered; PR preview deploys always read Match profiles in read-only mode. Refresh the profiles after adding capabilities.

| Name | Value |
| --- | --- |
| `MATCH_PASSWORD` | Password for the encrypted signing repository |
| `MATCH_GIT_BASIC_AUTHORIZATION` | Base64-encoded GitHub username and token pair with read access to the certificate repository |
| `MATCH_GIT_WRITE_BASIC_AUTHORIZATION` | Separate write credential for profile maintenance and main ad hoc device updates. If omitted, maintenance uses the basic credential, which would then need write access. |
| `MATCH_GIT_URL` | Optional HTTPS repository URL. Defaults to `https://github.com/depollsoft/certificates.git`. |

## App Store listing

The [US listing](metadata/en-US/) and [review notes](metadata/review_information/notes.txt) match the 1.0 draft. Keep the private review contact in App Store Connect. The [Pro folders](pro/) contain each product’s US text, identifiers, reviewer notes and purchase screen. Keep these review images separate from the storefront screenshots. To refresh them, use the three Pro attachments from `KeyboardFeaturesUITests/testProOffersAreInCompanionAndEditorRemainsFree` with the US StoreKit configuration on a 6.9-inch iPhone simulator.

`Scripts/ci.sh --delivery` checks the listing, StoreKit products and image sets. Merging updates the files in this repo. The delivery workflow distributes beta builds. Upload listing changes to App Store Connect separately.

## App Store screenshots

`Scripts/store-screenshots.sh` drives the practice keyboard on temporary simulators, then adds the headlines and notes. The [US screenshots](screenshots/en-US/) are numbered in display order within each set.

| Device flag | Filename suffix | Images |
| --- | --- | ---: |
| `--device medium` | `iphone_6_3` | 8 |
| `--device iphone` | `iphone_6_9` | 8 |
| `--device ipad` | `ipad_13` | 6 |
| `--device duo` | `iphone_duo` | 8 |

Omit `--device` for all four sets. Run a fresh capture before the first `--render-only` run for the banana stand scenes. The previous captures contain different messages.

| To change | Edit | Then run |
| --- | --- | --- |
| Headlines, notes, colors or layout | `Scripts/render-store-screenshots.swift` | `Scripts/store-screenshots.sh --render-only` |
| What gets typed, swiped or tapped | `UITests/StoreScreenshots.swift` | `Scripts/store-screenshots.sh` |

Each scene checks the text the keyboard produced before saving, so a changed correction or suggestion fails the run instead of leaving a false caption. Two inputs are staged. The simulator has no microphone, so the dictation shot supplies the spoken words and the keyboard's own cleanup produces the result. The swipe shot turns on Reduce Motion, which keeps the full trail on screen until the finger lifts.

Shots of Pro features say so in the image, because [App Review 2.3.2](https://developer.apple.com/app-store/review/guidelines/#accurate-metadata) asks screenshots to show what needs a purchase. Keep that label if you add more. Sizes follow Apple's [screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/), and `Scripts/check-store-screenshots.py` checks them here and in CI.

## App previews and portrait promo

Each movie runs for 28.8 seconds. The [iPhone preview](app-previews/en-US/iphone_67_1.mov) (886 × 1920) and [iPad preview](app-previews/en-US/ipad_pro_3gen_129_1.mov) (1200 × 1600) show the practice app full screen. Use the [branded portrait promo](../store/demo-videos/ads/monkeyboard-ios-ads.mp4) (1080 × 1920) for marketing only. All three have a silent stereo track and captions. Recording and rendering leave App Store Connect untouched.

Run these from the repository root on a Mac with Xcode, the same iPhone and iPad runtimes as the screenshots, Python 3 with Pillow, and FFmpeg with libx264 and ffprobe.

```bash
Scripts/store-previews.sh                      # Record and render both devices
Scripts/store-previews.sh --device iphone      # Refresh the iPhone preview and promo
Scripts/store-previews.sh --render-only        # Reuse matching recordings after editing captions
Scripts/store-previews.sh --check              # Check the finished movies with FFmpeg
```

Edit gestures and expected text in [StoreScreenshots.swift](../UITests/StoreScreenshots.swift). The recorder waits for the keyboard, starts each take on a temporary simulator and waits for the first frame before sending touches. The test uses a private clipboard. As with the screenshots, the simulator supplies a sample transcript and MonkeyBoard runs Clean and Insert. The iPad shows pinch and spread where the iPhone shows one-handed mode.

Edit captions and timing in [render-store-previews.py](../Scripts/render-store-previews.py). The editor fits each take to its frame budget and cuts across three themes as one sentence is typed. Recapture after UI changes. Keep raw takes under ignored `build/store-preview/raw/` and commit the finished movies. Check [Apple’s preview specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications/) before changing formats.

The delivery checks verify the file set. Where FFmpeg is installed they also verify dimensions, duration, video and audio formats, and motion in the keyboard area of every cut. Watch each export at phone size before upload. Check the symbol holds, swipe trail, correction and undo, layout change, corrected day, and Pro labels. The four-second poster frame shows the complete banana stand question.

## Sync App Previews

`prepare-release --sync` and production `--ship` run the `sync_previews` lane when previews are in scope. It runs after selecting or verifying the build and before adding the version for review. Merges and internal betas leave the listing alone. [Apple locks preview edits at Ready for Review](https://developer.apple.com/help/app-store-connect/reference/app-information/app-and-submission-statuses/).

Use Ruby 3.3, the bundled Fastlane and FFmpeg. Set `APP_STORE_CONNECT_API_KEY_ID` and `APP_STORE_CONNECT_API_ISSUER_ID` for the selected Apple team, plus either `APP_STORE_CONNECT_API_KEY_PATH` pointing to a local .p8 file outside the checkout or `APP_STORE_CONNECT_API_KEY_CONTENT` in a secure environment. Keep key material out of shell history and Git.

To run the lane directly, set `version` and `build` to the values on the intended iOS draft.

```bash
# Compare both movies without changing Apple
bundle exec fastlane ios sync_previews version:"$version" build:"$build"
# Upload and verify the two en-US previews
bundle exec fastlane ios sync_previews version:"$version" build:"$build" apply:true
```

The lane checks the two MOVs and the selected build. It waits for Apple to finish processing both the video and its poster. It skips completed uploads only when both the bytes and poster match. A different poster stops the sync for reconciliation. To replace a movie, it requires the prior file and checksum in Git history and the expected poster. It verifies the new upload before removing the old one. Use a full checkout for replacements.

If the lane reports a conflict, failed upload or timeout, inspect the affected slot in App Store Connect and run the comparison again. Preserve existing work and reconcile unknown or duplicate videos before retrying. The lane never changes the selected build, submits a review, or uploads the branded ad.

## Local checks

Use Ruby 3.3 and run `bundle install`, then `bundle exec fastlane lanes`. Run `ruby Scripts/test-delivery.rb` and `python3 -m unittest Scripts/test-fetch-pr-commits.py` to check the signing, Firebase and release-notes configuration without any credentials. Run `Scripts/ci.sh` for the simulator and archive checks. Set `SIMULATOR_UDID` to choose a specific simulator. The CI script prints the path of its test results and keeps the archive alongside them.
