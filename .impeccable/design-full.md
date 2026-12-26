---
name: MonkeyBoard
description: Split-first iOS keyboard combining iPhone Duo geometry with Pixel-style alternate symbols and on-device dictation.
colors:
  monkey-teal: "#006e63"
  monkey-teal-dark: "#45d9c2"
  monkey-teal-deep: "#006359"
  swipe-trail: "#05a191"
  icon-teal: "#14756c"
  icon-teal-dark-top: "#35605f"
  icon-teal-dark-bottom: "#233d40"
  icon-green: "#7cff8a"
  icon-silhouette: "#121417"
  classic-canvas-light: "#dfe2e8"
  classic-canvas-dark: "#292929"
  classic-keycap-light: "#ffffff"
  classic-keycap-dark: "#545454"
  key-popup-dark: "#6b6b6b"
  dictation-card-dark: "#3b3b3b"
  picker-surface-dark: "#3d3d3d"
  dictation-primary-fg-dark: "#141414"
  system-blue: "#007aff"
typography:
  app-title-wide:
    fontFamily: "SF Pro, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "28px"
    fontWeight: 700
    lineHeight: 1.2
  app-title-compact:
    fontFamily: "SF Pro, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "20px"
    fontWeight: 700
    lineHeight: 1.25
  key-letter:
    fontFamily: "SF Pro, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "22px"
    fontWeight: 400
    lineHeight: 1.0
  key-number:
    fontFamily: "SF Pro, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "16px"
    fontWeight: 500
    lineHeight: 1.0
  key-alternate-hint:
    fontFamily: "SF Pro, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "12px"
    fontWeight: 600
    lineHeight: 1.0
  key-alternate-popup:
    fontFamily: "SF Pro, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "29px"
    fontWeight: 500
    lineHeight: 1.0
  key-press-popup:
    fontFamily: "SF Pro, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "34px"
    fontWeight: 400
    lineHeight: 1.0
  suggestion:
    fontFamily: "SF Pro, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.2
  body:
    fontFamily: "SF Pro, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "17px"
    fontWeight: 400
    lineHeight: 1.35
  footnote:
    fontFamily: "SF Pro, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "13px"
    fontWeight: 400
    lineHeight: 1.35
rounded:
  keycap-max: "10.5px"
  popup-head: "13px"
  picker-panel: "14px"
  dictation-card: "14px"
  editor-card: "24px"
  keyboard-top: "30px"
  icon-mark: "10px"
  pill: "9999px"
spacing:
  key-gap-compact: "2px"
  key-gap-standard: "2.5px"
  edge-inset-wide: "5px"
  toolbar-spacing-wide: "4px"
  panel-gutter: "12px"
  app-padding-compact: "18px"
  app-padding-wide: "38px"
  split-gap-compact: "52px"
  split-gap-duo: "64px"
components:
  keycap-classic-light:
    backgroundColor: "{colors.classic-keycap-light}"
    rounded: "{rounded.keycap-max}"
  keycap-classic-dark:
    backgroundColor: "{colors.classic-keycap-dark}"
    rounded: "{rounded.keycap-max}"
  keycap-action:
    backgroundColor: "{colors.system-blue}"
    textColor: "{colors.classic-keycap-light}"
    rounded: "{rounded.keycap-max}"
  key-alternate-preview:
    backgroundColor: "{colors.monkey-teal}"
    textColor: "{colors.classic-keycap-light}"
    typography: "{typography.key-alternate-popup}"
    rounded: "{rounded.picker-panel}"
  dictation-primary-button-light:
    backgroundColor: "{colors.monkey-teal}"
    textColor: "{colors.classic-keycap-light}"
    rounded: "{rounded.pill}"
    height: "40px"
    padding: "8px 16px"
  dictation-primary-button-dark:
    backgroundColor: "{colors.monkey-teal-dark}"
    textColor: "{colors.dictation-primary-fg-dark}"
    rounded: "{rounded.pill}"
    height: "40px"
    padding: "8px 16px"
  dictation-transcript-card-dark:
    backgroundColor: "{colors.dictation-card-dark}"
    rounded: "{rounded.dictation-card}"
    padding: "10px 12px"
  punctuation-picker-dark:
    backgroundColor: "{colors.picker-surface-dark}"
    rounded: "{rounded.picker-panel}"
    padding: "6px"
---

# Design System: MonkeyBoard

## Overview

**Creative North Star: "Precision Instrument on Native Glass"**

The reference for the keyboard is Apple's system split layout on the wide iPhone Duo. The model for alternate characters is the Pixel keyboard. Both light and dark appearances keep the same physical landmarks so someone typing outdoors in sunlight or at night in a terminal can reach punctuation without breaking a sentence.

MonkeyBoard follows native iOS controls, San Francisco typography, SF Symbols, and semantic foregrounds. Personality lives in one restrained teal accent inherited from the app icon, exact split-gap geometry, forgiving hit targets, and responsive touch feedback that steps back when Reduce Motion or Reduce Transparency is enabled.

**Key Characteristics:**
- Native iOS Liquid Glass (`UIGlassEffect` on iOS 26+) or thin system material (iOS 18) in Adaptive mode, with opaque Classic surfaces as a setting and Reduce Transparency fallback.
- Exact split Duo geometry with repeated G and V keys, a permanent optional number row, and full allocated extension width.
- Single teal accent (`monkey-teal` / `monkey-teal-dark`) reserved for held alternates, swipe trails, active dictation status, selected suggestions, and companion-app tint.
- Dynamic Type across the companion app, settings panel, and dictation panel, with tightly scaled keycap glyphs that fit the hit grid without clipping.

## Colors

The palette stays neutral and system-led so the single teal accent carries all interactive and feedback meaning.

### Primary
- **Monkey Teal** (`#006e63` light, `#45d9c2` dark, defined in `Keyboard/KeyboardSettings.swift` as `UIColor.monkeyTeal`): Drives the companion app interaction tint, held alternate previews, active dictation status dot, waveform meter, Clean mode pill, and primary dictation button.
- **Monkey Teal Deep** (`#006359` light, `.systemMint` dark): Highlights the selected word in `SuggestionBar` with high contrast against the toolbar strip.
- **Swipe Trail Teal** (`#05a191` at 78% opacity): Renders the rounded 6 pt gesture path drawn across letters during swipe typing.

### Secondary
- **Action Blue** (`#007aff`, `UIColor.systemBlue`): Reserved strictly for primary return actions (`Search`, `Send`, `Go`, `Next`, `Done`, `Join`, `Continue`).
- **Brand Icon Green** (`#7cff8a`): Used exclusively inside the app icon's winking keycap eyes alongside the `#121417` monkey silhouette and teal background (`#14756c` light, gradient `#35605f` to `#233d40` dark).

### Neutral
- **Classic Canvas** (`#dfe2e8` light, `#292929` dark): Opaque keyboard backdrop for the companion-app keyboard preview when Classic mode is active or Reduce Transparency disables translucency. The installed extension always leaves its root background clear before checking the theme (`Keyboard/KeyboardView.swift:183-186`).
- **Classic Keycap** (`#ffffff` light, `#545454` dark): Opaque keycap surface in Classic mode.
- **Elevated Popups & Cards** (`#ffffff` light, `#6b6b6b` key press popup dark, `#3d3d3d` punctuation picker dark, `#3b3b3b` dictation transcript card dark): High-contrast floating surfaces separating raised feedback from resting keys.
- **Adaptive Tint Overlays**: White/black translucent glass tints layered over system material so light and dark keycaps remain legible over arbitrary host backgrounds.
- **Semantic System Colors**: Companion app surfaces use `systemGroupedBackground`, `secondarySystemGroupedBackground`, `systemGray6`, `label`, `secondaryLabel`, and `separator`.

**The One Teal Voice Rule.** Use teal only for active guidance, held alternates, swipe paths, dictation activity, and interactive tint. Resting keys stay neutral.

## Typography

**Display & UI Font:** San Francisco (SF Pro via SwiftUI text styles and `UIFont.preferredFont(forTextStyle:)`), paired with SF Symbols.
**Keycap Font:** San Francisco system font scaled to the keycap bounds so letters, digits, and corner alternates never clip at Short, Standard, or Tall heights.

**Character:** Utilitarian, crisp, and legible at a glance with minimal ornament.

### Hierarchy
- **App Title** (`.title.bold()` on widths >= 600 pt, `.title3.bold()` narrower): Header beside the 42 pt app mark in `MonkeyBoardApp`.
- **Key Letter** (`regular`, capped at 22 pt, scaled to `min(height * 0.56, width * 0.63)`): Centered main glyph on letter keys.
- **Key Number** (`medium`, capped at 16 pt, scaled to `min(height * 0.58, width * 0.58)`): Top number row glyphs.
- **Key Symbol** (`medium`, capped at 22 pt, scaled to `min(height * 0.62, width * 0.66)`): Punctuation and alternate layer glyphs.
- **Alternate Hint** (`semibold`, capped at 12 pt, `height * 0.31`): Upper-right alternate symbol printed at 74% label opacity.
- **Press Popup** (`regular`, 22 to 34 pt): Raised character callout above the finger on touch.
- **Alternate Popup** (`medium`, 29 pt): Held alternate character shown on teal above the key.
- **Suggestion Bar** (`regular` default, `semibold` selected, `bold` pending autocorrection; 11 to 14.5 pt): Dynamically fitted so all three slots share one consistent size.
- **Companion App, Settings & Dictation** (Dynamic Type: `.title2` editor, `.headline` headers and primary actions, `.body` settings rows and transcript, `.subheadline` hints and status, `.footnote` explanations and version strings with `.monospacedDigit()`).

**The Uniform Suggestion Scale Rule.** All visible suggestions in a bar share one fitted font size (floor 11 pt); weight signals selection or pending autocorrection, and selected suggestions also use `monkey-teal-deep` (light) or `systemMint` (dark).

## Layout

- **Full-width allocation:** Use the entire keyboard width allocated by iOS. In the keyboard extension, keep the root background clear so the system backdrop shows behind keys.
- **Split Duo geometry:** When `width >= 640` and split mode is enabled, target a 57 pt max column pitch with a 0.5-key home-row stagger, a 64 pt minimum inner gap at >= 720 pt usable width (52 pt on narrower wide screens), and at least 5 pt from the available horizontal edges. Preserve both copies of G and V.
- **Field layouts:** Letters never move between fields. Only the keys beside Space change: `@` or `/` takes the comma position in email and web address fields, and comma becomes its hold.
- **Digit pad:** Number fields use four equal columns. On wide displays the pad is 285 pt, matching the right half of the split keys, and one-handed mode can move it left. It never spans the fold, and the empty side ignores taps.
- **Key height tiers:** Extension content heights are `Short` (226 pt standard / 184 pt compact), `Standard` (255 pt / 208 pt), and `Tall` (322 pt wide / 310 pt narrow / 256 pt compact). Hiding the number row subtracts 34 pt (26 pt compact) and returns that height to the host.
- **Toolbar & suggestions:** Toolbar is 40 pt tall starting at `y: 0`, flush with the top of the keyboard view and the top of the key grid. On wide displays, Paste, Dictate (in Toolbar mode), Settings, Clipboard history, and Emoji sit on the left, Dismiss sits on the right, and the suggestion bar anchors to the right thumb (up to 340 pt wide). On narrow displays, suggestions fill the space between compact toolbar buttons (32 to 40 pt wide).
- **Companion app:** Single-screen editor and live embedded keyboard. Horizontal padding is 38 pt when width >= 600 pt and 18 pt on narrower screens. Compact vertical size class hides the hint footer below the editor divider to preserve typing space.
- **Settings panel:** Two equal columns separated by 52 pt when safe width >= 640 pt, collapsing to one vertical column on narrow widths. Content caps at 704 pt wide. Inline segmented controls stack vertically at accessibility Dynamic Type sizes or when column width falls below 250 pt.
- **Dictation panel:** Centered stack capped at 680 pt wide with a 12 pt minimum margin on each side (24 pt total horizontal inset).

## Elevation & Depth

Resting keys sit flat on the keyboard canvas or translucent material backdrop. Depth appears selectively through system glass/blur, key popups, and floating pickers rather than heavy drop shadows on every key.

### Shadow Vocabulary
- **Key press popup:** Black shadow at 22% opacity (light) or 42% opacity (dark), radius 7 pt (8 pt dark), y-offset 2.5 pt (3 pt dark), tracing the curved callout `CGPath`.
- **Punctuation picker:** Black shadow at 22% opacity, radius 10 pt, y-offset 4 pt, paired with a 0.5 pt separator border in Classic mode or iOS 18 material fallback.
- **App icon group:** Neutral shadow at 40% opacity defined in Icon Composer (`App/AppIcon.icon/icon.json`).

**The Flat-At-Rest Rule.** Resting keys rely on contrast and translucency rather than drop shadows. Only raised interactive feedback (`KeyPopupView`, `PunctuationPickerView`) casts a shadow.

## Shapes

- **Continuous corners everywhere:** Use `.continuous` corner curves (`cornerCurve = .continuous`) on keyboard containers, keycaps, cards, popups, and waveform bars.
- **Keyboard container:** 30 pt top corners (masked to top-left and top-right only).
- **Keycaps:** Radius `min(10.5, min(height, width) * 0.27)` with 2.0 to 2.5 pt horizontal inset (wider 4.0 to 4.5 pt breathing gap beside Shift/More and Backspace on wide keys).
- **Companion editor card:** 24 pt continuous rounded rectangle; 10 pt on the 42 pt app mark.
- **Floating cards & pickers:** 14 pt continuous corners on the dictation transcript card, punctuation picker, and alternate preview badge; up to 13 pt head radius on the curved `KeyPopupView` callout.
- **Capsules:** Full pill shape for the companion app `Set Up` button, dictation `Clean`/`Raw` mode toggle, dictation primary action button, and audio waveform bars.

## Components

### KeyButton (`Keyboard/KeyButton.swift`)
Tactile, forgiving hit targets that tile every row edge to edge while rendering inset keycaps.
- **Adaptive state:** `UIGlassEffect(style: .regular)` on iOS 26+ or `UIBlurEffect(style: .systemThinMaterial)` on iOS 18, falling back to Classic solid fills when Reduce Transparency is on.
- **Highlight & press feedback:** Raises `KeyPopupView` above touched character keys until release, swipe, or hold (skipped for swipe/hold cancellation or when `keyPreview` is off). Highlighted keys without a popup tint to translucent label overlay (14% adaptive) or `systemGray3` (Classic).
- **Hold alternate & motion:** Holding a letter for the configured delay (default 300 ms; 200 ms Fast, 450 ms Slow) shows a teal badge above the key with a 0.12 s upward lift and scale settle (skipped under Reduce Motion). VoiceOver custom actions expose the same alternates without timed holds.
- **Hints:** Hints sit in the top trailing corner. A comma hint sits on the main character's baseline instead, because a raised comma reads as an apostrophe.
- **Digit pad keys:** Digits are the main keys there, so they use regular weight up to 26 pt. Pad keys have even gaps and no press popup.
- **Action & special keys:** Primary return actions render in `systemBlue` with white label. Paste uses `UIPasteControl` (icon-only, 9 pt toolbar radius or 12 pt inline).

### PunctuationPickerView (`Keyboard/KeyButton.swift`)
Multi-row floating grid anchored above the period key on hold, supporting slide-to-select across `(` `)` `/` `-` `:` `;` and `…` `"` `'` `,` `?` `!`.
- In address and search fields the lower row holds `.edu` `.org` `.com` `.net`, with `.com` preselected. A shorter row shares the full picker width.
- Selected cell fills with `#006e63` and white semibold 22 pt glyph; unselected cells stay clear with 20 pt label glyph.
- Entrance animates over 0.13 s ease-out unless Reduce Motion is on.

### SuggestionBar (`Keyboard/Completions.swift`)
Up to 3 equal-width slots separated by 0.5 pt vertical `separator` hairlines at 52% row height.
- Email addresses need about 150 pt each and domains 88 pt, so the bar shows fewer of them. Addresses truncate in the middle to keep the domain visible.
- Literal typed text appears quoted in slot 0 when active. Pending autocorrection is bold. Selected swipe word or dictation toggle uses `monkey-teal-deep` (light) or `systemMint` (dark).

### ToolbarActionButton (`Keyboard/KeyboardView.swift`)
Single-tap icon-only buttons for Keyboard settings (`gearshape`) and Hide keyboard (`keyboard.chevron.compact.down`), using forgiving tracking bounds (`dx: -36, dy: -44`) and `.secondaryLabel` SF Symbols.

### SwipeTrail (`Keyboard/SwipeInput.swift`)
Quadratic-smoothed 6 pt rounded stroke in `#05a191` at 78% opacity, rendered at `zPosition = 3`. Each stretch fades out over 0.6 s behind the finger, and the rest fades over 0.18 s on release. With Reduce Motion the whole path stays solid until release, then clears at once.

### DictationPanel (`Keyboard/DictationPanel.swift`)
Hosted directly inside `KeyboardView` without switching apps.
- **Top row:** Cancel (`xmark`), pulsing 8 pt status dot (teal when active, `systemOrange` on error; pulse disabled under Reduce Motion) with subheadline status text, and `Clean`/`Raw` capsule toggle.
- **Transcript card:** Rounded 14 pt card holding live finalized (`label`) and volatile (`secondaryLabel`) transcript text.
- **Bottom row:** 15-bar live `AudioWaveformView` (3.5 pt bars, 4 pt gap, 0.08 s ease-out updates), spinner, and capsule primary action (`Insert`, `Done`, `Settings`, `Try Again`).

### KeyboardSettings (`Keyboard/KeyboardSettings.swift`)
In-keyboard modal panel with `Layout`, `Typing`, and `Feedback` segmented tabs, `Done` button (44 pt min height), native `UISwitch` and `UISegmentedControl` rows, privacy/sync footnote, and monospaced version readout.

### Companion App (`App/MonkeyBoardApp.swift`)
Ephemeral playground displaying the live `KeyboardView` beneath a `secondarySystemGroupedBackground` editor card. Copy and Clear buttons (44 pt wide) appear only when text is present. `SetupGuide` and `UserDictionaryView` open as native `NavigationStack` sheets with grouped lists.

## Do's and Don'ts

### Do:
- **Do** keep minimum 44 pt touch targets for companion app actions, `Done`, and modal close buttons.
- **Do** use `UIColor.monkeyTeal` (`#006e63` / `#45d9c2`) for teal accents instead of duplicating raw RGB values in new views.
- **Do** check `UIAccessibility.isReduceMotionEnabled` before adding animations (lift, pulse, waveform scroll, trail fade) and `UIAccessibility.isReduceTransparencyEnabled` before relying on translucent materials.
- **Do** expose timed hold alternates and settings gestures as VoiceOver custom actions.
- **Do** preserve both copies of G and V in split mode and keep comma and period on the letters layer.

### Don't:
- **Don't** hardcode an opaque background on `KeyboardView` inside the extension; let the system backdrop pass through.
- **Don't** apply drop shadows to resting keycaps or toolbar buttons.
- **Don't** mix non-SF icon sets into the keyboard or companion app.
- **Don't** add a second competing accent hue beside teal (outside `systemBlue` for return actions and `systemOrange` for error dots).
- **Don't** crop or hide the Copy/Clear controls when empty space is needed; toggle visibility based on editor text state.

## Assets

The icon uses MonkeySSH's silhouette, teal background, and green foreground. Two winking keycap eyes replace the terminal prompt, with the right keycap pressed down. The silhouette and keycaps share one SVG layer. In Dark appearance, MonkeySSH's teal gradient from `#35605f` to `#233d40` keeps the near-black silhouette visible.

Edit `App/AppIcon.icon/Assets/monkey.svg` and `App/AppIcon.icon/icon.json`. With full Xcode selected, run `swift Scripts/render-icon.swift` to regenerate the opaque 1024-pixel fallback and the in-app light and dark marks. Xcode compiles the Icon Composer document for current iOS versions.

Screenshots are captured from the app in iOS simulators. Display and runtime details are in `Screenshots/README.md`.
