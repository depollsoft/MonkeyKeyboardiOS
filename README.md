# MonkeyBoard

<img src="Screenshots/Icon-Default.png" alt="MonkeyBoard" width="96">

A native iOS keyboard for two-thumb typing on iPhone Duo, with full support for 20 languages across Latin, Cyrillic, Arabic/Persian, Hebrew, and Greek scripts (English bundled directly; Spanish, French, German, Portuguese, Italian, Russian, Arabic, Turkish, Indonesian, Vietnamese, Dutch, Polish, Persian, Ukrainian, Swedish, Hebrew, Greek, Czech, and Romanian via Apple On-Demand Resources). Swipe through words or type one letter at a time. Completions appear above the number row. Comma and period have dedicated keys, and every letter carries its long-press symbol (plus accents and script variants). Hold the settings gear to switch languages while typing. Unfold the phone for split keys with center keys duplicated under either thumb. Fold it for a single compact layout.

![Installed keyboard on iPhone Duo](Screenshots/23-installed-dark.png)

[Compare all three layouts, gestures, symbol pages and both displays](Screenshots/README.md)

## Try it

1. Open `MonkeyBoard.xcodeproj` in Xcode. Select the **MonkeyBoard** scheme and an iOS 18 or later destination. Use an iOS 27.1 or newer Duo simulator to see both displays.
2. For a physical phone, select your signing team for both **MonkeyBoard** and **KeyboardExtension**. If you change the bundle IDs, keep the extension ID prefixed by the app ID. Build and run.
3. Try typing in the app. It uses the same keys and gestures as the extension.
4. For other apps, go to **Settings → General → Keyboard → Keyboards → Add New Keyboard**. Choose **MonkeyBoard**. In a text field, hold the globe and select it.
5. Tap the globe on the practice keyboard or in the app header to switch to the current system keyboard. If needed, hold the system globe and choose **MonkeyBoard** to try the installed extension in the same text field. Tap **Back** to return to practice with your text intact.

## MonkeyBoard Pro

The practice keyboard includes every tool for free. In other apps, typing, swipe, split and one-handed layouts, correction, the dictionary, phrase learning, emoji, Paste and raw dictation remain free. Pro adds Clean and spoken edits, Prompt and Rewrite on supported devices, opt-in clipboard history and color themes (20 built-in palettes plus imports from [iTerm2-Color-Schemes](https://iterm2colorschemes.com)). These features need Allow Full Access in the installed keyboard. Prompt and Rewrite also require Apple Intelligence on iOS 26 or later.

Tap **Pro** next to **Set Up** at the top of the app, or choose **Set Up → MonkeyBoard Pro**. Choose a monthly or annual subscription, or buy lifetime access once. Apple shows local prices. Eligible customers can start with seven days free on annual. Subscriptions renew automatically unless canceled. To change plans, use **Manage Subscription**. To recover a purchase with the same Apple Account, tap **Restore Purchases**.

The app requests a background check at renewal. If iOS defers it, reopen MonkeyBoard to update access, then switch back to the keyboard. If Pro expires, previously enabled clipboard history pauses (its switch remains available to erase saved clips) and the installed keyboard returns to the System palette while keeping your saved theme choices.

[Privacy policy](PRIVACY.md) · [Terms of use](https://www.apple.com/legal/internet-services/itunes/dev/stdeula/)

## Keyboard settings

In any app where MonkeyBoard is active, tap the gear or hold **?123**, then tap **Done** to return to typing. These choices persist across apps. The companion app has separate preview settings for trying changes.

- **Layout** controls keyboard height (Short, Standard or Tall), tool placement, one-handed mode (Left, Off or Right), the number row, corner hints, split typing and theme (Adaptive or Classic). Adaptive uses Liquid Glass on iOS 26 and newer (translucent material on iOS 18) so keycaps pick up colors from content behind the keyboard, falling back to solid keys when Reduce Transparency is on. Classic keeps solid opaque keycaps. Standard is about the height of Apple’s split keyboard on the open Duo. Hiding the number row makes it shorter still. Turn off **Split on wide screens** for a continuous row of letters. Hiding symbol hints keeps the holds active.
- **Typing** controls automatic correction, capitalization, smart dictation cleanup, swipe typing, the double-space period shortcut, optional phrase learning and the active keyboard language (also reachable by holding the settings gear).
- **Feedback** controls the haptic strength (Off, Light, Medium or Firm), key previews, keyboard clicks and the delay for held symbols (200, 300 or 450 milliseconds). Hardware and system settings determine the feedback you feel or hear.
- **Themes** (practice editor and MonkeyBoard Pro) switches the Light or Dark color palette directly inside the keyboard between **System**, 20 built-in palettes (Monkey Dark/Light plus popular themes from [iTerm2-Color-Schemes](https://iterm2colorschemes.com)), and any custom themes imported in the companion app. Tap the palette button in the companion app to try Light and Dark mode slots separately, preview palettes on a live mini-keyboard, or search and import any of 400+ schemes from iTerm2ColorSchemes.com. Color themes apply in the installed keyboard when MonkeyBoard Pro and **Allow Full Access** are active.

## Choose a layout

| Layout | Paste and dictation | Space bars |
| --- | --- | --- |
| [Outer edges](Screenshots/01-outer.png) | Beside the two thumb groups when space allows | Wide on the unfolded Duo |
| [Bottom row](Screenshots/02-bottom.png) | Between ?123 and comma, and between period and Return | Shorter |
| [Toolbar](Screenshots/03-toolbar.png) | Share the suggestion row above the digits | Wide |

Toolbar is the default for new installs. Existing choices are preserved. Outer edges uses the bottom row when the keyboard is too narrow for side keys. The keyboard follows the system appearance, including [dark mode](Screenshots/04-dark.png).

## Keys for each kind of field

The keyboard follows what the text field asks for.

| Field | What changes |
| --- | --- |
| Email | **@** replaces comma (hold it for a comma). Hold period for `.com` and other endings. |
| Web address | **/** replaces comma, with the same period hold. |
| Search or address bar | Hold period for `.com`. |
| Social post | Adds **@** beside period when there is room. Hold it for #. |
| Numbers and punctuation | Opens on the symbols page and stays there after a space. |
| Whole or decimal number | A large digit pad. **ABC** opens the letters and **123** returns. |

On the unfolded Duo, the digit pad sits under the right thumb. Left-handed mode moves it to the other side.

In email and web address fields the keyboard doesn’t capitalize the first letter or add spaces between swiped words. iOS uses its own keyboard for passwords and phone number pads.

### Email suggestions

In an email field, type **@** to complete common domains. To see addresses from your contacts too, open **Set Up → Suggest Contact Emails** in the app and allow access. Then type part of a name or address and tap a match. In other apps this also needs **Allow Full Access**. Contacts are read on the device while an email field is open and are never saved or sent.

## Swipe typing

1. Start on a letter and immediately slide through the letters in a word. Cross the empty middle on a split display as needed. Either G and either V work. For doubled letters, pass over the key once. The line behind your finger fades as you go, or stays until you lift when Reduce Motion is on.
2. Lift to insert the best match. Swipe again to start a new word with a space between them. Closing punctuation attaches directly to the word; a letter, digit or opening mark gets a space first. If you tap out a word and then swipe the next one, the tapped word is corrected as if you had pressed Space, so “i” becomes “I”.
3. Tap an alternative above the digits to replace the word. Immediately tap Delete to remove the swiped word and keep the space before it. If the swipe also corrected the word you had tapped before it, Delete again restores your spelling. Once you move the cursor or type more, Delete returns to normal.

Swipe typing runs locally and is enabled by default. It combines the shape of the path with an [on-device model of finger movement](Keyboard/Words.md#swipe-gesture-model). When the field allows correction, words before and after the cursor help rank the matches. Words with identical paths, such as “to” and “too”, use sentence context first and keep alternatives in the suggestion bar. Type unusual names, code and unlisted words with regular taps.

Auto-Correction defaults to on and respects an explicit off setting. In ordinary text fields it corrects common mistakes, dropped letters and missing apostrophes when you press Space or type punctuation. At the start of a sentence, typing “Lets” and pressing Space gives you “Let's”. In “she lets me”, the verb stays unchanged. For more ambiguous words, the keyboard can wait one word for context. Typing “Ill be” and pressing Space gives you “I'll be”, while “I feel ill” stays as typed. In “I think its a” the next word helps the keyboard restore “it's”. It keeps “its” in “its own”. “Id go” becomes “I'd go”, while “the id card” stays as typed. This works whether you tap or swipe the second word. Delete immediately to restore your spelling, then enter the delimiter again to keep it. The keyboard skips corrections for selected text, midword edits and fields that disable correction.

It also fixes words spelled the way they sound. “Seperately” becomes “separately” and “definately” becomes “definitely”, even though those keys are far apart. British spellings such as “colour” stay as typed. All 20 languages have their own list of common misspellings and rules for letters that sound alike, so Spanish “exepcion” becomes “excepción” and German “garnicht” becomes “gar nicht”. The next word can settle an accent too: “no se nada” becomes “no sé nada”, and Italian “questo e vero” becomes “questo è vero”.

When typing quickly, two slips in the same word can still be recoverable. For example, a swap and a repeated key in “I made a misatkee” can give you “I made a mistake” on Space. The bold suggestion shows what Space will insert. The keyboard also looks at where your fingers landed, so several near misses in a word, or a tap on the edge of the wrong key that spells another word, can be fixed. If you hit U right beside I in “I know thus”, Space gives you “I know this”.

## Learn phrases

**Learn phrases** is on by default. To change it, tap the gear on the keyboard and choose **Typing**. The practice keyboard and installed keyboard have separate switches and learn independently.

Type “afternoon coffee break” twice, ending each time with a space or punctuation. Next time, after “afternoon ” the bar can offer “coffee” and “coffee break”. Type “afternoon coffee br” to complete “break”. The keyboard favors more frequent phrases and matches to both preceding words. Tap to insert a suggestion. Learning leaves Auto-Correction and your saved dictionary alone.

The keyboard learns from completed words you tap, swipe or accept at the end of ordinary text fields. It skips selected text, existing host text, pasted text, dictation and fields that disable correction or are marked sensitive. Learned phrases can appear across apps where you use the installed keyboard.

**Turn Learn phrases off to erase what this keyboard learned.** A protected local cache holds short fingerprints of phrases seen once and counts for up to 512 repeated two- or three-word phrases. It stays on this device. If iOS clears the cache, your switch setting stays the same.

## Type and edit

- A small typo needn’t stop completion. For example, type “see you tomro” and tap “tomorrow”, or type “a cup of ocff” and tap “coffee”. If an existing word looks out of place, check the bar for a nearby spelling. In “did you now”, the keyboard offers “know” and leaves “now” alone when you press Space.
- The bar can offer uncommon words such as “newsletter” from “newsle”. It also recognizes familiar words in the current draft sooner. If you just mentioned “cheesecake”, try typing “ch” again.
- Tap a suggestion to complete a word. The first suggestion in quotes keeps your spelling, and when the keyboard assumed that word was misspelled, adds it to your local dictionary for future autocompletion. Manage saved words from the Dictionary button in the companion app. Typing punctuation after a completed word removes the space the keyboard just added.
- Tap a key to type its main character. Hold still for 300 milliseconds to see the alternate, then release. Slide away after the preview appears to cancel.
- Hold **C** for an apostrophe, **V** for a colon, **N** for an exclamation mark and **M** for a question mark. Hold comma for slash and period for an ellipsis.
- Tap **?123** for symbols, \`=\\<\` for more, and **ABC** to return. Swipe along a space bar to move the cursor. Swipe left or right across the toolbar to shift the keyboard one notch into left- or right-handed mode, and swipe back or tap the side controls to return to full width. Double-tap Shift for Caps Lock. Tap Shift again or go to **?123** to turn it off. Hold Delete to repeat. Keep holding and it removes whole words.
- Tap **Paste** to insert plain text. Hold it for [clipboard history](#clipboard-history). The app also lets you copy your practice text.
- Tap the microphone for on-device dictation. The preview shows what the keyboard heard. Lighter words can still change as you speak. Tap **Insert** to finish.

### Fix a mistake while dictating

With **Clean** on, you can correct yourself as you speak.

| Say | Inserted text |
| --- | --- |
| Can we meet on Friday, I mean Thursday at four? | Can we meet on Thursday at four? |
| Email Nora the slides before lunch. Sorry, I meant Lena. | Email Lena the slides before lunch. |
| Pick up bread and cheese. Replace cheese with milk. | Pick up bread and milk. |
| Call Lee tonight. Change Lee to Sam. | Call Sam tonight. |
| I can help tomorrow afternoon. Delete the last two words. | I can help. |
| Buy apples. Scratch that. Buy oranges. | Buy oranges. |

Pause before an editing command. **Change** and **replace** look for one matching word or short phrase in the most recent sentence. **Delete the last sentence** needs a clear sentence boundary. Edits stay within the current recording and stop at quotes and line breaks. If the wording is ambiguous, you may still see the command in the result.

You can also say “comma”, “question mark”, “colon”, “semicolon”, “new line” or “new paragraph”. Say “open parenthesis” and “close parenthesis” around an aside, or “open quote” and “close quote” around reported speech.

Cleanup runs when you tap **Insert**. Local rules handle common corrections, fillers, repeated words and punctuation. On iOS 26 and later, Apple’s on-device language model also proofreads the result when available. If the model takes too long or changes details such as a name or number, the keyboard uses the rule-based version.

Choose **Raw** to keep the recognized words with light spacing and capitalization. After a cleaned insertion, tap **Use raw** to recover the original wording or **Undo** to remove the insertion.

### Prompt the on-device model to write

Switch the dictation panel to **Prompt**, or hold the microphone key, to speak instructions instead of the literal words. For example, say "Write me a letter apologizing for being late to soccer practice" and tap **Write**. MonkeyBoard cleans up spoken fillers and self-corrections, adapts the register to the active field using iOS conversation context (`UIConversationContext`), field traits, and nearby text around the cursor, and streams the draft from Apple's on-device language model on iOS 26 and later.

Tap the inline context chip in the dictation header to switch between **Auto**, **Text**, **Slack**, **Email**, and **AI** for the current prompt. When text is selected in the field, Prompt mode switches to **Rewrite** to edit only the selection without repeating surrounding text. After insertion, tap **Rewrite** in the suggestion bar for another take, or tap **Undo** to remove the draft and restore any replaced selection. Delete removes one character at a time and leaves the rest of the draft in place. Prompt mode and manual context presets reset for the next dictation and are disabled in password, code, and payment fields. Everything stays on device and requires Apple Intelligence to be enabled.

### Emoji

Tap the smiley in the toolbar. Choose a category or tap **Search emoji** and type or swipe an English name or keyword on your regular keys. The query and matches share the toolbar. Tap a match to insert it, or press **Search** to expand the results. Tap the query to edit it again.

While searching, Delete and space-bar cursor gestures edit only the query. When Paste and Dictate normally sit beside the keys, hyphen and apostrophe take their places during search. Hold a supported emoji to choose a skin tone, or use the VoiceOver action. Tap **ABC** in the toolbar to return to your message.

The clock shows the last 30 emoji you chose on this device. Tap the trash can in Recents to clear them. Emoji work with Full Access off.

### Clipboard history

Hold **Paste** and turn on **Clipboard history** to keep up to 20 recent text clips. The installed keyboard needs **Allow Full Access** for this. The practice keyboard has its own switch and history. Both start off.

- Turning history on includes the current clipboard. After that, MonkeyBoard saves text when you tap **Paste** or open history. It never reads the clipboard in the background, so iOS asks for paste permission only when you turn on or open history with something new copied from another app. Copies you overwrite before then are unavailable. The practice keyboard ignores copies made while Set Up, Dictionary or Pro is open.
- Tap a saved clip to insert it. Use the × beside a clip to remove it, or the trash can to clear history. Turning history off deletes all saved clips. These actions leave the system clipboard alone.
- Clips stay in a protected local cache that iOS can purge. Duplicate clips move to the top. Blank text and clips larger than 4,096 UTF-8 bytes are skipped. In recognized sensitive fields such as one-time codes, the keyboard hides saved clips and pauses capture. **Copied text can still contain secrets**, so leave history off when handling sensitive information.

### Set up dictation in other apps

1. Open **MonkeyBoard → Set Up → Enable Dictation**. Allow Microphone and Speech Recognition. Setup requests permission without recording.
2. Turn on **Allow Full Access** for MonkeyBoard under **Settings → General → Keyboard → Keyboards**.
3. In a text field, tap the MonkeyBoard mic. Wait for **Listening on device**, speak, then tap **Insert** or **Cancel**. You stay in the same app. The mic stops on either action, when you leave the keyboard, or when the host app becomes inactive.

If setup is incomplete, the keyboard shows instructions in place. If the mic is unavailable, check permissions and try again. You can also use the globe key to switch to Apple’s keyboard.

### Per-app themes

iOS does not expose the active app to keyboard extensions, so MonkeyBoard supports per-app themes in two App Store-safe ways (both require **Allow Full Access** and Pro for color themes in other apps):

- **MonkeySSH automatic sync:** Companion apps signed by the same team can publish their active theme to the shared Keychain (`$(AppIdentifierPrefix)xyz.depollsoft.monkeykeyboard`, service `xyz.depollsoft.monkeykeyboard.theme-override`, account `companion`) while in the foreground and delete it on background. MonkeyBoard matches it automatically.
- **Any app via Apple Shortcuts:** MonkeyBoard provides silent background App Intents (**Set Keyboard Theme** and **Reset Keyboard Theme**). Create a Personal Automation in **Shortcuts → Automation** for **App → Is Opened** (**Run Immediately** on, **Notify When Run** off) calling **Set Keyboard Theme**, and a matching **Is Closed** automation calling **Reset Keyboard Theme**.

## Privacy and iOS constraints

Typing works with **Allow Full Access** off. The extension declares optional [Full Access](https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard) for clipboard availability, settings sync and inline dictation. Leave it off if you prefer to paste from the text field’s edit menu. The Paste key uses [UIPasteControl](https://developer.apple.com/documentation/uikit/uipastecontrol). Clipboard history reads text from [UIPasteboard](https://developer.apple.com/documentation/uikit/uipasteboard) only when you turn it on or open it. MonkeyBoard stores keyboard preferences locally and processes dictation on device. The keyboard makes no network requests. The companion app uses Apple’s StoreKit for products, purchases and entitlement checks, sharing only the Pro plan and expiration date through the existing device Keychain. In the companion app, searching or browsing the optional iTerm2ColorSchemes.com theme pack fetches scheme listings and `.itermcolors` files from GitHub only when you request them. [Learn phrases](#learn-phrases) saves repeated phrases on this device by default. Turn it off under **Typing** to erase them and stop learning. The containing app and extension have no third-party dependencies.

The keyboard uses WebKit for microphone input during dictation. A bundled, local document renders the mic icon and passes mono audio buffers to the on-device speech recognizer. The document cannot load remote resources. This approach is experimental and may stop working in future iOS versions. The companion app’s practice keyboard uses native audio capture. Neither path keeps a background recording session or saves transcripts to the shared keychain. Speech recognition prefers Apple’s on-device `SpeechAnalyzer` / `DictationTranscriber` on iOS 26+ with an on-device `SFSpeechRecognizer` fallback.

iOS switches to Apple’s keyboard in secure fields, password and username login forms, credit card fields, phone number fields and apps that disallow keyboard extensions, so Password AutoFill works automatically and returns to MonkeyBoard afterward. On standalone email fields and one-time code fields where MonkeyBoard stays active, iOS does not show its QuickType AutoFill or SMS code bar above a custom keyboard. Use the text field’s AutoFill menu or switch briefly to Apple’s keyboard with the globe key. MonkeyBoard turns off auto-correction, double-space period and word suggestions on those literal fields.

This build targets English QWERTY. Suggestions combine the iOS English spelling dictionary, two bundled prediction models and any words you explicitly save to your local dictionary in the app. The English word predictor considers up to eight tokens from the current sentence. When two spellings are close, the keyboard can offer both and keep what you typed when you press Space. Both bundled models use the live text around the cursor. Optional phrase learning ranks suggestions separately.

## CI, TestFlight, and Firebase App Distribution

[CI](https://github.com/depollsoft/MonkeyBoardiOS/actions/workflows/ci.yml) runs the tests and verifies an unsigned iOS archive. [Deploy TestFlight](https://github.com/depollsoft/MonkeyBoardiOS/actions/workflows/deploy-testflight.yml) signs the archive that the merge queue tested and delivers it to internal TestFlight and Firebase App Distribution. Adding the `ready-for-ci` label to a pull request runs [PR Preview iOS](https://github.com/depollsoft/MonkeyBoardiOS/actions/workflows/preview-ios.yml) and distributes the immutable archive through [Firebase Distribution](https://github.com/depollsoft/MonkeyBoardiOS/actions/workflows/firebase-distribution.yml). See the [signing and delivery guide](fastlane/Delivery.md) for setup details. Run `Scripts/ci.sh` locally on a Mac with Xcode and an iPhone simulator.

## Development

- `Keyboard/` contains the shared layout, typing state, gesture handling and key views.
- `Extension/` hosts the keyboard in a UIInputViewController. `App/` contains the SwiftUI playground and setup guide.
- Use **Product → Test** to run unit and UI tests. The UI suite exercises swipes, alternatives, correction undo, long presses, editing, emoji search and skin tones, clipboard history, paste, layout selection and dictation cleanup in the playground.
- Run `Scripts/ci.sh --unit-catalyst` for unit tests without a simulator. Local test-only runs reuse `build/ci/DerivedData` in each checkout. Concurrent runs use a temporary directory when the cache is busy. To start clean, pass `--derived-data "$(mktemp -d)"`.

For the final hardware check, type two-handed in a regular text field and a terminal on both displays. Check held punctuation, repeat deletion, the cursor, the globe menu, Paste with Full Access off and on, and inline dictation. After setup, quit MonkeyBoard. In another app, dictate twice, cancel once, and hide the keyboard mid-sentence. Check that the host stays in front and the microphone indicator clears between recordings.

The swipe, prediction and multilingual benchmarks reuse Swift compiler jobs in `~/Library/Caches/MonkeyBoard/Swift` when Xcode supports caching and the directory is writable. Concurrent runs take turns compiling, then reload the models and score their own examples independently. Set `MB_BENCHMARK_CACHE=0` to build without the cache.

### Measure swipe typing

On a Mac with Xcode, compare the current decoder with an earlier revision on the same gestures. The default run needs no downloads.

```bash
Scripts/benchmark-swipes.sh --revision d71b8b2
Scripts/benchmark-swipes.sh
```

The benchmark reports the first choice, inclusion in the three suggestions, strokes returning no word, and decoder latency. It covers centered and imprecise gestures on continuous and split keyboards, plus short thumb rolls that should stay taps. Use `--vocabulary` for 24,000 gestures, `--verbose` for misses or `--no-context` for recognition without surrounding words. For [replay of recorded swipes](Keyboard/Words.md#measure-swipe-recognition), pass a local JSONL file.

### Measure autocorrect and completion

Run `Scripts/benchmark-predictions.sh` for an offline check on 50 messages. Add `--revision <commit>` to compare against an earlier keyboard using the same examples. The [prediction evaluation guide](Keyboard/Words.md#measure-prediction-quality) covers conversation samples, recorded phone taps, wrong replacements and potential taps saved.

### Measure dictation cleanup

On a Mac with Xcode, compare the same examples on two revisions without switching branches.

```bash
Scripts/benchmark-dictation.sh --revision ff6dccc
Scripts/benchmark-dictation.sh
```

Add `--verbose` to see mismatches. The default runs the production cleanup rules in Mac Catalyst. Add `--model` on a Mac with Apple Intelligence to include optional proofreading and its normal timeout. Model results can vary by device, software version and system load.

- [Text examples](Tests/DictationExamples.tsv) cover 104 edits and 24 sentences to preserve. The examples were written before this change and used during development.
- [Speech replay](Tests/DictationSpeech.tsv) contains 50 cleanup prompts and 10 ordinary sentences. Each was spoken with the built-in Samantha and Daniel voices at 165 words per minute. The last two columns are the English on-device DictationTranscriber results on macOS 27.0.1. The benchmark feeds those fixed transcripts to the cleaner. No audio, microphone or network is needed. This set also informed follow-up fixes.

An exact match includes capitalization, punctuation and line breaks. Word edits count insertions, deletions and substitutions against the intended text after folding case and ignoring punctuation except apostrophes and underscores. Speech replay scores include recognition errors. They measure these synthetic examples only.

## License

This project is licensed under the MIT License. See [LICENSE](LICENSE).

The English word list in `Keyboard/English.txt` is adapted from FrequencyWords and stays under CC BY-SA 4.0. The bundled context model in `Keyboard/ContextModel.bin` combines Google Books Ngram data (CC BY 3.0), SymSpell's bigram dictionary (MIT) and frequency estimates from English conversations in Topical-Chat. The compact word predictor in `Keyboard/EnglishPredictor.bin` uses the same English vocabulary and Topical-Chat training split, plus original short message examples. The swipe model trains on [FUTO swipe recordings](https://huggingface.co/datasets/futo-org/swipe.futo.org) (MIT) and simulated paths through the English vocabulary. See [Keyboard/Words.md](Keyboard/Words.md) for sources, rebuild instructions and benchmarks.

The offline picker uses [Unicode Emoji 17.0](https://www.unicode.org/Public/17.0.0/emoji/emoji-test.txt) and [CLDR 48 English annotations](https://raw.githubusercontent.com/unicode-org/cldr-json/48.0.0/cldr-json/cldr-annotations-full/annotations/en/annotations.json). To rebuild `Keyboard/Emoji.txt`, download those files and the [Unicode license](https://www.unicode.org/license.txt) as `emoji-test.txt`, `annotations.json` and `license.txt` in one folder. Run `python3 Scripts/prepare-emoji.py path/to/folder`. The generated resource includes the license.
