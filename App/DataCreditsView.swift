import SwiftUI

/// Credits and license notices for the word lists, models, emoji and themes bundled with the app.
struct DataCreditsView: View {
    var body: some View {
        List {
            Section("Vocabulary") {
                note("Adapted from Hermit Dave’s FrequencyWords across all 20 supported languages, based on OpenSubtitles 2018. We filtered fragments, restored contractions and diacritics, added device vocabulary, and preserved German noun capitalization. The adapted lists use the same license. English is bundled with the app; additional languages download via Apple On-Demand Resources.")
                link("FrequencyWords", "https://github.com/hermitdave/FrequencyWords")
                link("OpenSubtitles 2018", "https://opus.nlpl.eu/legacy/OpenSubtitles-v2018.php")
                link("License (CC BY-SA 4.0)", "https://creativecommons.org/licenses/by-sa/4.0/")
            }
            Section("Suggestions and corrections") {
                note("The models include word and phrase frequencies from Google Books Ngram data (English, Spanish, French, German, Italian, Russian, and Hebrew). We filtered, combined and rescaled the counts.")
                link("Google Books Ngram Frequency lists", "https://github.com/orgtre/google-books-ngram-frequency")
                link("Google Books Ngram data", "https://storage.googleapis.com/books/ngrams/books/datasetsv3.html")
                link("License (CC BY 3.0)", "https://creativecommons.org/licenses/by/3.0/")
                note("Word pairs also come from SymSpell’s English bigram dictionary, derived from Google Books Ngram data and SCOWL.\nCopyright (c) 2018 Wolf Garbe. MIT License, below.")
                link("SymSpell", "https://github.com/wolfgarbe/SymSpell")
                link("SCOWL", "http://wordlist.aspell.net/")
                note("English conversation frequencies were computed from Topical-Chat.\nCopyright Amazon.com, Inc. or its affiliates.")
                link("Topical-Chat", "https://github.com/alexa/Topical-Chat")
                link("License (CDLA-Sharing 1.0)", "https://cdla.dev/sharing-1-0/")
                note("Multilingual phrase and word models were trained on sentence corpora from Tatoeba and Wikimedia Wikipedia.")
                link("Tatoeba", "https://tatoeba.org/")
                link("License (CC BY 2.0 FR)", "https://creativecommons.org/licenses/by/2.0/fr/")
                link("Wikimedia Wikipedia", "https://huggingface.co/datasets/wikimedia/wikipedia")
                link("License (CC BY-SA 4.0)", "https://creativecommons.org/licenses/by-sa/4.0/")
            }
            Section("Swipe typing") {
                note("The gesture model was trained on FUTO’s swipe recordings.\nCopyright (c) 2025 FUTO. MIT License, below.")
                link("FUTO swipe dataset", "https://huggingface.co/datasets/futo-org/swipe.futo.org")
            }
            Section("Emoji") {
                note("Emoji names and keywords come from Unicode Emoji and CLDR.\nCopyright © 1991-2026 Unicode, Inc.")
                link("License (Unicode License v3)", "https://www.unicode.org/license.txt")
            }
            Section("Color themes") {
                note("We copied the built-in palettes, except Monkey Dark and Monkey Light, from iTerm2-Color-Schemes. Its MIT License covers the collection. Each palette has its own author and license.\nCollection copyright (c) 2011 to Present Mark Badolato.")
                link("iTerm2-Color-Schemes", "https://github.com/mbadolato/iTerm2-Color-Schemes")
                note(Self.mitThemes)
                note("TokyoNight by Folke Lemaitre is available under the Apache License 2.0.")
                link("TokyoNight", "https://github.com/folke/tokyonight.nvim")
                license("Apache License 2.0", "Apache-2.0")
            }
            Section("MIT License") {
                note(Self.mitLicense).textSelection(.enabled)
            }
        }
        .navigationTitle("Data and Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote)
    }

    private func link(_ title: String, _ address: String) -> some View {
        Link(title, destination: URL(string: address)!)
    }

    /// Opens a full license text bundled in the app, so it is readable offline.
    private func license(_ title: String, _ file: String) -> some View {
        NavigationLink(title) { LicenseTextView(title: title, file: file) }
            .accessibilityIdentifier("credits.license.\(file)")
    }

    private static let mitThemes = """
        These projects use the MIT License, below:
        Atom One: Copyright (c) 2011-2022 GitHub Inc.
        Ayu: Copyright (c) 2016 Ike Kurghinyan
        Catppuccin: Copyright (c) 2021 Catppuccin
        Dracula: Copyright (c) 2023 Dracula Theme
        GitHub: Copyright (c) 2020 Primer
        Gruvbox: Pavel Pertsev
        Night Owl: Copyright (c) 2018 Sarah Drasner
        Nord: Copyright (c) 2016-present Sven Greb
        Solarized: Copyright (c) 2011 Ethan Schoonover
        """

    private static let mitLicense = """
        Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

        The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

        THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
        """
}

private struct LicenseTextView: View {
    let title: String
    let file: String

    /// One paragraph per row keeps long licenses quick to lay out.
    private var paragraphs: [String] {
        guard let url = Bundle.main.url(forResource: file, withExtension: "txt", subdirectory: "Licenses"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n\n")
            .map { paragraph in
                paragraph.split(separator: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
            .filter { !$0.isEmpty }
            .enumerated()
            // Keep the title's line breaks. Elsewhere, drop the hard wraps meant for 80 columns.
            .map { index, lines in lines.joined(separator: index == 0 ? "\n" : " ") }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { index, paragraph in
                    Text(paragraph)
                        .accessibilityIdentifier("license.paragraph.\(index)")
                }
            }
            .font(.footnote)
            .textSelection(.enabled)
            .padding()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
