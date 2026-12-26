# English vocabulary and prediction models

English.txt is adapted from Hermit Dave’s [FrequencyWords English list](https://github.com/hermitdave/FrequencyWords/blob/master/content/2018/en/en_50k.txt), based on [OpenSubtitles 2018](https://opus.nlpl.eu/legacy/OpenSubtitles-v2018.php). The original data and the adapted list are licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).

The preparation script removes counts after sorting by frequency, filters fragments, restores contractions and adds device vocabulary. Run `python3 Scripts/prepare-swipes.py path/to/en_50k.txt` to reproduce the resource. The app bundles this file and never fetches word data at runtime.

ContextModel.bin is a compact on-device bigram, trigram, and part-of-speech model used to score swipe candidates, completions, autocorrections, and border taps against surrounding words. It combines:

- [SymSpell's English bigram dictionary](https://github.com/wolfgarbe/SymSpell) (MIT license, derived from Google Books Ngrams under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) and SCOWL)
- [Google Books Ngram Frequency v3](https://github.com/orgtre/google-books-ngram-frequency) English and English Fiction 2-grams, 3-grams, 4-grams, and POS-tagged 1-grams ([CC BY 3.0](https://creativecommons.org/licenses/by/3.0/))
- English dialogue frequencies computed from [Topical-Chat](https://github.com/alexa/Topical-Chat/tree/7c939229cbcf6f55f6977b341a5a2f2fe982d53f/conversations), copyright Amazon.com, Inc. or its affiliates. The input dataset uses [CDLA-Sharing 1.0](https://github.com/alexa/Topical-Chat/blob/7c939229cbcf6f55f6977b341a5a2f2fe982d53f/DATALICENSE). Only the training split contributes to the model.
- Everyday contractions and conversational phrases defined in `Scripts/prepare-context-model.py`

The keyboard runs offline. The model stores word IDs and quantized scores for 95,000 pairs and 50,000 triples. Each dialogue contributes at most one count per phrase, and a chat phrase needs support from at least six dialogues. The builder discounts high-frequency web boilerplate that lacks support from books or conversations. Pair counts from chat are capped to limit the influence of recurring topics. Triples keep their full conversation counts so common continuations remain distinguishable.

The keyboard mixes probabilities from the previous word and the previous two words. When a triple is missing, the shorter history gets less weight if the longer history already strongly favors other words. With an unknown two-word history the pair keeps its full weight. The lookup merges sorted successors with predecessors of the word after the cursor and keeps only the requested number of results.

Tap correction uses a smaller frequency penalty when a word fits the phrase well. For three-letter misspellings the keyboard can also search for a dropped letter when the surrounding words support the longer spelling. The strip can offer alternatives to valid words and complete a mistyped prefix. Those suggestions alone never authorize automatic replacement.

The prefix index stores every ordered three-letter subsequence of the first four letters. One slip can change the first key and still leave a match. The keyboard verifies each match against the full input before ranking it. With only three taps this lookup requires a single missing letter. For full-word corrections, a touch near an edge gives extra evidence for a neighboring key. The cost of landing squarely on the wrong key is bounded only for immediate QWERTY neighbors within reach on the current layout.

For a two-letter misspelling, the keyboard first finds the direct neighbors close to the actual tap on the active layout. It only commits a unique, common spelling with strong support from the phrase and sentence models. The existing substitution from “im” to “I'm” gives way to “in” only with a tap near N and substantially stronger evidence for the preposition.

During typing, the keyboard can use up to two nearby keys to finish a prefix. If another letter lands before the bar refreshes, the previous suggestion can still be tapped when the original touch evidence holds and the new letters match. An edit or cursor move breaks that continuity.

Space can also decode a word from the tap positions alone. The keyboard compares every spelling of the same length in English.txt with the actual touches, so “spwxtaxular” can become “spectacular” even with three near misses. Each tap has a cost based on its distance to the letter's key. The curve follows the recorded taps described below, with a wide tail so a single stray finger doesn't rule out a word. The keyboard adds the sentence score to the taps. The best word must lead the next one and beat the chance that the letters were deliberate. It also has to beat any word that only needs a missed or extra letter, which positions cannot measure.

Replacing a valid word takes a much larger lead and taps that nearly hit the new letters. A tap on U beside I in “I know thus” gives “this”, while a tap in the middle of U leaves the word alone. “I want yo” stays literal even when Y was hit beside T, because “you” is only missing a letter. The bar still offers “to”. Saved words, words already used nearby and capitalized names keep their spelling. Editing earlier text or losing part of the tap trace turns this off.

Longer words can have more than one slip. A wider automatic correction requires a complete tap trace at the end of the field, a misspelling with no single-edit match or confident split, and an input outside the full swipe vocabulary. The keyboard checks at most eight neighboring key alternatives, with up to two positions changed, or three for words of seven or more letters. Repeated keys and transpositions can also qualify for a longer word if the edit cost is low and the word clearly outranks the next candidate. Close calls and wider guesses without that trace remain manual.

The same first- and last-letter index used for swipes protects less common spellings against weak replacements. When a prefix has at least four letters and few common completions, the bar can offer longer matches from that index. After two letters it can also prioritize a matching content word mentioned nearby. This uses the text around the cursor and the bundled vocabulary. It adds no history or new dictionary entries.

## Misspellings and missing apostrophes

A slip lands on a neighboring key. A misspelling doesn't: “seperately” and “definately” put E and A at opposite ends of the row, so tap distance rules out the right word. `Misspellings.swift` compares how two spellings sound instead. Swapping vowels, doubling a letter, leaving out a silent one or writing a letter that sounds alike costs little. Changing the first letter or a final consonant costs a lot. Each language has its own table of sounds, such as B and V in Spanish or “é”, “er” and “ez” in French.

Candidates come from the system dictionary and the bundled vocabulary. The cost of the spelling is added to the sentence score, and longer words may differ more. The best word has to lead the next one. If a slip explains the same letters, the misspelling needs a clear lead over it, and taps near another key settle the question. English skips words the British dictionary accepts, and names such as “rodgers”. In languages where iOS has no spelling dictionary, the keyboard can't tell a rare word from a mistake and asks for a closer match.

A list of everyday misspellings for each language covers the ones that drop a syllable or a space or sit closer to another word, such as “noone”, “garnicht” and “peice”. Words with a meaning of their own, such as Turkish “tabi”, stay out of it, and so do informal spellings that people choose. Saved words, words already used nearby and names capitalized in the middle of a sentence keep their spelling.

The next word can also settle the previous one. In English, “id go” becomes “I'd go” and “the id card” stays. In other languages the keyboard scores the last word and the next one together, with and without the accent, and makes the change when it is at least 12 times as likely. One-letter words such as Italian “e” and “è” aren't in the language models, so they use votes from the neighboring words, learned from the Tatoeba training sentences. Only words typed without interruption can change, and Delete restores the original.

### Results on real misspellings

We tested on lists of real mistakes: Wikipedia's lists of common misspellings, Wiktionary's misspelling categories, Peter Norvig's collection, GNU Aspell's test set and codespell. None of those lists ship with the app. The English lists were tested without a sentence around the word. In the other languages, each misspelling was placed in a real sentence when we found one. The held-out rows were not used for tuning.

| Set | Misspellings | Corrected before | Corrected now | Wrong before | Wrong now |
| --- | ---: | ---: | ---: | ---: | ---: |
| English, Wikipedia (held out) | 965 | 567 (58.8%) | 771 (79.9%) | 49 | 45 |
| English, Wikipedia (tuning) | 950 | 562 (59.2%) | 771 (81.2%) | 49 | 49 |
| English, Norvig | 618 | 306 (49.5%) | 463 (74.9%) | 36 | 38 |
| English, Aspell | 447 | 132 (29.5%) | 222 (49.7%) | 52 | 59 |
| English, codespell | 2,000 | 1,193 (59.7%) | 1,516 (75.8%) | 67 | 74 |
| 18 other languages (held out) | 4,981 | 3,075 (61.7%) | 3,478 (69.8%) | 606 | 547 |

The largest held-out gains outside English were Italian (62% to 74%), Dutch (47% to 64%) and French (63% to 77%). Some languages have few test cases: 10 or fewer for Greek, Polish, Romanian and Vietnamese, and none for Hebrew.

The cost is a few more changes to text that was already right. Over 113,608 words of ordinary sentences in the 19 other languages, the keyboard changed 1,547 before and 1,564 now. Four in five of those are in the nine languages where the simulator has no spelling dictionary: Arabic, Czech, Greek, Hebrew, Indonesian, Persian, Polish, Romanian and Ukrainian. In 8,293 uncommon words from English chats, changes rose from 911 to 1,049. Most of the new ones fix real misspellings, but some respell a name typed in lowercase. Single slips in the 19 languages stayed level (12,300 to 12,294 of 13,095 on the held-out split).

With every accent left out of the held-out sentences, the next word restored 1,153 more accents and apostrophes, mostly in Vietnamese, French, Italian, Spanish and Portuguese. It wrongly changed 28 of 15,405 words that had none.

## English tap predictions

`EnglishPredictor.bin` is an offline neural word model. It scores a vocabulary of 10,452 English words plus four internal tokens. Its input is up to eight tokens from the current sentence, with markers for the beginning, unknown words, numbers and clause breaks. It can distinguish similar short phrases using earlier words in the sentence. It uses only the live cursor context for each request. It never records typing history or trains on your text.

Short completions and next words mix the neural distribution with the phrase model. Longer prefixes and spelling alternatives also use word frequency, the type of edit and available touch positions. A word can appear as a suggestion even when the scores are too close for Space to choose it. For longer misspellings, the keyboard checks letter counts before searching for two edits. A strong two-edit match can block a weak single-edit replacement. If the predictor is unavailable, the keyboard keeps the original dictionary and phrase ranking. A known following word still uses two-sided phrase scoring when editing existing text.

The network concatenates eight 64-value embeddings, then applies a 384-unit ReLU layer, a 96-unit tanh layer and a vocabulary projection. All weight matrices use signed 8-bit values with a floating-point scale per row. They stay in mapped storage, and clearing the swipe lexicon also releases the predictor. The Swift reader checks the format and uses Accelerate to multiply the weights in small blocks. The app and keyboard extension each bundle a copy of the 2.16 MB file.

Training uses only the Topical-Chat **training** split linked above, the bundled English vocabulary and hand-written message examples from `Scripts/prepare-context-model.py` and `Scripts/train-english-predictor.py`. The trainer starts with words that occur in at least six training conversations or belong to the first 1,500 lexicon entries. It skips filtered terms and broken contraction stems. It adds “a”, “I”, supported contractions, and ambiguous spellings such as “wed” and “we’d” with separate IDs. The trainer and keyboard keep names with non-ASCII letters and whole addresses as unknown tokens. A period before a capital starts a new sentence in unspaced prose such as “Thanks.Now”. The tokenizer preserves explicit addresses and URLs as single units. The scripts keep the source conversations out of the app. The examples help with short messages such as “I’ll be home” that are less common in conversations about articles.

## Rebuild the phrase model

Run these commands in Bash from the repository root. Keep the source files outside the app. The checked-in binary is sufficient for ordinary builds.

```bash
data=$(mktemp -d)
books=https://raw.githubusercontent.com/orgtre/google-books-ngram-frequency/e20471c15a758be3362b16d07870b34df4f7ccc3/ngrams
symspell=https://raw.githubusercontent.com/wolfgarbe/SymSpell/91fe939e9c1259813ee817e95239629c5badf8ec/SymSpell
chat=https://raw.githubusercontent.com/alexa/Topical-Chat/7c939229cbcf6f55f6977b341a5a2f2fe982d53f/conversations
curl -fsSL "$symspell/frequency_bigramdictionary_en_243_342.txt" -o "$data/symspell_bigrams.txt"
curl -fsSL "$books/more/english/1grams_english_1b_with_pos.csv" -o "$data/1grams_pos.csv"
for file in {2,3,4}grams_{english,english-fiction}.csv; do
    curl -fsSL "$books/$file" -o "$data/$file"
done
curl -fsSL "$chat/train.json" -o "$data/train.json"
python3 Scripts/prepare-context-model.py --data-dir "$data"
```

## Rebuild the word predictor

Ordinary builds use the bundled weights. To retrain, use `train.json` from the commands above. The trainer checks the SHA-256 of the input before parsing it. The reference build used Python 3.9.6 on Apple silicon, four CPU threads, a fixed seed and deterministic PyTorch operations. Different hardware and library versions can change the weights. The optional `--device mps` flag is useful for experiments. Evaluate any new file before replacing the bundled weights.

```bash
python3 -m venv "$data/training"
"$data/training/bin/python3" -m pip install numpy==1.26.4 torch==2.7.1
"$data/training/bin/python3" -m doctest Scripts/train-english-predictor.py
"$data/training/bin/python3" Scripts/train-english-predictor.py "$data/train.json" \
    --output "$data/EnglishPredictor.bin"
shasum -a 256 "$data/EnglishPredictor.bin" Keyboard/EnglishPredictor.bin
```

## Measure prediction quality

Run the same harness against the checkout and an earlier commit on a Mac with Xcode. Each Mac Catalyst build uses its own keyboard sources and bundled models. With no file, the script runs every word in [50 original messages](../Tests/TypingMessages.txt) with `--varied --taps --progressive`. These messages are a quick offline development check.

```bash
Scripts/benchmark-predictions.sh --revision f936ce0
Scripts/benchmark-predictions.sh
```

### Conversation samples

Use `valid_freq` to choose weights. Reserve the test files for comparing the finished changes. The pinned [Topical-Chat](https://github.com/alexa/Topical-Chat/tree/7c939229cbcf6f55f6977b341a5a2f2fe982d53f/conversations) files stay outside the project.

```bash
data=$(mktemp -d)
chat=https://raw.githubusercontent.com/alexa/Topical-Chat/7c939229cbcf6f55f6977b341a5a2f2fe982d53f/conversations
for split in valid_freq test_freq test_rare; do
    curl -fsSL "$chat/$split.json" -o "$data/$split.json"
done
Scripts/benchmark-predictions.sh --revision f936ce0 "$data/valid_freq.json" --varied --taps --progressive
Scripts/benchmark-predictions.sh "$data/valid_freq.json" --varied --taps --progressive --show-misses
```

The runner takes every twentieth eligible word in conversation ID order. It uses the original text before each word, lowercased, without any following words, personal entries or learned phrases. It samples words after spaces. The common set is the keyboard’s spelling dictionary built from the first 12,000 entries of English.txt. By default it drops apostrophes or simulates a swap, horizontal neighbor or omission. It also compares clean four-letter prefixes to the same prefixes with taps three and four swapped. It requires six or more letters in the target and skips identical swaps and apostrophes in the first four characters.

- `--varied` also samples message openings. It swaps any adjacent pair in the four-letter comparison. A separate probe edits the first four letters with a swap, omission, repeat, adjacent-key substitution or stray adjacent key, so the input has three to five taps. The same five error types are tested on complete common words of three or more letters, with omissions starting at four letters. For contractions the error is a missing apostrophe. Common words with at least six letters and no apostrophe also get two slips separated by at least one unchanged letter. Independent random streams keep the samples repeatable. Compare revisions with the same flags and vocabulary.
- `--taps` supplies simulated QWERTY positions for alphabetic input. Each point is jittered up to a third of a key in each direction around the *typed* key for the original probes. Offsets depend only on the sample position. With both `--varied` and `--taps`, an additional two-letter probe moves one tap 51–66% of the way from its intended center to a randomly chosen neighboring center. That neighbor supplies the typed letter. This probe has its own counts and leaves the original single-slip sample unchanged.
- `--progressive` tests each unfinished prefix of words with at least two letters and at most 24 characters. Potential savings assume the intended word is accepted the first time it appears after at least one tap. The completion inserts a trailing space, so accepting it costs one tap in place of Space. The denominator is the full spelling plus one space per eligible word. This upper bound ignores the time spent looking at the bar.
- `--show-changes` lists changes to unmodified words. Some are genuine errors in the source, such as missing apostrophes. `--show-misses` lists the inputs and alternatives for missed automatic corrections, failed prefix repairs and difficult two-slip cases.

### Replay recorded phone taps

[Google Research’s Tap Typing with Touch Sensing Images dataset](https://github.com/google-research-datasets/tap-typing-with-touch-sensing-images/tree/b7a6d7fb3d2ce9f8d5bb24ec492a720636da7bd4) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)) includes aligned touch locations from 16 people copying prompts on a Pixel 6 Pro. See Lertvittayakumjorn et al., [Can Capacitive Touch Images Enhance Mobile Keyboard Decoding?](https://doi.org/10.1145/3654777.3676420) (UIST 2024). Download the data once, then prepare the replay locally.

```bash
data=$(mktemp -d)
study=https://raw.githubusercontent.com/google-research-datasets/tap-typing-with-touch-sensing-images/b7a6d7fb3d2ce9f8d5bb24ec492a720636da7bd4
for file in keyboard_data.json prompt_data.csv touch_data.csv; do
    curl -fsSL "$study/$file" -o "$data/$file"
done
python3 Scripts/prepare-typing-replay.py "$data" > "$data/replay.json"
Scripts/benchmark-predictions.sh --revision f936ce0 "$data/replay.json" --recorded
Scripts/benchmark-predictions.sh "$data/replay.json" --recorded
```

The converter uses only English phrase trials. For each intended letter it takes the first aligned tap, including attempts later deleted, skips incomplete words and restores time order. The nearest letter center in key-width and row-height units supplies the input. The converter discards participant IDs and leaves out the study’s language scores. The engine receives those letters, the recorded coordinates, the study layout and the correct preceding text. The target is used only for segmentation and scoring. All complete words count regardless of vocabulary. The replay isolates letter errors within known word boundaries. It cannot model missing spaces, unaligned extra taps, actual iOS hit testing or errors carried over from earlier words.

The prompts repeat only 80 phrases. To try the same finger errors on more varied text, add `--conversations`. It applies tap offsets drawn at random from the study to every twentieth word of a Topical-Chat split, with the nearest key supplying each letter. Offsets are measured from the letter each tap was aligned to. It leaves out offsets of more than about 1.2 keys, which are usually alignment errors, and words with apostrophes. The result has near misses and correct words in realistic proportions. It has no missed or extra taps.

```bash
python3 Scripts/prepare-typing-replay.py "$data" --conversations path/to/test_freq.json > "$data/near-misses.json"
Scripts/benchmark-predictions.sh "$data/near-misses.json" --recorded
```

### Reading the results

A correction counts as recovered only if pressing Space would produce the intended word. A wrong replacement and a decision to keep the input are counted separately. Changing only the case of a misspelling still counts as wrong. Changes to clean words ignore case. The strip is scored independently, with three slots for next words and two beside the literal spelling for completions and corrections. The first result measures ranking within those two slots. Recorded four-tap completion requires a word with more than four letters.

Compare timings on the same idle Mac and OS version. Median and p95 cover synchronous suggestion and correction calls after dropping the first call, excluding cursor extraction, the display delay and UIKit rendering. System dictionary results and timing can vary by OS. The keyboard tests separately exercise field restrictions, letter case, delayed corrections, accepting a suggestion while typing and undo.

### Reference results for tap typing

All versions ran on an M4 Pro with Xcode 27.3, the same English vocabulary and the same bundled weights. The original build is `f936ce0`. The previous one is [#62](https://github.com/depollsoft/MonkeyBoardiOS/pull/62) (`3ed03f9`). Use the current harness and change `--revision` to repeat either comparison. This round adds decoding from tap positions.

We used the offline messages, `valid_freq` conversations and phone replay for development. The table pools the `test_freq` and `test_rare` evaluations with `--varied --taps --progressive`. Errors in this table are simulated. Each row counts matching trials across both splits. The two-letter probe is separate from the original single-error sample.

| Measure | Trials | Original | Previous | This round |
| --- | ---: | ---: | ---: | ---: |
| Single slips corrected | 15,263 | 13,057 (85.55%) | 13,269 (86.94%) | 13,314 (87.23%) |
| Single slips changed to the wrong word | 15,263 | 97 (0.64%) | 75 (0.49%) | 78 (0.51%) |
| Intended correction in the strip | 15,263 | 15,024 (98.43%) | 15,043 (98.56%) | 15,041 (98.55%) |
| Two-letter boundary slips corrected | 3,601 | 0 (0.00%) | 1,639 (45.52%) | 2,687 (74.62%) |
| Two-letter slips changed to the wrong word | 3,601 | 57 (1.58%) | 40 (1.11%) | 41 (1.14%) |
| Intended two-letter word in the strip | 3,601 | 1,116 (30.99%) | 3,227 (89.61%) | 3,262 (90.59%) |
| Two slips corrected | 3,858 | 2 (0.05%) | 1,365 (35.38%) | 1,387 (35.95%) |
| Intended word shown after two slips | 3,858 | 3,763 (97.54%) | 3,775 (97.85%) | 3,775 (97.85%) |
| Two slips changed to the wrong word | 3,858 | 101 (2.62%) | 102 (2.64%) | 108 (2.80%) |
| Unmodified common words changed | 19,931 | 3 (0.02%) | 3 (0.02%) | 3 (0.02%) |
| Unmodified uncommon words changed | 2,736 | 116 (4.24%) | 113 (4.13%) | 115 (4.20%) |
| Next word shown | 22,667 | 9,010 (39.75%) | 9,088 (40.09%) | 9,088 (40.09%) |
| Completion after one letter | 21,211 | 13,521 (63.75%) | 13,536 (63.82%) | 13,536 (63.82%) |
| Completion after two letters | 17,539 | 13,639 (77.76%) | 13,662 (77.89%) | 13,659 (77.88%) |
| Completion after three letters | 12,770 | 11,042 (86.47%) | 11,047 (86.51%) | 11,046 (86.50%) |
| Completion after four letters | 4,510 | 3,813 (84.55%) | 3,826 (84.83%) | 3,826 (84.83%) |
| Completion after a swap in four letters | 4,510 | 3,666 (81.29%) | 3,665 (81.26%) | 3,665 (81.26%) |
| Varied prefix errors, first choice | 4,701 | 2,145 (45.63%) | 2,560 (54.46%) | 2,548 (54.20%) |
| Varied prefix errors, either choice | 4,701 | 2,940 (62.54%) | 3,564 (75.81%) | 3,564 (75.81%) |
| Dropped letter in prefix, either choice | 962 | 187 (19.44%) | 561 (58.32%) | 561 (58.32%) |
| Potential taps saved on clean words | 113,477 | 55,888 (49.25%) | 56,083 (49.42%) | 56,080 (49.42%) |

These simulated errors mostly put a tap well inside the wrong key, or add and remove taps, so tap positions say little about them. Two-letter boundary slips are the exception and gained the most. Wrong replacements rose by three on single slips and six on double slips. After two letters the intended word is first 39 fewer times out of 17,539, because the bar shows the correction Space would make before a completion.

#### Near misses in conversations

These are the same two splits with recorded tap offsets, prepared with `--conversations`. The weights and thresholds were fixed before the final run. An earlier candidate was also measured on these splits, and its extra wrong replacements on single slips led to the rule about missed letters. We tuned that rule on `valid_freq`. Code review later extended it to first words, valid words and two-letter input and corrected how offsets are measured, so both builds were rerun. The offsets come from the study that shaped the tap costs, so the errors resemble the development data even though the text does not.

| Measure | Trials | Previous | This round |
| --- | ---: | ---: | ---: |
| Errors corrected on Space | 4,948 | 3,695 (74.68%) | 4,389 (88.70%) |
| Wrong replacements | 4,948 | 77 (1.56%) | 60 (1.21%) |
| Intended correction in the strip | 4,948 | 4,426 (89.45%) | 4,644 (93.86%) |
| Correct spellings changed | 17,227 | 79 (0.46%) | 84 (0.49%) |
| Unlisted words changed | 2,036 | 537 (26.38%) | 549 (26.96%) |

The last row is a separate stress test of every word of three or more letters missing from English.txt, up to twice each, when the taps produced it exactly. Many are misspellings in the source, such as “accomodate”. The rest are names and slang typed in lowercase.

Neither benchmark drops a letter from a three-letter word, where the two remaining letters can look like a near miss. We checked that on 9,497 such inputs from `valid_freq`. Correct fixes stayed at 632. Wrong replacements rose from 84 to 157. For example, “the” typed as “ge” can become “he”.

#### Recorded phone taps

The replay includes 6,704 complete words and skips 144 with missing taps. The same 80 prompts were typed by multiple participants. These are repeated typing attempts under controlled conditions. The counts below describe the replay and cannot establish a person's typing speed or the rate of corrections on a live iPhone.

| Measure | Trials | Original | Previous | This round |
| --- | ---: | ---: | ---: | ---: |
| Errors corrected on Space | 1,343 | 852 | 987 | 1,183 |
| Wrong replacements | 1,343 | 20 | 19 | 13 |
| Correct spellings changed | 5,361 | 0 | 0 | 0 |
| Intended correction in the strip | 1,343 | 1,109 | 1,198 | 1,285 |
| Intended completion after four taps | 2,536 | 1,739 | 1,802 | 1,796 |
| Same measure with an error in those four taps | 382 | 174 | 238 | 233 |
| Potential taps saved | 35,698 | 13,202 | 13,608 | 13,599 |

#### Timing

We alternated builds for three runs each on the 50 offline messages with simulated taps. Each run timed 2,574 suggestion calls and 912 correction calls after warm-up. The table reports the median of each set of three measurements on the Mac.

| Engine call | Previous median | This round median | Previous p95 | This round p95 |
| --- | ---: | ---: | ---: | ---: |
| Suggestions | 311 µs | 319 µs | 14.15 ms | 14.14 ms |
| Correction | 25 µs | 169 µs | 2.53 ms | 2.56 ms |

## Swipe gesture model

`SwipeModel.bin` is 377,712 bytes including its format tag. The app, extension and tests share the same Swift implementation. It runs locally with Accelerate. The lexicon loads the weights during warm-up and can release them with the word predictor under memory pressure. Geometry and the phrase model still work when the gesture model is unavailable.

The decoder maps a stroke onto ten columns and three rows. It samples 48 evenly spaced positions along the path. At each position it measures proximity to each key, position, movement, relative sampling density and average step length. The empty split gap compresses to a single column for the model, so several successive touches can have similar coordinates. The model uses neutral density on that layout. The geometric scorer still compares routes through both copies of G and V.

Eight convolutional layers and a final projection predict letters or a blank at each position. A first pass uses the odds that each letter appears anywhere on the path to shortlist up to 14 words, including words from the personal dictionary. A likely final letter can recover a key passed before lifting. Candidates still have to pass the geometric checks. Connectionist temporal classification (CTC) sums the probabilities of alignments that spell each shortlisted word in order. Adjacent repeated letters use a single key. Very close matches to a template reduce the influence of the learned scores.

When the field allows correction, nearby words help rank the candidates. For a close decision with left context only, the word predictor can use the preceding two words. Its contribution is bounded, so the decoder skips it when the leading candidate cannot change. No stroke, prediction history or host text is saved by the decoder.

### Rebuild the gesture model

Training uses only the first collection's [FUTO training split](https://huggingface.co/datasets/futo-org/swipe.futo.org/tree/d71bf5fd7f45b3e7c2ed2d76a21b0dbd3b4ba566) ([MIT](https://huggingface.co/datasets/futo-org/swipe.futo.org/blob/d71bf5fd7f45b3e7c2ed2d76a21b0dbd3b4ba566/LICENSE), copyright © 2025 FUTO) and synthetic gestures through the bundled English vocabulary. The trainer verifies the input checksum, uses 907,535 recorded strokes and adds 185,120 examples with varied aim, corner cutting, lift-off motion and split gaps. Only the exported weights are bundled. No training data or Python dependencies are needed to build the app.

Run from the repository root. The download is about 5.16 GB. The reference run used Python 3.9.6 on an M4 Pro with the Metal backend. Use `--device cpu` on a Mac without Metal. Hardware and library versions can affect the result. Evaluate a new model before replacing the checked-in file.

```bash
data=$(mktemp -d)
base=https://huggingface.co/datasets/futo-org/swipe.futo.org/resolve/d71bf5fd7f45b3e7c2ed2d76a21b0dbd3b4ba566
curl -fsSL "$base/train.jsonl" -o "$data/train.jsonl"
python3 -m venv "$data/training"
"$data/training/bin/python3" -m pip install numpy==1.26.4 torch==2.7.1
"$data/training/bin/python3" Scripts/train-swipe-model.py "$data/train.jsonl" \
    --device mps --output "$data/SwipeModel.bin"
shasum -a 256 "$data/SwipeModel.bin" Keyboard/SwipeModel.bin
```

## Measure swipe recognition

`Scripts/benchmark-swipes.sh` builds the Swift decoder with optimization on macOS. With no input file, it traces 20 original messages on two idealized QWERTY keyboards. A centered stroke and three variations on each word exercise aim errors, rounded turns, repeated letters, both copies of G and V and a five-key split gap. The controls are out-and-back movements on individual keys. The XCTest and UI suites cover actual keyboard placements, touch routing, spacing, alternatives and undo.

For a larger offline stress test, run `Scripts/benchmark-swipes.sh --vocabulary`. It takes the first 2,000 entries in the current checkout's English.txt and 2,000 more spaced evenly through the rest of the list. Each starts a new sentence. Each keyboard gets a centered gesture and two imprecise ones per word. Both synthetic modes use the same words and paths for both revisions. The synthetic examples exercise specific layouts and motion patterns. They should not be read as estimates of human accuracy.

For real gestures use the public [FUTO swipe dataset](https://huggingface.co/datasets/futo-org/swipe.futo.org) (MIT). Download only the sets you want to replay. Keep the recordings outside the repository. The app does not download data or record gestures.

```bash
data=$(mktemp -d)
base=https://huggingface.co/datasets/futo-org/swipe.futo.org/resolve/d71bf5fd7f45b3e7c2ed2d76a21b0dbd3b4ba566
curl -fsSL "$base/dev.jsonl" -o "$data/dev.jsonl"
curl -fsSL "$base/test.jsonl" -o "$data/test.jsonl"
curl -fsSL "$base/swipe-2/swipe2.jsonl" -o "$data/swipe2.jsonl"
curl -fsSL "$base/swipe-3/swipe3.jsonl" -o "$data/swipe3.jsonl"
curl -fsSL "$base/swipe-4/swipe4.jsonl" -o "$data/swipe4.jsonl"
Scripts/benchmark-swipes.sh --revision d71b8b2 "$data/dev.jsonl"
Scripts/benchmark-swipes.sh "$data/dev.jsonl"
Scripts/benchmark-swipes.sh --no-context "$data/swipe4.jsonl"
```

The main collection uses Wikipedia sentences. For tuning, use `dev` and the informal and random words in `swipe3`. Reserve `test` and the conversational `swipe2` for evaluation. Use `--no-context` on both revisions for `swipe4`, where adjacent words were chosen to be confusable. The later collections include unfiltered input.

- Replay maps normalized coordinates to a continuous ten-column, three-row QWERTY layout. The decoder receives the original sequence of positions. Only the preceding words of a matching prompt are available as context. This assumes a correct prefix and does not simulate errors carrying over between words.
- Matching ignores case and surrounding punctuation, keeps internal apostrophes and skips unsupported characters. Single-letter prompts are controls. All other prompts count, including strokes returning nothing. The overall rate includes unknown words. The length, doubled-letter and layout rates use only the revision's swipe vocabulary, with no personal dictionary.
- Compare median and 95th percentile timings on the same idle Mac. They cover the warm decoder call, excluding file parsing, extracting surrounding words and inserting text. These measurements do not capture gesture activation, device latency or human typing speed.

### Reference results

Both runs used the same vocabulary, an M4 Pro and Xcode 27.3. The baseline was `d71b8b2`. We reserved the recorded sets below until the weights and scoring rules were fixed. The main training, development and test splits have no session IDs in common. We used the two synthetic sets during development. The table counts prompts in the swipe vocabulary, including those with no prediction.

| Input | Strokes | First choice before → after | Top three before → after |
| --- | ---: | ---: | ---: |
| FUTO test | 45,908 | 86.60% → 92.84% | 94.56% → 97.01% |
| FUTO test, no context | 45,908 | 83.29% → 90.56% | 93.33% → 96.44% |
| Informal (swipe2) | 26,004 | 77.79% → 82.13% | 84.55% → 86.75% |
| Confusable (swipe4, no context) | 42,112 | 60.04% → 75.99% | 78.68% → 85.80% |
| Synthetic messages | 888 | 92.57% → 96.62% | 98.99% → 99.55% |
| Synthetic vocabulary | 23,922 | 75.22% → 90.82% | 91.11% → 98.42% |

Including 2,493 out-of-vocabulary prompts on the main test, first-choice accuracy rose from 82.14% to 88.06% with context. The decoder gained 3,314 correct first choices and lost 451. The two versions each returned a word for 20 of 1,260 single-letter prompts and zero of 108 synthetic thumb rolls.

On the main test with context, median and p95 decode times went from 312 and 1,211 µs to 273 and 742 µs. Timing varies with the workload. Without context, median time increased from 178 to 212 µs on the main test and from 238 to 270 µs on the confusable set.

## Twenty-language support & On-Demand Resources

MonkeyBoard ships English directly in both the app and keyboard extension so offline typing works immediately on install. The 19 additional languages are packaged as Apple **On-Demand Resources** (`lang-<code>`, ~2.2 MB each) owned by the host app target and downloaded on demand when selected. Only one active language's lexicon and models stay loaded in memory at a time; switching languages via **Set Up → Languages**, keyboard Settings, or by holding **Space** evicts the previous language's caches before warming up the next one off the main thread.

Supported languages span five scripts (Latin, Cyrillic, Arabic/Persian, Hebrew, and Greek):

- **English (`en`)**: US QWERTY (10/9/7), bundled directly with all original filenames (`English.txt`, `ContextModel.bin`, `EnglishPredictor.bin`, `SwipeModel.bin`, `Emoji.txt`).
- **Spanish (`es`)**: QWERTY + Ñ (10/10/7), accent restoration, inverted `¿` and `¡`.
- **French (`fr`)**: AZERTY (10/10/7 with `'`), accent and elision restoration, guillemets.
- **German (`de`)**: QWERTZ (10/9/7), umlaut and `ß` restoration, automatic German noun capitalization.
- **Portuguese (`pt`)**: QWERTY (10/9/7), tilde, circumflex, acute, and cedilla restoration.
- **Italian (`it`)**: QWERTY (10/9/7), grave/acute accent and elision restoration.
- **Russian (`ru`)**: Cyrillic ЙЦУКЕН (11/11/9, symmetric 6+6 split on Duo), `ё` and `ъ` holds.
- **Arabic (`ar`)**: Arabic RTL (11/11/9, symmetric 6+6 split on Duo), shifted hamza/harakat layer, automatic hamza restoration, Arabic punctuation (`،`, `؛`, `؟`).
- **Turkish (`tr`)**: QWERTY (10/9/7), dotted/dotless `i`/`İ` and `ı`/`I` locale casing, diacritic restoration.
- **Indonesian (`id`)**: QWERTY (10/9/7), full vocabulary, phrase, neural, and swipe models.
- **Vietnamese (`vi`)**: QWERTY (10/9/7), full 6-tone + `ă â ê ô ơ ư đ` contextual restoration and hold pickers.
- **Dutch (`nl`)**: QWERTY (10/9/7), trema/acute hold pickers and full models.
- **Polish (`pl`)**: QWERTY (10/9/7), `ą ć ę ł ń ó ś ź ż` restoration and hold pickers.
- **Persian (`fa`)**: Persian RTL (11/11/9, symmetric 6+6 split on Duo), shifted `آ ژ ئ` / harakat layer, Arabic `ي`/`ك` normalization, alef-madda restoration.
- **Ukrainian (`uk`)**: Cyrillic ЙЦУКЕН (11/11/9, symmetric 6+6 split on Duo), `ї` and `ґ` holds, internal apostrophe words (`п'ять`, `м'ясо`).
- **Swedish (`sv`)**: QWERTY + ÅÄÖ (11/11/7, symmetric 6+6 split on Duo), dedicated `å`, `ä`, `ö` keys.
- **Hebrew (`he`)**: Hebrew RTL (10/10/7, all 22 letters + 5 final sofit letters `ך ם ן ף ץ`), shifted niqqud/geresh/shekel layer.
- **Greek (`el`)**: Greek (9/9/7 on 10-col grid), tonos restoration, `ς` final sigma, `;` question mark handling.
- **Czech (`cs`)**: QWERTZ (10/9/7), `á č ď é ě í ň ó ř š ť ú ů ý ž` restoration and hold pickers.
- **Romanian (`ro`)**: QWERTY (10/9/7), comma-below `ș`/`ț` normalization plus `ă â î` restoration.

On first launch without a saved choice, MonkeyBoard defaults to the first supported language in `Locale.preferredLanguages` (handling legacy codes `in` -> `id` and `iw` -> `he`), falling back to English.

### Multilingual data sources and rebuild scripts

Each additional language uses open-licensed sources kept outside the repository:

- Vocabularies (`Words_<lang>.txt`, 36,000 entries each): [FrequencyWords 2018](https://github.com/hermitdave/FrequencyWords) (CC BY-SA 4.0) combined with corpus normalization (`Scripts/prepare-languages.py`).
- Phrase models (`ContextModel_<lang>.bin`, `MKLM` v1, 55k bigrams + 28k trigrams): [Tatoeba](https://tatoeba.org/) training split (CC BY 2.0 FR), [Google Books Ngram Frequency v3](https://github.com/orgtre/google-books-ngram-frequency) (CC BY 3.0) for `es`, `fr`, `de`, `it`, `ru`, `he`, and [Wikimedia Wikipedia](https://huggingface.co/datasets/wikimedia/wikipedia) (CC BY-SA 4.0) supplements (`Scripts/build-language-context-models.py`).
- Neural word predictors (`Predictor_<lang>.bin`, `MKWP` v2, 7,500 tokens, int8 row-quantized, ~1.14 MB each) and layout-specific CTC swipe models (`SwipeModel_<lang>.bin`, `MKS2`, 8-layer Conv1d, width 64, ~380 KB each): trained on Apple Silicon MPS via `Scripts/train-language-models.py`.
- Localized emoji search (`Emoji_<lang>.txt`): [Unicode CLDR](https://github.com/unicode-org/cldr-json) annotations (Unicode License v3).

Hebrew training removes cantillation and vowel marks while preserving word boundaries. For example, בית־ספר and בֵּית־סֵפֶר both contribute בית and ספר. Rebuild the splits from raw sentences before retraining. The old training text has already lost these boundaries.

To rebuild just Hebrew, set `RAW` to the directory with the original Tatoeba, Wikipedia, FrequencyWords, CLDR and n-gram inputs and `SPLITS` to a fresh output directory. Use the training environment with PyArrow, NumPy and PyTorch installed.

    python3 Scripts/prepare-languages.py --raw-dir "$RAW" --splits-dir "$SPLITS" --langs he
    python3 Scripts/build-language-context-models.py --raw-dir "$RAW" --splits-dir "$SPLITS" --langs he
    python3 Scripts/train-language-models.py --splits-dir "$SPLITS" --langs he
    Scripts/benchmark-multilingual.sh he "$SPLITS" --split test --max-sentences 350

### Held-out test evaluation across all 19 additional languages

Every language's Tatoeba sentences were hash-split into strictly disjoint `train`, `dev`, and `test` splits before training. Tuning and bug fixes ran only on `dev`. The table below reports final numbers on the held-out `test` split (300 sentences for the first 9 languages, 350 sentences for the next 10) using `Scripts/benchmark-multilingual.sh`.

| Language | Single-slip autocorrect | Diacritic / case restore | Clean words changed | Next-word top-3 (base -> neural) | 1 / 2 / 3-char completions | Swipe cont. (1 / 3) | Swipe split (1 / 3) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Spanish (`es`) | 96.6% (strip 97.8%) | 75.9% (strip 98.9%) | 0.0% (0/1,939) | 27.2% -> 33.7% | 40.6% / 62.7% / 76.3% | 97.4% / 100.0% | 96.9% / 100.0% |
| French (`fr`) | 93.3% (strip 95.0%) | 96.5% (strip 100.0%) | 0.0% (0/2,097) | 26.6% -> 33.8% | 43.8% / 66.5% / 81.5% | 97.9% / 99.7% | 98.9% / 100.0% |
| German (`de`) | 94.4% (strip 97.0%) | 88.6% (strip 90.4%) | 0.0% (0/1,231) | 22.9% -> 35.1% | 47.0% / 63.3% / 79.4% | 98.6% / 100.0% | 99.0% / 100.0% |
| Portuguese (`pt`) | 95.9% (strip 97.6%) | 97.2% (strip 100.0%) | 0.2% (3/1,674) | 23.7% -> 31.7% | 38.6% / 49.5% / 75.8% | 98.9% / 100.0% | 99.5% / 100.0% |
| Italian (`it`) | 95.9% (strip 97.3%) | 89.8% (strip 100.0%) | 0.0% (0/1,609) | 22.3% -> 33.4% | 43.9% / 60.0% / 78.5% | 99.3% / 100.0% | 99.1% / 100.0% |
| Russian (`ru`) | 94.5% (strip 95.7%) | 53.6% (strip 100.0%) | 0.1% (2/1,398) | 22.2% -> 29.5% | 36.7% / 57.9% / 71.5% | 98.5% / 99.8% | 98.5% / 99.8% |
| Arabic (`ar`) | 84.8% (strip 87.6%) | 92.4% (strip 99.8%) | 1.3% (16/1,217) | 17.2% -> 23.7% | 14.2% / 31.4% / 56.7% | 95.6% / 100.0% | 93.8% / 100.0% |
| Turkish (`tr`) | 92.4% (strip 94.8%) | 98.8% (strip 100.0%) | 0.1% (1/1,127) | 22.6% -> 28.6% | 37.2% / 49.3% / 67.3% | 99.2% / 100.0% | 98.1% / 100.0% |
| Indonesian (`id`) | 95.8% (strip 97.3%) | n/a | 0.0% (0/1,719) | 23.8% -> 29.0% | 43.2% / 57.5% / 71.8% | 99.7% / 100.0% | 99.0% / 100.0% |
| Vietnamese (`vi`) | 92.5% (strip 94.1%) | 82.9% (strip 94.0%) | 1.2% (37/3,019) | 33.3% -> 36.0% | 52.0% / 53.1% / 71.2% | 87.2% / 96.9% | 87.0% / 97.2% |
| Dutch (`nl`) | 95.8% (strip 96.8%) | 75.0% (strip 100.0%) | 0.0% (0/2,380) | 27.1% -> 35.4% | 45.7% / 64.1% / 82.8% | 98.7% / 99.9% | 98.8% / 100.0% |
| Polish (`pl`) | 94.3% (strip 95.6%) | 97.1% (strip 100.0%) | 0.0% (0/1,564) | 21.0% -> 30.5% | 32.4% / 51.7% / 65.4% | 98.8% / 100.0% | 98.8% / 100.0% |
| Persian (`fa`) | 90.2% (strip 92.1%) | 88.8% (strip 100.0%) | 0.0% (1/2,457) | 24.6% -> 30.1% | 26.7% / 56.7% / 78.1% | 97.3% / 100.0% | 97.8% / 99.8% |
| Ukrainian (`uk`) | 93.5% (strip 95.1%) | 100.0% (strip 100.0%) | 0.0% (0/1,340) | 22.7% -> 31.0% | 41.2% / 66.6% / 79.5% | 100.0% / 100.0% | 99.8% / 100.0% |
| Swedish (`sv`) | 95.3% (strip 96.9%) | 94.9% (strip 98.9%) | 0.1% (1/1,875) | 30.9% -> 36.1% | 39.8% / 61.6% / 77.1% | 99.5% / 100.0% | 99.7% / 100.0% |
| Hebrew (`he`) | 91.6% (strip 93.1%) | n/a | 0.0% (0/1,570) | 23.8% -> 30.5% | 26.7% / 56.7% / 80.3% | 91.9% / 99.2% | 91.6% / 98.7% |
| Greek (`el`) | 95.6% (strip 96.4%) | 98.0% (strip 100.0%) | 0.4% (7/1,681) | 27.0% -> 32.0% | 40.7% / 61.9% / 73.4% | 98.4% / 100.0% | 98.1% / 100.0% |
| Czech (`cs`) | 93.5% (strip 95.7%) | 96.7% (strip 99.6%) | 0.3% (5/1,557) | 20.0% -> 28.4% | 27.0% / 47.3% / 67.5% | 97.5% / 100.0% | 98.6% / 100.0% |
| Romanian (`ro`) | 94.0% (strip 95.5%) | 94.2% (strip 100.0%) | 0.3% (6/2,017) | 26.8% -> 32.0% | 37.7% / 62.2% / 75.5% | 97.8% / 100.0% | 98.3% / 100.0% |

English benchmarks (`Scripts/benchmark-predictions.sh` and `Scripts/benchmark-swipes.sh`) match `origin/main` with zero regression (858/888 first choice, 96.62%, and 884/888 top three, 99.55% on synthetic swipes; 0/398 known words changed and 279/307 single slips recovered on `Tests/TypingMessages.txt`).
