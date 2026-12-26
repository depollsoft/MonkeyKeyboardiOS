"""Regression checks for training text. No training dependencies required."""

from pathlib import Path
import runpy
import tempfile
import unittest

from language_text import clean_text, lower_for, tokenize_for_predictor


class LanguageTextTests(unittest.TestCase):
    def test_hebrew_marks_and_word_boundaries(self):
        vocabulary = runpy.run_path(str(Path(__file__).with_name("prepare-languages.py")))
        context = runpy.run_path(str(Path(__file__).with_name("build-language-context-models.py")))
        for tokenize in (vocabulary["tokenize"], context["tokenize"], tokenize_for_predictor):
            for text in ("בית ספר", "בית־ספר", "בֵּית־סֵפֶר", "בית׀ספר", "בית׆ספר"):
                with self.subTest(tokenizer=tokenize.__name__, text=text):
                    self.assertEqual(tokenize("he", text), ["בית", "ספר"])

    def test_hebrew_compounds_do_not_become_vocabulary_entries(self):
        prepare = runpy.run_path(str(Path(__file__).with_name("prepare-languages.py")))
        with tempfile.TemporaryDirectory() as folder:
            freq = Path(folder) / "freq.txt"
            freq.write_text("בית־ספר 100\n", encoding="utf-8")
            words = prepare["build_vocabulary"]("he", freq, ["בֵּית־סֵפֶר"] * 3, Path(folder) / "words.txt")
        self.assertIn("בית", words)
        self.assertIn("ספר", words)
        self.assertNotIn("ביתספר", words)

    def test_hebrew_marks_within_words_and_end_of_verse(self):
        self.assertEqual(clean_text("he", "שָׁל֖וֹם"), "שלום")
        self.assertEqual(tokenize_for_predictor("he", "שלום׃עולם"), ["שלום", "<bos>", "עולם"])

    def test_hebrew_verses_split_before_the_length_limit(self):
        prepare = runpy.run_path(str(Path(__file__).with_name("prepare-languages.py")))
        first = "שלום " * 22 + "עולם"
        second = "בית־ספר " * 15 + "חדש"
        for separator in ("׃ ", "׃"):
            with self.subTest(separator=separator):
                paragraph = f"{first}{separator}{second}׃"
                self.assertGreater(len(paragraph), 200)
                self.assertEqual(prepare["wiki_sentences"]([paragraph], "he", 2),
                                 [first + ".", second.replace("־", " ") + "."])

    def test_other_language_rules(self):
        self.assertEqual(clean_text("ar", "شُكْرًا"), "شكرا")
        self.assertEqual(clean_text("fa", "مي\u200cكنم"), "می کنم")
        self.assertEqual(clean_text("ro", "Ştiinţă"), "Știință")
        self.assertEqual(lower_for("tr", "İSTANBUL I"), "istanbul ı")
        self.assertEqual(tokenize_for_predictor("fr", "C'est, bon!"), ["c'est", "<comma>", "bon", "<bos>"])


if __name__ == "__main__":
    unittest.main()
