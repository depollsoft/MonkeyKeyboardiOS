# MonkeyBoard

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

People typing with two thumbs on an unfolded iPhone Duo, especially people who use the English Pixel keyboard. The outer screen needs to preserve the same muscle memory.

## Product purpose

Keep iOS typing familiar while making punctuation, numbers, clipboard text and voice input easy to reach. A person writing a message or a terminal command should be able to hold a letter for its printed alternate without switching modes.

## Operating context

The supplied references show the iPhone Duo split keyboard and a Pixel 11 Pro with a number row and corner symbols. Keep the positions of the 26 letter alternates consistent, including the repeated G and V keys. Keep comma and period on the letters layer, except in email and web address fields, where comma moves to a hold on `@` or `/`. Use Toolbar by default and preserve the option to change it. Swipe typing must work across the gap, including repeated letters and both copies of G and V.

## Constraints

Keyboard extensions work through the host text field. The host can restrict third-party keyboards. Keep dictation in the keyboard after one-time setup. Release the microphone between recordings and provide a path to the system keyboard. Keep ordinary typing available with Full Access disabled.

## Design assumptions

Use US English first. Keep both space bars wide when the screen allows. Use a 300 ms hold, light haptics and automatic correction by default. Keep long presses available even if the printed hints are hidden. The settings panel on the keyboard controls the installed extension independently of the in-app preview.
