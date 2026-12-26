---
name: prepare-release
description: Prepare a MonkeyBoard iOS release, refresh its App Store copy or screenshots, arrange internal beta delivery, or sync and submit an authorized App Store Connect draft. Use for /prepare-release and release requests in this repository. Ordinary feature PRs and merges use the normal CI workflow.
---

# Prepare a MonkeyBoard release

Do the requested work and verify the result. Run commands from the repository root. Read
[Delivery.md](../../../fastlane/Delivery.md) for the current app, product IDs, signing and workflow details.
Use the existing MonkeyBoard record under `depollsoft/MonkeyBoardiOS`. The keyboard extension ships inside the app.

## Choose the scope

Accept plain language or `$prepare-release [version] [options]` (Claude Code uses `/prepare-release`).
These are instructions for the agent. Pass only the documented script arguments to each tool.

| Request | Where to stop |
| --- | --- |
| No options, or `--no-ship` | Prepare the version and listing locally, run checks and show the diff. Honor separately requested PR, merge or draft work. |
| `--dry-run` | Read only. Show the proposed version, changed features, commands, destinations and outstanding decisions. Skip fetch, file writes, captures, dispatches and mutations. |
| `--copy-only` or `--media-only` | Refresh just that material for the current or specified version, without shipping. Leave the version and build unchanged. |
| `--skip-copy` or `--skip-media` | Keep that material unchanged locally and remotely. Flag anything stale. |
| `--pr` or `--merge` | Open a prep PR against main if needed. Only `--merge` or an explicit merge request also lands it through the queue. |
| `--sync` | Apply the requested changes to the matching Apple draft and verify them. Stop before submission unless shipping was also requested. |
| `--ship` with `--channel testflight`, `firebase` or `internal` | Deliver an internal beta on the selected channel. `internal` means both. |
| `--ship` with `--channel production` (default channel) | Prepare and sync the intended version and submit it for Apple review. Check the release setting first. |

Dry run always wins. Clarify conflicting requests before changing anything, including
`--ship` with `--no-ship` or either partial mode, both partial modes together, skipping
the only requested material, or a beta channel with `--sync`.
A channel alone selects a target. A request to prepare, merge, upload a build or make a draft
ready for review does **not** authorize submitting it. Treat an explicit request to submit for
review like production `--ship`. Release of a manually held version is a separate action.

Examples

- `/prepare-release 1.1 --dry-run` previews the release plan without changing Git or Apple.
- `/prepare-release --media-only --pr` refreshes images and opens a PR.
- `/prepare-release --copy-only --sync` updates the draft text and leaves the build in place.
- `/prepare-release --channel testflight --ship` delivers the intended main build to internal testers.

## Establish the candidate

1. Inspect `git status --short --branch`, the requested ref and the release target. For edits, fetch
   with `git fetch origin main` and use a dedicated branch from `origin/main` unless the user supplied another base.
   Use a separate worktree to preserve unrelated work. Reuse an existing prep branch when resuming.
2. Read both project-level `MARKETING_VERSION` values in `MonkeyBoard.xcodeproj/project.pbxproj`.
   Compare them with the last **distributed** iOS version, any pending version and selected build in
   [App Store Connect](https://appstoreconnect.apple.com/apps/6848937481/distribution/info).
   Map the shipped build number to its TestFlight upload job summary and the run's
   `headSha`. The “Last commit” in tester notes may identify a PR commit before squash.
   Inspect `git log --oneline "$shipped_sha"..origin/main` for user-facing changes. A recent
   beta, Git tag or draft alone cannot establish the shipped baseline. If access is missing,
   continue local work and mark assumptions.
3. Honor an explicit version (strip a leading `v`). For the first release or an existing matching
   draft, keep the intended marketing version. Otherwise recommend a minor bump for new features
   and a patch for fixes, avoiding a second bump when the project already has the next version.
   Explain the choice. Resolve conflicts with an existing draft before creating another one.
   When changing the version, update Debug and Release together. The app and extension inherit
   it. Leave `CURRENT_PROJECT_VERSION` alone. CI stamps build numbers independently per channel.

For beta-only delivery, default to the requested main build and skip storefront and Pro edits.
For a scoped sync, change only the requested fields or images. Check claims against the build
selected in the draft, even when its version matches main. If its behavior is uncertain or
different, hold the affected changes and explain the difference. Keep the selected build.

## Prepare and verify

- Compare user-facing changes against `README.md`, `PRODUCT.md`, `PRIVACY.md`, the app and
  extension. Check free versus Pro behavior, practice versus installed keyboard, Full Access
  and device or OS requirements. Preserve the playful banana stand voice. Pair each joke with
  a concrete benefit people can see. Use fictional messages that demonstrate the feature.
- For copy, edit `fastlane/metadata/en-US/`, `fastlane/metadata/copyright.txt` and
  `fastlane/metadata/review_information/notes.txt` as needed. Keep the privacy and Terms links
  in the description. For updates, write user-facing What's New in `release_notes.txt` under
  the locale. `fastlane/release_notes.rb` generates tester notes. Keep private contacts and
  credentials out of Git, logs and PRs.
- Compare `fastlane/pro/{Monthly,Annual,Lifetime}/` with `Tests/MonkeyBoard.storekit` and
  Apple's actual products. Check trial eligibility, prices, restore instructions and IDs.
  The StoreKit fixture only changes local tests. See `Scripts/test-store-listing.py` for limits.
- Refresh media when the UI, offer, claim or scene changed, or when requested. Follow
  [Capture and review](references/media.md). **Commit the final PNGs and changed preview movies** with
  the copy when preparing a PR. Raw captures, result bundles and scratch exports belong in ignored `build/`.
- Run `Scripts/ci.sh --delivery` on the complete checkout, including after a partial refresh.
  For version or binary changes verify the unsigned archive with `Scripts/ci.sh --archive`
  and run relevant tests. Confirm CI for the candidate. Follow the hardware checklist in
  `README.md` and the sandbox checks in `fastlane/Delivery.md`. Report unavailable tests
  separately. A simulated transcript and local StoreKit purchases cannot verify a real mic or
  the signed app's entitlement transfer to the installed keyboard.

## Deliver only the requested scope

For a requested PR, stage only intended files, inspect the staged diff and open it against
`main` with the version, checks and outstanding device tests. For an authorized merge, handle
feedback, wait for required CI and the merge queue, then verify the landed commit. No empty PRs.

**Beta delivery.** Read [the deployment workflow](../../../.github/workflows/deploy-testflight.yml).
A main push ordinarily starts TestFlight and Firebase. Changes confined to Markdown,
`Screenshots/**` and `fastlane/screenshots/**` skip this deploy. A merge neither updates
the Apple listing nor submits a release. Don't create a GitHub Release to trigger delivery.

For an authorized beta or needed production build, verify the intended source landed and
inspect existing runs before dispatching. Reuse a valid matching build for the requested
channel. If delivery is already in progress, watch it.
For a missing build, verify the current main SHA matches the intended candidate. Map
`target` to `testflight`, `firebase` or `all` for both. Production uses `testflight`.
Set `sha` to the intended main commit. Run these steps individually.

```bash
gh run list --workflow deploy-testflight.yml --commit "$sha" --limit 5 --json databaseId,event,headSha,status,conclusion,url
# Only when a new upload is needed and authorized
gh workflow run deploy-testflight.yml --ref main -f target="$target"
# Identify the matching run before watching it
gh run watch "$run_id" --exit-status
```

Identify `run_id` by workflow, event, SHA and time. Verify each requested job actually ran.
Check `Release processed build to internal testers` separately from upload. Report skips or
processing failures. Verify the version, build number and SHA in the upload summary.
A Firebase preview cannot serve as the App Store binary. If the candidate hasn't landed,
report the dependency and leave delivery pending.

**Apple draft and submission.** For `--sync` or production shipping, follow
[App Store Connect](references/app-store-connect.md). Use the requested version and build,
preserving an existing selection on a listing-only refresh. When media is in scope, run the
[App Preview sync](references/app-store-connect.md#sync-app-previews) after confirming the selected
build and before Add for Review. Verify the complete draft before
any authorized submission. Never dispatch a second upload or submission on an ambiguous result.
Read back the actual state first.

Finish with the chosen version and reason, source commit, build, assets changed, checks,
PR and run links where applicable, [Apple review status](https://appstoreconnect.apple.com/apps/6848937481/distribution/reviewsubmissions)
and any blockers. Distinguish prepared files, a beta delivery, a saved draft, a submitted
version and a public release.
