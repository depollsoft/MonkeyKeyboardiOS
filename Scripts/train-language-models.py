#!/usr/bin/env python3
"""Train compact on-device neural word predictors (MKWP v2) and layout-specific
CTC swipe gesture models (MKS2) for the 9 additional languages on Apple Silicon MPS.

Both formats stay quantized/compact for the iOS keyboard extension memory budget.
"""

from __future__ import annotations

import argparse
import hashlib
import math
import re
import struct
import time
import unicodedata
from collections import Counter
from pathlib import Path

import numpy as np
import torch
from torch import nn
from torch.nn.utils.fusion import fuse_conv_bn_eval

LANGS = [
    "es", "fr", "de", "pt", "it", "ru", "ar", "tr", "id",
    "vi", "nl", "pl", "fa", "uk", "sv", "he", "el", "cs", "ro",
]

# Exact keyboard layouts matching Keyboard/KeyboardLanguage.swift
LAYOUT_ROWS = {
    "es": ("qwertyuiop", "asdfghjklñ", "zxcvbnm"),
    "fr": ("azertyuiop", "qsdfghjklm", "wxcvbn'"),
    "de": ("qwertzuiop", "asdfghjkl", "yxcvbnm"),
    "pt": ("qwertyuiop", "asdfghjkl", "zxcvbnm"),
    "it": ("qwertyuiop", "asdfghjkl", "zxcvbnm"),
    "ru": ("йцукенгшщзх", "фывапролджэ", "ячсмитьбю"),
    "ar": ("ضصثقفغعهخحج", "شسيبلاتنمكط", "ذءرىةوزظد"),
    "tr": ("qwertyuiop", "asdfghjkl", "zxcvbnm"),
    "id": ("qwertyuiop", "asdfghjkl", "zxcvbnm"),
    "vi": ("qwertyuiop", "asdfghjkl", "zxcvbnm"),
    "nl": ("qwertyuiop", "asdfghjkl", "zxcvbnm"),
    "pl": ("qwertyuiop", "asdfghjkl", "zxcvbnm"),
    "fa": ("ضصثقفغعهخحج", "شسیبلاتنمکگ", "ظطزرذدپوچ"),
    "uk": ("йцукенгшщзх", "фівапролджє", "ячсмитьбю"),
    "sv": ("qwertyuiopå", "asdfghjklöä", "zxcvbnm"),
    "he": ("קראטוןםפףץ", "שדגכעיחלךת", "זסבהנמצ"),
    "el": ("ςερτυθιοπ", "ασδφγηξκλ", "ζχψωβνμ"),
    "cs": ("qwertzuiop", "asdfghjkl", "yxcvbnm"),
    "ro": ("qwertyuiop", "asdfghjkl", "zxcvbnm"),
}

SPECIAL = ["<bos>", "<unk>", "<num>", "<comma>"]
BOS, UNKNOWN, NUMBER, CLAUSE = range(len(SPECIAL))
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


def build_alphabet(lang: str):
    """Mirror KeyboardAlphabet in Keyboard/KeyboardLanguage.swift exactly."""
    rows = LAYOUT_ROWS[lang]
    cols = max(10, max(len(r) for r in rows))
    key_pos = {}
    for r_idx, row in enumerate(rows):
        inset = (cols - len(row)) / 2.0
        for c_idx, ch in enumerate(row):
            if ch.isalpha():
                key_pos[ch] = (inset + c_idx + 0.5, r_idx + 0.5)

    if rows[0][0].isascii():
        ordered = [chr(c) for c in range(97, 123)]
        for row in rows:
            for ch in row:
                if ch.isalpha() and ch not in ordered:
                    ordered.append(ch)
    else:
        ordered = []
        for row in rows:
            for ch in row:
                if ch.isalpha() and ch not in ordered:
                    ordered.append(ch)

    assert len(ordered) <= 32, f"{lang}: alphabet size {len(ordered)} > 32"
    char_to_idx = {ch: i for i, ch in enumerate(ordered)}
    centers = [key_pos[ch] for ch in ordered]

    # Variant folding matching KeyboardAlphabet
    variant_map: dict[str, list[int]] = {ch: [i] for i, ch in enumerate(ordered)}

    def add_variants(chars: str, base: str):
        idx = char_to_idx[base]
        for ch in chars:
            variant_map[ch] = [idx]

    def add_multi(ch: str, exp: str):
        variant_map[ch] = [char_to_idx[c] for c in exp]

    if lang == "es":
        add_variants("áàäâ", "a")
        add_variants("éèëê", "e")
        add_variants("íìïî", "i")
        add_variants("óòöô", "o")
        add_variants("úùüû", "u")
    elif lang == "fr":
        add_variants("àâäá", "a")
        add_variants("éèêë", "e")
        add_variants("îïíì", "i")
        add_variants("ôöóò", "o")
        add_variants("ùûüú", "u")
        add_variants("ç", "c")
        add_variants("ÿ", "y")
        add_multi("œ", "oe")
        add_multi("æ", "ae")
    elif lang == "de":
        add_variants("äàáâ", "a")
        add_variants("öòóô", "o")
        add_variants("üùúû", "u")
        add_variants("éèê", "e")
        add_multi("ß", "ss")
    elif lang == "pt":
        add_variants("áàâãä", "a")
        add_variants("éèêë", "e")
        add_variants("íìîï", "i")
        add_variants("óòôõö", "o")
        add_variants("úùûü", "u")
        add_variants("ç", "c")
    elif lang == "it":
        add_variants("àáâä", "a")
        add_variants("èéêë", "e")
        add_variants("ìíîï", "i")
        add_variants("òóôö", "o")
        add_variants("ùúûü", "u")
    elif lang == "tr":
        add_variants("ç", "c")
        add_variants("ğ", "g")
        add_variants("ıî", "i")
        add_variants("öô", "o")
        add_variants("ş", "s")
        add_variants("üû", "u")
        add_variants("â", "a")
    elif lang == "ru":
        add_variants("ё", "е")
        add_variants("ъ", "ь")
    elif lang == "ar":
        add_variants("أإآٱ", "ا")
        add_variants("ؤ", "و")
        add_variants("ئ", "ي")
    elif lang == "vi":
        add_variants("áàảãạăắằẳẵặâấầẩẫậ", "a")
        add_variants("éèẻẽẹêếềểễệ", "e")
        add_variants("íìỉĩị", "i")
        add_variants("óòỏõọôốồổỗộơớờởỡợ", "o")
        add_variants("úùủũụưứừửữự", "u")
        add_variants("ýỳỷỹỵ", "y")
        add_variants("đ", "d")
    elif lang == "nl":
        add_variants("áàäâ", "a")
        add_variants("éèëê", "e")
        add_variants("íìïî", "i")
        add_variants("óòöô", "o")
        add_variants("úùüû", "u")
        add_variants("ç", "c")
        add_variants("ñ", "n")
    elif lang == "pl":
        add_variants("ą", "a")
        add_variants("ć", "c")
        add_variants("ę", "e")
        add_variants("ł", "l")
        add_variants("ń", "n")
        add_variants("ó", "o")
        add_variants("ś", "s")
        add_variants("źż", "z")
    elif lang == "fa":
        add_variants("آأإٱء", "ا")
        add_variants("ژ", "ز")
        add_variants("ئىي", "ی")
        add_variants("ك", "ک")
        add_variants("ؤ", "و")
        add_variants("ةۀ", "ه")
    elif lang == "uk":
        add_variants("ї", "і")
        add_variants("ґ", "г")
    elif lang == "sv":
        add_variants("áàâ", "a")
        add_variants("éèêë", "e")
        add_variants("óòô", "o")
        add_variants("üúù", "u")
    elif lang == "el":
        add_variants("ά", "α")
        add_variants("έ", "ε")
        add_variants("ή", "η")
        add_variants("ίϊΐ", "ι")
        add_variants("ό", "ο")
        add_variants("ύϋΰ", "υ")
        add_variants("ώ", "ω")
    elif lang == "cs":
        add_variants("á", "a")
        add_variants("č", "c")
        add_variants("ď", "d")
        add_variants("éě", "e")
        add_variants("í", "i")
        add_variants("ň", "n")
        add_variants("ó", "o")
        add_variants("ř", "r")
        add_variants("š", "s")
        add_variants("ť", "t")
        add_variants("úů", "u")
        add_variants("ý", "y")
        add_variants("ž", "z")
    elif lang == "ro":
        add_variants("ăâ", "a")
        add_variants("î", "i")
        add_variants("șş", "s")
        add_variants("țţ", "t")

    def swipe_keys(word: str) -> list[int]:
        w = lower_for(lang, clean_text(lang, word))
        out = []
        for ch in w:
            seq = variant_map.get(ch)
            if not seq:
                continue
            for code in seq:
                if not out or out[-1] != code:
                    out.append(code)
        return out

    return ordered, centers, cols, swipe_keys


def clean_arabic(text: str) -> str:
    return ARABIC_DIACRITICS.sub("", text)


# ---------------------------------------------------------------------------
# 1. Neural Word Predictor (MKWP v2)
# ---------------------------------------------------------------------------

HISTORY = 8
EMBEDDING = 48
HIDDEN = 256
FEATURES = 64
MAX_VOCAB = 7_500


def tokenize_for_predictor(lang: str, line: str) -> list[str]:
    line = clean_text(lang, line)
    # Split clauses on comma/semicolon/colon/dash (except Greek where ';' is question mark)
    clause_chars = ",:،؛—–" if lang == "el" else ",;:،؛—–"
    sentence_chars = ".!?؟…;" if lang == "el" else ".!?؟…"
    tokens = []
    for chunk in re.findall(r"[.!?؟…]+|[,;:،؛—–]|[0-9]+|[^\s,;:،؛—–.!?؟…\"'«»()\[\]{}]+(?:'[^\s,;:،؛—–.!?؟…\"'«»()\[\]{}]+)?", line):
        if any(c in sentence_chars for c in chunk):
            if tokens and tokens[-1] != "<bos>":
                tokens.append("<bos>")
        elif chunk in clause_chars:
            if tokens and tokens[-1] not in ("<comma>", "<bos>"):
                tokens.append("<comma>")
        elif chunk.isdigit():
            tokens.append("<num>")
        else:
            w = lower_for(lang, chunk.replace("’", "'").strip("'"))
            if w:
                tokens.append(w)
    return tokens


class WordPredictorNet(nn.Module):
    def __init__(self, vocab_size: int, init_bias: list[float]):
        super().__init__()
        self.emb = nn.Embedding(vocab_size, EMBEDDING)
        self.n = nn.Sequential(
            nn.Flatten(),
            nn.Linear(EMBEDDING * HISTORY, HIDDEN),
            nn.ReLU(),
            nn.Dropout(0.22),
            nn.Linear(HIDDEN, FEATURES),
            nn.Tanh(),
        )
        self.out = nn.Linear(FEATURES, vocab_size)
        nn.init.normal_(self.emb.weight, std=0.2)
        with torch.no_grad():
            self.out.bias.copy_(torch.tensor(init_bias, dtype=torch.float32))

    def forward(self, x):
        inputs = self.emb(x)
        if self.training:
            mask = (torch.rand((*x.shape, 1), device=x.device) < 0.035) & (x[:, :, None] >= len(SPECIAL))
            inputs = torch.where(mask, self.emb.weight[UNKNOWN], inputs)
        return self.out(self.n(inputs))


def train_predictor(lang: str, vocab_path: Path, train_path: Path, output_path: Path, device: str, epochs: int = 12):
    t0 = time.time()
    lex_lines = [lower_for(lang, l.strip()) for l in vocab_path.read_text(encoding="utf-8").splitlines() if l.strip()]
    lex_set = set(lex_lines)

    # Parse training sentences (cap at 250k lines so training stays crisp & balanced).
    freq: Counter[str] = Counter()
    parsed_sents: list[list[str]] = []
    with train_path.open("r", encoding="utf-8") as f:
        for idx, line in enumerate(f):
            if idx >= 260_000:
                break
            toks = tokenize_for_predictor(lang, line)
            if len(toks) < 2:
                continue
            parsed_sents.append(toks)
            for t in toks:
                if t in lex_set:
                    freq[t] += 1

    # Select top vocabulary words present in corpus + top 1,500 lexicon entries.
    chosen = set(lex_lines[:1_500])
    for w, c in freq.most_common(MAX_VOCAB):
        if len(chosen) >= MAX_VOCAB - len(SPECIAL):
            break
        if c >= 4:
            chosen.add(w)
    # Enforce UTF-8 byte length <= 60 (supported by WordPredictor reader).
    chosen = {w for w in chosen if 1 <= len(w.encode("utf-8")) <= 60}
    words = SPECIAL + sorted(chosen)
    ids = {w: i for i, w in enumerate(words)}

    # Build (8-token context, target) training rows, resetting history at sentence boundaries.
    rows = []
    for toks in parsed_sents:
        hist = [BOS] * HISTORY
        for tok in toks:
            if tok == "<bos>":
                hist = [BOS] * HISTORY
                continue
            if tok == "<comma>":
                tid = CLAUSE
            elif tok == "<num>":
                tid = NUMBER
            else:
                tid = ids.get(tok, UNKNOWN)
            if tid >= len(SPECIAL):
                rows.append(hist + [tid])
            hist = hist[1:] + [tid]
            if len(rows) >= 1_200_000:
                break
        if len(rows) >= 1_200_000:
            break

    data = np.asarray(rows, dtype=np.int32)
    total_freq = sum(freq[w] + 1 for w in words[len(SPECIAL) :])
    priors = np.zeros(len(words), dtype=np.float32)
    for i, w in enumerate(words):
        if i < len(SPECIAL):
            priors[i] = -20.0
        else:
            priors[i] = math.log((freq[w] + 1.0) / total_freq)

    init_bias = [math.log(freq[w] + 5.0) - 6.0 if i >= len(SPECIAL) else -10.0 for i, w in enumerate(words)]

    torch.manual_seed(42)
    rng = np.random.default_rng(42)
    model = WordPredictorNet(len(words), init_bias).to(device)
    optimizer = torch.optim.AdamW(model.parameters(), lr=0.0025)
    batch_size = 1024

    for epoch in range(1, epochs + 1):
        if epoch > int(epochs * 0.68):
            for group in optimizer.param_groups:
                group["lr"] *= 0.60
        perm = rng.permutation(len(data))
        shuffled = data[perm]
        loss_sum = 0.0
        n_batches = 0
        for start in range(0, len(shuffled) - batch_size + 1, batch_size):
            batch = torch.from_numpy(shuffled[start : start + batch_size]).long().to(device)
            logits = model(batch[:, :-1])
            loss = nn.functional.cross_entropy(logits, batch[:, -1])
            optimizer.zero_grad(set_to_none=True)
            loss.backward()
            optimizer.step()
            loss_sum += loss.item()
            n_batches += 1
        if epoch in (1, epochs // 2, epochs):
            print(f"    [{lang} predictor] epoch {epoch}/{epochs} loss={loss_sum / max(1, n_batches):.4f}", flush=True)

    model = model.cpu().eval()

    # Export MKWP v2 binary (UTF-8 words, int8 row-quantized weights).
    buf = bytearray(struct.pack("<4s6H", b"MKWP", 2, HISTORY, EMBEDDING, HIDDEN, FEATURES, len(words)))

    def floats(array):
        buf.extend(np.asarray(array, dtype="<f4").tobytes())

    def quantized(weight):
        matrix = weight.detach().numpy()
        scale = np.maximum(np.max(np.abs(matrix), axis=1, keepdims=True), 1e-8) / 127.0
        floats(scale)
        buf.extend(np.rint(matrix / scale).clip(-127, 127).astype(np.int8).tobytes())

    for w in words:
        raw = w.encode("utf-8")
        buf.append(len(raw))
        buf.extend(raw)
    floats(priors)
    quantized(model.emb.weight)
    for layer in (model.n[1], model.n[4], model.out):
        quantized(layer.weight)
        floats(layer.bias.detach().numpy())

    output_path.write_bytes(buf)
    print(
        f"  {lang} predictor: {len(words):,} tokens, {len(data):,} examples -> {output_path.name} "
        f"({len(buf):,} bytes, {time.time() - t0:.1f}s)",
        flush=True,
    )


# ---------------------------------------------------------------------------
# 2. Layout-specific CTC Swipe Gesture Model (MKS2)
# ---------------------------------------------------------------------------

SWIPE_STEPS = 48
SWIPE_WIDTH = 64
SWIPE_DEPTH = 8
SWIPE_MAX_KEYS = 24


def _synthesize_human_stroke(
    pts: np.ndarray,
    split_mid: float,
    rng: np.random.Generator,
) -> tuple[np.ndarray, bool] | None:
    """Synthesize one realistic 60Hz/120Hz human swipe stroke with Catmull-Rom curvature,
    Fitts's-law velocity/dwell profile (producing realistic sampling density), heavy corner
    cutting on sharp turns, occasional turn overshoot, thumb drift/scale, and lift-off hooks."""
    gap = float(rng.choice([0.0, 0.0, 0.0, 0.0, 1.5, 3.0, 4.8]))
    is_split = gap > 0.0
    path = pts.copy()
    if is_split:
        right = (path[:, 0] > split_mid) | ((np.abs(path[:, 0] - split_mid) < 0.25) & (rng.random() < 0.5))
        path[right, 0] += gap

    # Global thumb offset and mild one-thumb scale compression around the stroke centroid.
    centroid = path.mean(axis=0, keepdims=True)
    scale_x = rng.uniform(0.90, 1.05)
    scale_y = rng.uniform(0.88, 1.06)
    path = centroid + (path - centroid) * np.array([[scale_x, scale_y]], dtype=np.float32)
    path += rng.normal(size=(1, 2)).astype(np.float32) * rng.uniform(0.04, 0.18)

    # Per-waypoint aim jitter (clean deliberate swipes through fast sloppy swipes).
    sigma = rng.uniform(0.08, 0.38)
    jitter = rng.normal(size=path.shape).astype(np.float32) * sigma
    jitter[0] *= 0.85
    jitter[-1] *= 0.85
    path = path + jitter

    # Corner cutting or sharp-turn overshoot on interior waypoints.
    if len(path) >= 3:
        raw = path.copy()
        corner_cut = rng.uniform(0.10, 0.42)
        max_cut_keys = rng.uniform(0.35, 1.05)
        overshoot_max = rng.uniform(0.08, 0.26)
        for i in range(1, len(raw) - 1):
            v1 = raw[i] - raw[i - 1]
            v2 = raw[i + 1] - raw[i]
            l1 = float(np.hypot(v1[0], v1[1]))
            l2 = float(np.hypot(v2[0], v2[1]))
            cos_a = float(np.dot(v1, v2) / max(1e-5, l1 * l2))
            if cos_a < -0.15 and rng.random() < 0.28:
                ov = rng.uniform(0.05, overshoot_max)
                path[i] = raw[i] + (v1 / max(1e-5, l1)) * ov
            else:
                mid = 0.5 * (raw[i - 1] + raw[i + 1])
                delta = mid - raw[i]
                dist = float(np.hypot(delta[0], delta[1]))
                if dist > 0.05:
                    t = min(rng.uniform(0.08, corner_cut), max_cut_keys / dist)
                    path[i] = raw[i] + delta * t

    # Occasional leading landing drift or terminal lift-off hook.
    if rng.random() < 0.24:
        hook = path[-1] + rng.normal(size=2).astype(np.float32) * rng.uniform(0.18, 0.42)
        path = np.vstack((path, hook))

    # Simulate 60Hz/120Hz smooth Catmull-Rom trajectory with kinematic velocity/dwell profile.
    spline_blend = rng.uniform(0.35, 1.0)
    ease_blend = rng.uniform(0.35, 1.0)
    speed_exp = rng.uniform(0.48, 0.66)
    speed_gain = rng.uniform(2.5, 4.0)
    n = len(path)
    segments = []
    for seg in range(n - 1):
        p0 = path[max(0, seg - 1)]
        p1 = path[seg]
        p2 = path[seg + 1]
        p3 = path[min(n - 1, seg + 2)]
        dist = float(np.hypot(p2[0] - p1[0], p2[1] - p1[1]))
        steps = max(4, int(round(3.0 + speed_gain * (max(0.2, dist) ** speed_exp))))
        u = np.linspace(0.0, 1.0, steps, endpoint=False, dtype=np.float32)
        # Blend smoothstep (slowing at start/turns/end) with linear motion.
        t = ease_blend * (u * u * (3.0 - 2.0 * u)) + (1.0 - ease_blend) * u
        t = t[:, None]
        t2 = t * t
        t3 = t2 * t
        cr = 0.5 * (
            (2.0 * p1)
            + (-p0 + p2) * t
            + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
            + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
        )
        lin = p1 + (p2 - p1) * t
        segments.append(spline_blend * cr + (1.0 - spline_blend) * lin)
    xy = np.vstack(segments + [path[-1:]]).astype(np.float32)

    if is_split:
        xy[:, 0] -= np.clip(xy[:, 0] - split_mid, 0.0, gap)

    # Resample uniformly by arc length while preserving fractional sample index for density.
    d = np.diff(xy, axis=0)
    arc = np.hypot(d[:, 0], d[:, 1]).cumsum()
    if len(arc) == 0 or arc[-1] < 0.3:
        return None
    arc = np.insert(arc, 0, 0.0)
    positions = np.linspace(0.0, arc[-1], SWIPE_STEPS)
    x = np.interp(positions, arc, xy[:, 0])
    y = np.interp(positions, arc, xy[:, 1])
    raw_idx = np.arange(len(xy), dtype=np.float64)
    if is_split:
        indices = np.arange(SWIPE_STEPS, dtype=np.float32)
    else:
        indices = (np.interp(positions, arc, raw_idx) * (SWIPE_STEPS - 1) / max(1, len(xy) - 1)).astype(np.float32)
    return np.stack([x, y, indices], axis=-1).astype(np.float32), is_split


def generate_swipe_strokes(
    lang: str,
    vocab_path: Path,
    train_path: Path | None,
    centers_list: list[tuple[float, float]],
    cols: int,
    swipe_keys_fn,
):
    """Synthesize Zipfian corpus-weighted + tail-coverage human-kinematics swipe strokes."""
    rng = np.random.default_rng(191 + sum(ord(c) for c in lang))
    centers_arr = np.array(centers_list, dtype=np.float32)
    split_mid = cols / 2.0
    entries = [e.strip() for e in vocab_path.read_text(encoding="utf-8").splitlines() if e.strip()]

    # Measure empirical word frequencies from the training corpus when available so everyday
    # words (like Hebrew שלום/מה/רוצה) dominate the model prior just like real human recordings.
    corpus_freq: Counter[str] = Counter()
    if train_path is not None and train_path.exists():
        with train_path.open("r", encoding="utf-8") as f:
            for idx, line in enumerate(f):
                if idx >= 260_000:
                    break
                for tok in tokenize_for_predictor(lang, line):
                    if not tok.startswith("<"):
                        corpus_freq[tok] += 1

    valid_entries: list[tuple[int, str, list[int]]] = []
    for rank, entry in enumerate(entries):
        seq = swipe_keys_fn(entry)
        if 2 <= len(seq) <= SWIPE_MAX_KEYS:
            valid_entries.append((rank, entry, seq))

    # Compute per-word repetition budget: compressed Zipfian corpus weighting (~210k strokes)
    # plus tail vocabulary coverage (~65k strokes) for ~275k total strokes per language.
    weights = np.zeros(len(valid_entries), dtype=np.float64)
    for i, (rank, entry, _) in enumerate(valid_entries):
        low = lower_for(lang, entry)
        c = corpus_freq.get(low, 0)
        if c > 0:
            weights[i] = (c ** 0.58)
        else:
            weights[i] = max(0.05, 80.0 / ((rank + 40.0) ** 0.72))
    weights /= max(1e-12, weights.sum())
    zipf_counts = np.rint(weights * 210_000).astype(np.int32)

    paths = []
    targets = []
    split_flags = []

    for i, (rank, _, seq) in enumerate(valid_entries):
        # Guarantee broad coverage on the top 15k and light tail coverage beyond 15k.
        base_cov = 3 if rank < 3_000 else (2 if rank < 15_000 else 1)
        reps = int(min(320, max(base_cov, zipf_counts[i] + base_cov)))
        pts = centers_arr[seq]
        target = [k + 1 for k in seq] + [0] * (SWIPE_MAX_KEYS - len(seq))
        for _ in range(reps):
            sample = _synthesize_human_stroke(pts, split_mid, rng)
            if sample is None:
                continue
            arr, is_split = sample
            paths.append(arr)
            targets.append(target)
            split_flags.append(is_split)

    return (
        torch.from_numpy(np.asarray(paths, dtype=np.float32)),
        torch.tensor(targets, dtype=torch.long),
        torch.tensor(split_flags, dtype=torch.bool),
    )


def train_swipe_model(
    lang: str,
    vocab_path: Path,
    train_path: Path | None,
    output_path: Path,
    device: str,
    epochs: int = 10,
):
    t0 = time.time()
    ordered, centers_list, cols, swipe_keys_fn = build_alphabet(lang)
    key_count = len(ordered)
    features_dim = key_count + 6
    symbols_dim = key_count + 1

    paths, targets, split_flags = generate_swipe_strokes(
        lang, vocab_path, train_path, centers_list, cols, swipe_keys_fn
    )
    centers_t = torch.tensor(centers_list, dtype=torch.float32)
    half_cols = cols / 2.0
    pos_scale = torch.tensor([1.0 / half_cols, 0.66], dtype=torch.float32)
    pos_center = torch.tensor([half_cols, 1.5], dtype=torch.float32)

    def make_features(batch: torch.Tensor, is_split: torch.Tensor) -> torch.Tensor:
        p = batch[:, :, :2] + torch.randn(len(batch), 1, 2) * 0.065
        dx = p[:, :, 0:1] - centers_t[:, 0]
        dy = p[:, :, 1:2] - centers_t[:, 1]
        proximity = torch.relu(1.0 - 0.65 * (dx * dx + dy * dy))
        d = p[:, 1:] - p[:, :-1]
        delta = torch.cat([d[:, 0:1], d], dim=1)
        # Match SwipeModel.predict: log sampling density on continuous strokes, zero on split
        # strokes and 30% randomly masked so uniform/sparse touches stay accurate too.
        density = torch.diff(batch[:, :, 2:3], dim=1).clamp(0.15, 6.0).log()
        keep_density = (~is_split)[:, None, None] & (torch.rand(len(batch), 1, 1) > 0.30)
        density = density * keep_density.float()
        density = torch.cat([density[:, 0:1], density], dim=1)
        step = torch.linalg.norm(delta, dim=2, keepdim=True).mean(dim=1, keepdim=True).expand(-1, SWIPE_STEPS, -1)
        position = (p - pos_center) * pos_scale
        return torch.cat([proximity, position, delta * 3.0, density, step * 3.0], dim=2)

    torch.manual_seed(37)
    layers = []
    for i in range(SWIPE_DEPTH):
        layers.extend([
            nn.Conv1d(SWIPE_WIDTH if i else features_dim, SWIPE_WIDTH, 3, padding=1, bias=False),
            nn.BatchNorm1d(SWIPE_WIDTH),
            nn.ReLU(),
        ])
    layers.append(nn.Conv1d(SWIPE_WIDTH, symbols_dim, 1))
    model = nn.Sequential(*layers).to(device)
    with torch.no_grad():
        model[-1].bias[0] = 1.0  # CTC blank prior

    batch_size = 512
    batches = len(paths) // batch_size
    optimizer = torch.optim.AdamW(model.parameters(), lr=0.003)
    schedule = torch.optim.lr_scheduler.OneCycleLR(
        optimizer, max_lr=0.003, epochs=epochs, steps_per_epoch=batches, pct_start=0.08
    )
    lengths = (targets > 0).sum(dim=1)

    for epoch in range(1, epochs + 1):
        total_loss = 0.0
        for idxs in torch.randperm(len(paths))[: batches * batch_size].split(batch_size):
            x = make_features(paths[idxs], split_flags[idxs]).transpose(1, 2).contiguous()
            logits = model(x.to(device)).cpu().transpose(1, 2)
            loss = nn.functional.ctc_loss(
                logits.log_softmax(2).transpose(0, 1),
                targets[idxs],
                torch.full((batch_size,), SWIPE_STEPS, dtype=torch.long),
                lengths[idxs],
            )
            optimizer.zero_grad(set_to_none=True)
            loss.backward()
            optimizer.step()
            schedule.step()
            total_loss += loss.item()
        if epoch in (1, epochs // 2, epochs):
            print(f"    [{lang} swipe] epoch {epoch}/{epochs} loss={total_loss / batches:.4f}", flush=True)

    model = model.cpu().eval()

    # Export MKS2 format: header + key centers + fused Conv1d layers.
    with output_path.open("wb") as out:
        out.write(struct.pack("<4s4H", b"MKS2", SWIPE_WIDTH, SWIPE_DEPTH, key_count, cols))
        np.asarray(centers_list, dtype="<f4").tofile(out)
        for i in range(0, len(model), 3):
            conv = model[i] if i == len(model) - 1 else fuse_conv_bn_eval(model[i], model[i + 1])
            conv.weight.detach().cpu().permute(2, 1, 0).numpy().astype("<f4").tofile(out)
            conv.bias.detach().cpu().numpy().astype("<f4").tofile(out)

    size = output_path.stat().st_size
    print(
        f"  {lang} swipe: {len(paths):,} strokes ({key_count} keys, {cols} cols) -> {output_path.name} "
        f"({size:,} bytes, {time.time() - t0:.1f}s)",
        flush=True,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--splits-dir", type=Path, required=True)
    parser.add_argument("--langs", nargs="*", default=LANGS)
    parser.add_argument("--device", choices=["cpu", "mps"], default="mps")
    parser.add_argument("--only", choices=["all", "predictor", "swipe"], default="all")
    parser.add_argument("--predictor-epochs", type=int, default=12)
    parser.add_argument("--swipe-epochs", type=int, default=10)
    args = parser.parse_args()

    repo = Path(__file__).resolve().parents[1]
    torch.set_num_threads(6)

    for lang in args.langs:
        print(f"=== Training {lang} ({args.only}) ===", flush=True)
        vocab_path = repo / "Keyboard" / f"Words_{lang}.txt"
        train_path = args.splits_dir / lang / "train.txt"
        if args.only in ("all", "predictor"):
            train_predictor(
                lang, vocab_path, train_path,
                repo / "Keyboard" / f"Predictor_{lang}.bin",
                device=args.device, epochs=args.predictor_epochs,
            )
        if args.only in ("all", "swipe"):
            train_swipe_model(
                lang, vocab_path, train_path,
                repo / "Keyboard" / f"SwipeModel_{lang}.bin",
                device=args.device, epochs=args.swipe_epochs,
            )


if __name__ == "__main__":
    main()
