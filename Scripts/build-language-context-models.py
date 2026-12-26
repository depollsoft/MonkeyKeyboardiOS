#!/usr/bin/env python3
"""Build Keyboard/ContextModel_<lang>.bin (MKLM v1) for the 9 additional languages.

Combines:
- Training split sentences (Tatoeba CC BY 2.0 FR + Wikipedia CC BY-SA 4.0)
- Google Books Ngram Frequency v3 2-grams and 3-grams (CC BY 3.0) where available (es, fr, de, it, ru)
- Bundled Keyboard/Words_<lang>.txt vocabulary (CC BY-SA 4.0)
"""

from __future__ import annotations

import argparse
import csv
import math
import re
import struct
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path

MAGIC = b"MKLM"
VERSION = 1
LOG_MIN = -11.5
LOG_MAX = 0.0
BOS = "<bos>"
EOS = "<eos>"

LANGS = [
    "es", "fr", "de", "pt", "it", "ru", "ar", "tr", "id",
    "vi", "nl", "pl", "fa", "uk", "sv", "he", "el", "cs", "ro",
]
ARABIC_DIACRITICS = re.compile(r"[\u064B-\u065F\u0670\u0640]")
HEBREW_NIQQUD = re.compile(r"[\u0591-\u05C7]")


def clean_text(lang: str, text: str) -> str:
    text = unicodedata.normalize("NFC", text)
    if lang == "ar":
        return ARABIC_DIACRITICS.sub("", text)
    if lang == "fa":
        text = ARABIC_DIACRITICS.sub("", text)
        return (
            text.replace("\u064A", "\u06CC")
            .replace("\u0649", "\u06CC")
            .replace("\u0643", "\u06A9")
            .replace("\u06C0", "\u0647")
            .replace("\u200C", " ")
        )
    if lang == "he":
        return HEBREW_NIQQUD.sub("", text)
    if lang == "ro":
        return text.replace("ş", "ș").replace("Ş", "Ș").replace("ţ", "ț").replace("Ţ", "Ț")
    return text


def lower_for(lang: str, s: str) -> str:
    if lang == "tr":
        return s.replace("I", "ı").replace("İ", "i").lower()
    return s.lower()


def tokenize(lang: str, text: str) -> list[str]:
    text = clean_text(lang, text)
    if lang == "ar":
        return re.findall(r"[\u0621-\u063A\u0641-\u064A]+", text)
    if lang == "fa":
        return re.findall(r"[\u0621-\u063A\u0641-\u0648\u067E\u0686\u0698\u06A9\u06AF\u06CC]+", text)
    if lang == "he":
        return re.findall(r"[\u05D0-\u05EA]+", text)
    if lang == "el":
        return re.findall(r"[Α-Ωα-ωΆΈΉΊΌΎΏΪΫάέήίόύώϊϋΐΰς]+", text)
    if lang == "ru":
        return re.findall(r"[А-Яа-яЁё]+", text)
    if lang == "uk":
        return [
            t.replace("’", "'").strip("'")
            for t in re.findall(r"[А-ЩЬЮЯЄІЇҐа-щьюяєіїґ]+(?:['’][А-ЩЬЮЯЄІЇҐа-щьюяєіїґ]+)?", text)
        ]
    if lang in ("fr", "it"):
        return [
            t.replace("’", "'").strip("'")
            for t in re.findall(r"[A-Za-zÀ-ÖØ-öø-ÿœæŒÆ]+(?:['’][A-Za-zÀ-ÖØ-öø-ÿœæŒÆ]+)?", text)
        ]
    if lang == "tr":
        return re.findall(r"[A-Za-zÇçĞğİıÖöŞşÜüÂâÎîÛû]+", text)
    if lang == "de":
        return re.findall(r"[A-Za-zÄÖÜäöüß]+", text)
    if lang == "vi":
        return re.findall(r"[A-Za-zÀ-ỹĐđ]+", text)
    if lang == "pl":
        return re.findall(r"[A-Za-zĄąĆćĘęŁłŃńÓóŚśŹźŻż]+", text)
    if lang == "cs":
        return re.findall(r"[A-Za-zÁáČčĎďÉéĚěÍíŇňÓóŘřŠšŤťÚúŮůÝýŽž]+", text)
    if lang == "ro":
        return re.findall(r"[A-Za-zĂăÂâÎîȘșȚț]+", text)
    return re.findall(r"[A-Za-zÀ-ÖØ-öø-ÿ]+", text)


def quantize_log_prob(log_p: float) -> int:
    clamped = max(LOG_MIN, min(LOG_MAX, log_p))
    scaled = (clamped - LOG_MIN) / (LOG_MAX - LOG_MIN)
    return max(1, min(255, int(round(1 + scaled * 254))))


def load_google_ngrams(path: Path, lang: str, n: int, allowed: set[str]):
    counts: Counter[tuple[str, ...]] = Counter()
    if not path.exists():
        return counts
    with path.open("r", encoding="utf-8", errors="ignore") as f:
        reader = csv.reader(f)
        header = next(reader, None)
        if not header:
            return counts
        for row in reader:
            if len(row) < 2:
                continue
            parts = [lower_for(lang, clean_text(lang, p.strip())) for p in row[0].split()]
            if len(parts) != n:
                continue
            if not all(p in allowed for p in parts):
                continue
            try:
                c = int(float(row[1]))
            except ValueError:
                continue
            if c > 0:
                counts[tuple(parts)] += c
    return counts


def build_for_language(
    lang: str,
    vocab_path: Path,
    train_path: Path,
    ngrams_dir: Path,
    output_path: Path,
    max_bigrams: int = 55_000,
    max_trigrams: int = 28_000,
):
    allowed = {
        lower_for(lang, line.strip())
        for line in vocab_path.read_text(encoding="utf-8").splitlines()
        if line.strip()
    }
    raw_bigrams: dict[tuple[str, str], float] = defaultdict(float)
    raw_trigrams: dict[tuple[str, str, str], float] = defaultdict(float)

    # 1. Count n-grams from conversational training split (Tatoeba + Wiki),
    # splitting multi-sentence lines on sentence boundaries (including Greek ';')
    # so BOS/EOS and n-grams match inference boundaries.
    sentence_splitter = re.compile(r"[.!?؟…;]+") if lang == "el" else re.compile(r"[.!?؟…]+")
    corpus_bi: Counter[tuple[str, str]] = Counter()
    corpus_tri: Counter[tuple[str, str, str]] = Counter()
    with train_path.open("r", encoding="utf-8") as f:
        for line in f:
            for sent in sentence_splitter.split(line):
                toks = [lower_for(lang, t) for t in tokenize(lang, sent)]
                toks = [t for t in toks if t]
                if len(toks) < 2:
                    continue
                if toks[0] in allowed:
                    corpus_bi[(BOS, toks[0])] += 1
                if toks[-1] in allowed:
                    corpus_bi[(toks[-1], EOS)] += 1
                if len(toks) >= 2 and toks[0] in allowed and toks[1] in allowed:
                    corpus_tri[(BOS, toks[0], toks[1])] += 1
                for i in range(len(toks) - 1):
                    w1, w2 = toks[i], toks[i + 1]
                    if w1 in allowed and w2 in allowed:
                        corpus_bi[(w1, w2)] += 1
                for i in range(len(toks) - 2):
                    w1, w2, w3 = toks[i], toks[i + 1], toks[i + 2]
                    if w1 in allowed and w2 in allowed and w3 in allowed:
                        corpus_tri[(w1, w2, w3)] += 1

    # Require minimum support >= 2 unless small corpus.
    min_bi = 2
    min_tri = 2
    for pair, c in corpus_bi.items():
        if c >= min_bi:
            raw_bigrams[pair] += float(c) * 100.0
    for tri, c in corpus_tri.items():
        if c >= min_tri:
            raw_trigrams[tri] += float(c) * 100.0

    # 2. Blend Google Books Ngrams (CC BY 3.0) when available, scaled to complement conversation counts.
    gb_bi = load_google_ngrams(ngrams_dir / f"2grams_{lang}.csv", lang, 2, allowed)
    gb_tri = load_google_ngrams(ngrams_dir / f"3grams_{lang}.csv", lang, 3, allowed)
    if gb_bi:
        max_c_bi = max(raw_bigrams.values()) if raw_bigrams else 1000.0
        max_g_bi = max(gb_bi.values())
        scale_bi = (max_c_bi * 0.45) / max(1, max_g_bi)
        for pair, c in gb_bi.items():
            raw_bigrams[pair] += float(c) * scale_bi
    if gb_tri:
        max_c_tri = max(raw_trigrams.values()) if raw_trigrams else 1000.0
        max_g_tri = max(gb_tri.values())
        scale_tri = (max_c_tri * 0.45) / max(1, max_g_tri)
        for tri, c in gb_tri.items():
            raw_trigrams[tri] += float(c) * scale_tri

    # Compute full outgoing totals before pruning for well-calibrated probabilities.
    bigram_totals: dict[str, float] = defaultdict(float)
    for (w1, _w2), count in raw_bigrams.items():
        bigram_totals[w1] += count
    trigram_totals: dict[tuple[str, str], float] = defaultdict(float)
    for (w1, w2, _w3), count in raw_trigrams.items():
        trigram_totals[(w1, w2)] += count

    # Preserve top 8 successors of the top 1,200 words, then fill by frequency.
    keep_bigrams: set[tuple[str, str]] = set()
    by_first: dict[str, list[tuple[str, float]]] = defaultdict(list)
    for (w1, w2), count in raw_bigrams.items():
        by_first[w1].append((w2, count))
    top_first = sorted(bigram_totals.keys(), key=lambda w: bigram_totals[w], reverse=True)[:1_200]
    for w1 in top_first:
        for w2, _ in sorted(by_first[w1], key=lambda item: item[1], reverse=True)[:8]:
            keep_bigrams.add((w1, w2))

    remaining_bi = sorted(
        ((pair, c) for pair, c in raw_bigrams.items() if pair not in keep_bigrams),
        key=lambda item: item[1],
        reverse=True,
    )
    for pair, _ in remaining_bi[: max(0, max_bigrams - len(keep_bigrams))]:
        keep_bigrams.add(pair)

    keep_trigrams = {
        tri
        for tri, _ in sorted(raw_trigrams.items(), key=lambda item: item[1], reverse=True)[:max_trigrams]
    }

    vocab_words: set[str] = set()
    for w1, w2 in keep_bigrams:
        vocab_words.add(w1)
        vocab_words.add(w2)
    for w1, w2, w3 in keep_trigrams:
        vocab_words.add(w1)
        vocab_words.add(w2)
        vocab_words.add(w3)
    vocab_words.discard(BOS)
    vocab_words.discard(EOS)
    vocab = [BOS, EOS] + sorted(vocab_words)
    if len(vocab) > 65_535:
        raise ValueError(f"{lang}: vocab too large ({len(vocab)})")
    word_to_id = {w: idx for idx, w in enumerate(vocab)}

    # Calibrated Laplace smoothing proportional to typical head mass.
    alpha_bi = 800.0
    alpha_tri = 500.0

    encoded_bi = []
    for w1, w2 in keep_bigrams:
        count = raw_bigrams[(w1, w2)]
        total = bigram_totals[w1]
        smooth = 0.0 if w1 == BOS or w2 == EOS else alpha_bi
        prob = count / max(1.0, total + smooth)
        encoded_bi.append((word_to_id[w1], word_to_id[w2], quantize_log_prob(math.log(max(prob, 1e-12)))))
    encoded_bi.sort()

    encoded_tri = []
    for w1, w2, w3 in keep_trigrams:
        count = raw_trigrams[(w1, w2, w3)]
        prob = count / max(1.0, trigram_totals[(w1, w2)] + alpha_tri)
        encoded_tri.append((word_to_id[w1], word_to_id[w2], word_to_id[w3], quantize_log_prob(math.log(max(prob, 1e-12)))))
    encoded_tri.sort()

    # Neutral POS matrix + zero POS masks (language-independent MKLM v1).
    pos_matrix = [0] * 64

    buf = bytearray()
    buf += struct.pack("<4sHIIIff", MAGIC, VERSION, len(vocab), len(encoded_bi), len(encoded_tri), LOG_MIN, LOG_MAX)
    buf += struct.pack("<64b", *pos_matrix)
    buf += bytes(len(vocab))  # zero POS masks
    for w in vocab:
        raw = w.encode("utf-8")
        if len(raw) > 255:
            raise ValueError(f"Word too long: {w}")
        buf.append(len(raw))
        buf += raw
    for w1_id, w2_id, q in encoded_bi:
        buf += struct.pack("<HHB", w1_id, w2_id, q)
    for w1_id, w2_id, w3_id, q in encoded_tri:
        buf += struct.pack("<HHHB", w1_id, w2_id, w3_id, q)

    output_path.write_bytes(buf)
    print(
        f"  {lang}: wrote {output_path.name} ({len(buf):,} bytes): "
        f"vocab={len(vocab):,} bi={len(encoded_bi):,} tri={len(encoded_tri):,}",
        flush=True,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--raw-dir", type=Path, required=True)
    parser.add_argument("--splits-dir", type=Path, required=True)
    parser.add_argument("--langs", nargs="*", default=LANGS)
    args = parser.parse_args()

    repo = Path(__file__).resolve().parents[1]
    for lang in args.langs:
        build_for_language(
            lang=lang,
            vocab_path=repo / "Keyboard" / f"Words_{lang}.txt",
            train_path=args.splits_dir / lang / "train.txt",
            ngrams_dir=args.raw_dir / "ngrams",
            output_path=repo / "Keyboard" / f"ContextModel_{lang}.bin",
        )


if __name__ == "__main__":
    main()
