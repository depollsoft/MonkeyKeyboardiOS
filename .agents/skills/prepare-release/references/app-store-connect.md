# App Store Connect

Use the signed-in browser or the official App Store Connect API with the developer's
configured credentials. Keep signing keys, tokens, upload URLs and private review contacts
out of logs and artifacts. If access is missing, continue repository prep and report
the blocked remote operation. GitHub Actions secrets are for the workflows that own them.

## Read first

- Verify team, app ID `6848937481`, bundle `xyz.depollsoft.monkeykeyboard`, iOS and `en-US`
  against [Delivery.md](../../../../fastlane/Delivery.md). Fetch the current listing, relevant
  product versions, selected build and any [draft submissions](https://appstoreconnect.apple.com/apps/6848937481/distribution/reviewsubmissions).
  Resolve IDs from that app each run. Record the existing item membership before editing.
- Match the requested marketing version. Reuse the intended editable version. If a new version
  is needed and authorized, [create it on the existing app](https://developer.apple.com/help/app-store-connect/update-your-app/create-a-new-version/).
  Preserve other locales, drafts and pending reviews. Stop the affected writes on a conflicting
  draft, an unexpected app or a version already submitted.
- For a listing-only update, map the selected build to the deployment run and verify each
  changed claim and capture against its source. If Apple's selected build is older than
  main, changes made since that build may need to wait for the next release.
- Compare before writing. Use reviewed local files for the requested fields. For shipping,
  verify their source and the intended binary changes are on main. If a remote edit would be
  lost, reconcile it with the user. Avoid unrelated edits to pricing, trial offers, storefronts,
  release timing, privacy, age ratings, rights, compliance declarations and agreements.
  Obtain explicit authorization for publishing privacy answers, accepting declarations
  or changing commercial terms. Keep prior decisions scoped to the request that granted them.

## Sync only the requested differences

| Destination | Local source and checks |
| --- | --- |
| App information localization | Name, subtitle and privacy URL from `fastlane/metadata/en-US/`. |
| iOS version and localization | Copyright from `fastlane/metadata/copyright.txt`, description, keywords, promotional text, marketing URL and support URL from the locale folder. Send What's New for updates. |
| App Review information | `fastlane/metadata/review_information/notes.txt`. Verify whether sign-in is required and that an authorized private contact is set. |
| Product page screenshots | Use the [device table](media.md) and the version localization's screenshot sets. Preserve numeric order within each display type. |
| App previews | [Sync the two US movies](#sync-app-previews) with the preview-only Fastlane lane. |
| Pro products | Match both `apple_id.txt` and `product_id.txt` in each plan folder. Sync display name, description, review notes and the selected plan's review screenshot to the matching record. |

With the API, use the appropriate app info localization, App Store version localization,
App Store review detail, subscription or non-consumable localization. Read Apple's current
[asset upload procedure](https://developer.apple.com/documentation/appstoreconnectapi/uploading-assets-to-app-store-connect).
Reserve each asset, upload the requested byte ranges with Apple's headers, commit its
checksum and poll for processing. Verify size, checksum, order and successful delivery
after re-reading. For identical assets, skip the upload. Compare within the correct
locale, display and position, since filenames can differ.

Back up any existing asset that needs replacement. Upload and verify its replacement before
removal where capacity allows. If the slot is full or single-image, verify a recoverable copy
and authorization before removing anything. Use bounded retries for delayed reads, then
report mismatches and preserve recoverable state. Inspect failed responses before retrying.

A Ready for Review item can be locked for edits. If Apple requires detaching it, verify that
the draft is unsubmitted and the exact item is authorized for this change. Remove only that
item's association. Restore that version to the same draft even if the edit fails. Verify the
original membership and selected build. Never delete a product or cancel a submission as a shortcut.

## Sync App Previews

During `--sync` (including `--media-only --sync`) and production `--ship`, run the following
from the verified release checkout **after** checking the selected build and **before**
Add for Review. Skip this step for dry runs, local prep, beta delivery, `--copy-only`,
`--skip-media` and requests that exclude previews. Check the [captures](media.md#app-previews)
against the selected build first. Use its actual iOS marketing version and build number.

```bash
bundle exec fastlane ios sync_previews version:"$version" build:"$build" apply:true
```

Use [the configured Apple credentials](../../../../fastlane/Delivery.md#sync-app-previews).
For a local key under `~/.private_keys/`, verify its ID and team issuer in App Store Connect
and set the IDs and path for the command only. Use Ruby 3.3 and the repository bundle.
The lane compares both slots before writing, verifies delivery and preserves unknown media.
Omit `apply:true` for a read-only comparison. Apple locks videos at Ready for Review. For a
locked, unsubmitted draft that needs changes, follow the association rules above. Never withdraw
a submitted version. If verification fails or a write times out, read the current state before
retrying and hold submission until the two previews are verified. Report the results for each slot.

## Build and review

1. For full draft work, [select the intended build](https://developer.apple.com/help/app-store-connect/manage-builds/choose-a-build-to-submit/).
   Verify the app, version, build number, source SHA, successful processing, expiration and
   export compliance. Cross-check the TestFlight upload summary against the run SHA. A higher TestFlight number
   alone is insufficient. Keep the current build for listing-only changes.
2. Check the public links and privacy answers against `PRIVACY.md`, `Keyboard/PrivacyInfo.xcprivacy`
   and actual data flows, including optional theme downloads. Check age rating, content rights,
   pricing, availability, regional restrictions and release timing. Surface unanswered declarations
   and obtain any missing decisions. Publishing privacy answers makes a separate commitment.
3. For the first release, include the iOS version, Pro subscription group, Monthly, Annual
   and Lifetime in one draft. Verify the group contains both subscriptions at the intended
   service level. Lifetime is a non-consumable. Follow [Apple's purchase review rules](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase/)
   for later updates. Avoid resubmitting unchanged approved products.
4. **Add for Review** assembles a draft. Re-read the selected build, localization, screenshots,
   review materials, item versions, states and submission date. Stop here for draft work.
5. **Submit for Review** sends every item in the draft to Apple. Proceed only with explicit
   submission authorization covering this version, build and included items. Resolve blockers
   and flag unverified hardware or sandbox behavior before proceeding. Confirm the intended
   manual, automatic or scheduled release setting. Automatic release can publish after approval.
   Follow [Apple's submission procedure](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app/).
   Verify the submission date and actual resulting state. On timeout, read the status before
   any retry. Report the review link and distinguish submission from approval or availability.
