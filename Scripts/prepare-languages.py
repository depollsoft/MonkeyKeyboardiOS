#!/usr/bin/env python3
"""Prepare vocabularies, localized emoji overlays, and train/dev/test corpora for 9 languages.

Sources (all open-licensed; see Keyboard/Words.md and DataCreditsView.swift):
- FrequencyWords 2018 (CC BY-SA 4.0, OpenSubtitles 2018)
- Tatoeba sentences (CC BY 2.0 FR)
- Wikimedia Wikipedia 20231101 (CC BY-SA 4.0)
- Unicode CLDR emoji annotations (Unicode License v3)
"""

from __future__ import annotations

import argparse
import bz2
import hashlib
import json
import re
import unicodedata
from collections import Counter
from pathlib import Path

LANGS = [
    "es", "fr", "de", "pt", "it", "ru", "ar", "tr", "id",
    "vi", "nl", "pl", "fa", "uk", "sv", "he", "el", "cs", "ro",
]

# Valid word regexes per language (preserving diacritics, apostrophes for fr/it/uk, Cyrillic, Arabic/Persian, Hebrew, Greek).
WORD_PATTERNS = {
    "es": re.compile(r"^[a-záéíóúüñ]{2,24}$"),
    "fr": re.compile(r"^[a-zàâäéèêëîïôöùûüÿçœæ']{2,24}$"),
    "de": re.compile(r"^[a-zäöüß]{2,26}$"),
    "pt": re.compile(r"^[a-záàâãéêíóôõúüç]{2,24}$"),
    "it": re.compile(r"^[a-zàáèéìíîòóùú']{2,24}$"),
    "ru": re.compile(r"^[а-яё]{2,26}$"),
    "ar": re.compile(r"^[\u0621-\u063A\u0641-\u064A]{2,24}$"),
    "tr": re.compile(r"^[a-zçğıöşüâîû]{2,26}$"),
    "id": re.compile(r"^[a-z]{2,24}$"),
    "vi": re.compile(r"^[a-zàáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđ]{2,24}$"),
    "nl": re.compile(r"^[a-zàáâäèéêëìíîïòóôöùúûüçñ]{2,26}$"),
    "pl": re.compile(r"^[a-ząćęłńóśźż]{2,26}$"),
    "fa": re.compile(r"^[\u0621-\u063A\u0641-\u0648\u067E\u0686\u0698\u06A9\u06AF\u06CC]{2,24}$"),
    "uk": re.compile(r"^[а-щьюяєіїґ']{2,26}$"),
    "sv": re.compile(r"^[a-zåäöéàü]{2,26}$"),
    "he": re.compile(r"^[\u05D0-\u05EA]{2,24}$"),
    "el": re.compile(r"^[α-ωάέήίόύώϊϋΐΰς]{2,26}$"),
    "cs": re.compile(r"^[a-záčďéěíňóřšťúůýž]{2,26}$"),
    "ro": re.compile(r"^[a-zăâîșț]{2,26}$"),
}

# Allowed everyday words (including valid 1-letter function words and core accented/script forms).
EXTRA_COMMON = {
    "es": "y o a e u el la lo le un de en es no sí se te me mi tu su ya ha al del los las uno una qué por con sin más muy bien aquí allá día año niño niña mañana también después teléfono música película español España".split(),
    "fr": "à y a l' d' c'est j'ai n'est s'est qu'il qu'elle d'un d'une l'on s'il aujourd'hui peut-être ça déjà très après être été français garçon voilà même bientôt plutôt idée année journée soirée".split(),
    "de": "der die das den dem des ein eine einen einem einer ich du er sie es wir ihr und oder aber nicht auch noch schon schön für über können müssen möchte natürlich Glück Straße heißt weiß zurück später Grüße Haus Zeit Tag Jahr Welt Mensch Frau Mann Kind Arbeit Stadt Land Buch Geld Wasser Freund Freunde Morgen Abend Nacht Schule Auto Zimmer Kaffee Essen".split(),
    "pt": "e o a é à ou em de do da no na um uma eu tu ele ela nós você vocês não sim já só até com por para mas muito mais bem também então estão são irmão coração informação atenção situação alguém ninguém porém fácil difícil rápido último número sábado manhã português Brasil".split(),
    "it": "e è a o i il lo la le un una di da in su per con tra fra non sì più così già può ciò però città università verità libertà felicità caffè lunedì martedì mercoledì giovedì venerdì poiché finché c'è l'ho un'altra anch'io dell'anno all'ora".split(),
    "ru": "и в я с к у о а но да не на по за из от до он мы вы ты же бы ли ещё всё её привет спасибо хорошо сейчас пожалуйста время человек жизнь работа город день ночь утро вечер дом друг друзья".split(),
    "ar": "و في من على إلى عن مع لا ما هو هي هم أنا أنت أنتم نحن هذا هذه ذلك تلك كان كانت يكون قال قالت إن أن أو ثم لكن حتى إذا لو لم لن قد هل كيف أين متى لماذا نعم شكراً أهلاً مرحباً جداً أيضاً صباح مساء الخير السلام عليكم".split(),
    "tr": "ve bu bir de da ne ki o şu ben sen biz siz onlar için ama veya ile çok daha en yok var değil evet hayır şimdi bugün yarın teşekkür teşekkürler güzel merhaba günaydın Türkiye Türkçe nasıl nasılsın görüşürüz özür büyük küçük çünkü başka söyle öğrenmek".split(),
    "id": "di ke yang dan ini itu aku saya kamu anda dia kita kami mereka tidak bukan ada bisa akan sudah belum untuk dengan dari pada oleh karena tapi tetapi atau juga sangat lebih sekali terima kasih selamat pagi siang sore malam apa siapa kapan dimana bagaimana mengapa".split(),
    "vi": "ở ý à tôi không là anh có của đi đã đó sẽ chúng gì một được và cô làm phải rồi bạn em người này rất nhiều về nhà ngày năm nước tiếng Việt Nam xin chào cảm ơn tạm biệt hôm nay mai sáng tối ngủ ăn uống yêu thương".split(),
    "nl": "u ik je jij hij zij wij jullie ze het de een en of maar niet ook nog wel van in op aan met voor naar uit door over bij om te dat dit die deze wat wie waar wanneer waarom hoe goed morgen avond nacht hallo bedankt alstublieft alsjeblieft sorry Nederland Nederlands één ideeën café".split(),
    "pl": "w z i a o u nie to się na że do jest co jak ale za po od dla czy tak już bardzo może być mam masz ma mamy mają proszę dziękuję przepraszam cześć dzień dobry wieczór noc dzisiaj jutro wczoraj człowiek życie praca dom czas Polska polski".split(),
    "fa": "و به از در که با برای این آن من تو او ما شما آنها است هست بود شد می نه بله آره سلام ممنون مرسی خداحافظ صبح بخیر شب خوبی چطوری خیلی زیاد کم خوب بد بزرگ کوچک خانه کار روز سال ایران فارسی آقا خانم".split(),
    "uk": "і й в у з на до не що це як але за по від для та чи так ні він вона вони ми ви ти я є був була були буде дуже добре привіт дякую будь ласка вибачте добрий день ранок вечір сьогодні завтра вчора п'ять м'ясо сім'я з'їсти об'єкт Україна українська".split(),
    "sv": "i å ö en ett och att det som på är av för med till den har inte om så men vi jag du han hon de man kan ska vill skulle hade varit mycket bra hej tack förlåt god morgon kväll natt idag imorgon igår Sverige svenska hus dag år tid vän".split(),
    "he": "לא את אני זה אתה מה הוא על לי של כן לך אבל יש שלי כל בסדר עם היא שלך אנחנו אתם הם טוב בוקר ערב לילה שלום תודה בבקשה סליחה היום מחר אתמול בית זמן יום שנה עבודה חבר חברים ישראל עברית".split(),
    "el": "ο η το οι τα να δεν είναι θα και μου με για την τον που από στο στη στον στην ένα μια σε ότι πως γιατί πώς πού πότε ναι όχι καλά ευχαριστώ παρακαλώ συγγνώμη καλημέρα καλησπέρα καληνύχτα γεια σήμερα αύριο χθες σπίτι μέρα χρόνος Ελλάδα ελληνικά".split(),
    "cs": "v z s k i a o u je se na to že co jak ale za po od pro do ne ano tak už jen být mám má máme můžete prosím děkuji promiň ahoj dobrý den ráno večer noc dnes zítra včera člověk život práce dům čas Česko český čeština".split(),
    "ro": "o a e i și în de la cu pe că nu să ce ca dar mai sau din pentru un una este sunt am ai are avem au fost fie foarte bine salut bună ziua dimineața seara noapte mulțumesc te rog scuze azi mâine ieri casă timp zi an România română".split(),
}

# Basic profanity/junk exclusion list per language so completions stay clean.
EXCLUDED = {
    "es": {"puta", "putas", "puto", "putos", "mierda", "joder", "coño", "cabrón", "cabron", "gilipollas", "pendejo", "chingar", "verga"},
    "fr": {"merde", "putain", "connard", "salope", "enculé", "encule", "bordel", "foutre", "bite", "chatte"},
    "de": {"scheiße", "scheisse", "arschloch", "ficken", "fotze", "hurensohn", "wichser"},
    "pt": {"porra", "caralho", "merda", "puta", "foda", "foder", "buceta", "cuzao", "cuzão", "viado"},
    "it": {"cazzo", "merda", "stronzo", "vaffanculo", "puttana", "troia", "coglione", "minchia"},
    "ru": {"блядь", "блять", "сука", "хуй", "пизда", "ебать", "мудак", "пиздец", "нахер", "нахуй"},
    "ar": {"كس", "طيز", "زب", "شرموطة", "منيك"},
    "tr": {"siktir", "amına", "orospu", "piç", "yarrak", "göt", "sik"},
    "id": {"anjing", "bangsat", "kontol", "memek", "ngentot", "bajingan", "brengsek"},
    "vi": {"địt", "đụ", "lồn", "cặc", "buồi", "đéo", "vãi", "the", "and", "that", "with", "for", "from", "this", "about", "you", "your", "luck", "academic", "academy", "abyssinia", "aaron", "abraham", "beng"},
    "nl": {"kut", "lul", "kanker", "tering", "tyfus", "hoer", "neuken", "klootzak"},
    "pl": {"kurwa", "chuj", "pizda", "jebać", "pierdolić", "skurwysyn", "dupa", "gowno", "gówno", "and", "joe", "grace", "the"},
    "fa": {"کیر", "کس", "کون", "جنده", "کونی", "گاییدن"},
    "uk": {"блядь", "блять", "сука", "хуй", "пізда", "їбати", "пиздець", "мудак"},
    "sv": {"fan", "jävla", "fitta", "kuk", "hora", "knulla", "helvete", "skit"},
    "he": {"זין", "כוס", "זונה", "מניאק", "חרא", "שרמוטה"},
    "el": {"μαλάκας", "μαλάκα", "γαμώ", "πουτάνα", "μουνί", "πούτσα", "σκατά"},
    "cs": {"kurva", "píča", "kokot", "čůrák", "mrdat", "hovno", "sráč", "zkurvený", "get", "joy", "sci", "the", "and"},
    "ro": {"pulă", "pula", "pizdă", "pizda", "muie", "fut", "fute", "căcat", "cacat", "curvă", "the", "and", "ant", "xii", "point", "poirot"},
}

ARABIC_DIACRITICS = re.compile(r"[\u064B-\u065F\u0670\u0640]")
HEBREW_NIQQUD = re.compile(r"[\u0591-\u05C7]")


def clean_arabic(text: str) -> str:
    return ARABIC_DIACRITICS.sub("", text)


def clean_persian(text: str) -> str:
    text = ARABIC_DIACRITICS.sub("", text)
    text = (
        text.replace("\u064A", "\u06CC")  # Arabic yeh -> Persian yeh
        .replace("\u0649", "\u06CC")      # Alef maksura -> Persian yeh
        .replace("\u0643", "\u06A9")      # Arabic kaf -> Persian kaf
        .replace("\u06C0", "\u0647")      # Heh with yeh above -> heh
        .replace("\u200C", " ")           # ZWNJ -> word boundary space
    )
    return text


def clean_hebrew(text: str) -> str:
    return HEBREW_NIQQUD.sub("", text)


def clean_romanian(text: str) -> str:
    return (
        text.replace("ş", "ș")
        .replace("Ş", "Ș")
        .replace("ţ", "ț")
        .replace("Ţ", "Ț")
    )


def clean_text(lang: str, text: str) -> str:
    text = unicodedata.normalize("NFC", text)
    if lang == "ar":
        return clean_arabic(text)
    if lang == "fa":
        return clean_persian(text)
    if lang == "he":
        return clean_hebrew(text)
    if lang == "ro":
        return clean_romanian(text)
    return text


def tr_lower(s: str) -> str:
    return s.replace("I", "ı").replace("İ", "i").lower()


def lower_for(lang: str, s: str) -> str:
    return tr_lower(s) if lang == "tr" else s.lower()


def extract_tatoeba(path: Path, lang: str) -> list[str]:
    sentences = []
    with bz2.open(path, "rt", encoding="utf-8", errors="ignore") as f:
        for line in f:
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 3:
                continue
            text = clean_text(lang, parts[2].strip())
            if 8 <= len(text) <= 220:
                sentences.append(text)
    return sentences


def extract_wiki_sentences(parquet_path: Path, lang: str, max_sentences: int) -> list[str]:
    if not parquet_path.exists() or max_sentences <= 0:
        return []
    import pyarrow.parquet as pq

    table = pq.read_table(parquet_path, columns=["text"])
    sentences = []
    splitter = re.compile(r"(?<=[.!?؟;])\s+|\n+") if lang == "el" else re.compile(r"(?<=[.!?؟])\s+|\n+")
    for raw in table["text"].to_pylist():
        if not raw:
            continue
        for seg in splitter.split(raw):
            seg = clean_text(lang, seg.strip())
            if 15 <= len(seg) <= 200 and not seg.startswith(("==", "|", "*", "{", "http")):
                sentences.append(seg)
                if len(sentences) >= max_sentences:
                    return sentences
    return sentences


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
        return re.findall(r"[А-ЩЬЮЯЄІЇҐа-щьюяєіїґ]+(?:['’][А-ЩЬЮЯЄІЇҐа-щьюяєіїґ]+)?", text)
    if lang in ("fr", "it"):
        return re.findall(r"[A-Za-zÀ-ÖØ-öø-ÿœæŒÆ]+(?:['’][A-Za-zÀ-ÖØ-öø-ÿœæŒÆ]+)?", text)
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


def split_sentences(sentences: list[str], dev_target: int = 3000, test_target: int = 3000):
    """Deterministic hash split with zero overlap between train, dev, and test."""
    seen = set()
    unique = []
    for s in sentences:
        if s not in seen:
            seen.add(s)
            unique.append(s)

    train, dev, test = [], [], []
    # Assign ~4% dev, ~4% test (capped so large languages stay fast to eval and small ones keep enough train).
    total = len(unique)
    dev_mod = max(12, min(100, int(total / max(1, dev_target))))
    test_mod = dev_mod
    for s in unique:
        h = int(hashlib.blake2b(s.encode("utf-8"), digest_size=4).hexdigest(), 16)
        bucket = h % (dev_mod * 2)
        if bucket == 0 and len(dev) < dev_target:
            dev.append(s)
        elif bucket == 1 and len(test) < test_target:
            test.append(s)
        else:
            train.append(s)
    return train, dev, test


def build_german_casing(sentences: list[str]) -> dict[str, str]:
    """Measure non-sentence-initial capitalization ratio from real German prose/sentences.
    Words capitalized >75% of the time mid-sentence are German nouns (or proper nouns)."""
    upper_counts: Counter[str] = Counter()
    lower_counts: Counter[str] = Counter()
    for sent in sentences:
        toks = tokenize("de", sent)
        # Skip index 0 (sentence-initial capitalization).
        for tok in toks[1:]:
            low = tok.lower()
            if tok[0].isupper() and tok[1:].islower():
                upper_counts[low] += 1
            elif tok.islower():
                lower_counts[low] += 1
    canonical = {}
    for low, u in upper_counts.items():
        l = lower_counts.get(low, 0)
        if u >= 4 and u / (u + l) >= 0.72:
            canonical[low] = low[0].upper() + low[1:]
    return canonical


def build_vocabulary(
    lang: str,
    freq_path: Path,
    train_sentences: list[str],
    output_path: Path,
    max_words: int = 36_000,
) -> list[str]:
    pat = WORD_PATTERNS[lang]
    excluded = EXCLUDED[lang]

    # Count words from train corpus too (captures elisions like c'est/j'ai, Arabic hamza, Russian ё, German nouns).
    corpus_counts: Counter[str] = Counter()
    for sent in train_sentences:
        for tok in tokenize(lang, sent):
            tok = tok.replace("’", "'").strip("'")
            low = lower_for(lang, tok)
            if pat.fullmatch(low):
                corpus_counts[low] += 1

    german_case = build_german_casing(train_sentences) if lang == "de" else {}

    extra_single_letters = {
        lower_for(lang, clean_text(lang, w))
        for w in EXTRA_COMMON[lang]
        if len(clean_text(lang, w)) == 1 and clean_text(lang, w).isalpha()
    }

    words: dict[str, int] = {}
    for line in freq_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        parts = line.rsplit(" ", 1)
        if len(parts) != 2:
            continue
        raw_word, count_str = parts
        try:
            count = int(count_str)
        except ValueError:
            continue
        w = clean_text(lang, raw_word)
        w = w.replace("’", "'").strip("'")
        low = lower_for(lang, w)
        if not pat.fullmatch(low) and low not in extra_single_letters:
            continue
        if len(set(low)) < 2 and len(low) > 1:
            continue
        if re.search(r"(.)\1\1", low):
            continue
        if low in excluded:
            continue
        # Filter 2-letter garbage that doesn't appear in real prose.
        if len(low) == 2 and corpus_counts.get(low, 0) < 3 and low not in EXTRA_COMMON[lang]:
            continue
        words[low] = max(words.get(low, 0), count)

    # Blend corpus words (especially contractions/elisions/hamza forms and conversational Persian absent from subtitles).
    max_freq = max(words.values()) if words else 100_000
    max_corpus = max(corpus_counts.values()) if corpus_counts else 1
    blend_ratio = 0.65 if lang == "fa" else 0.35
    scale = (max_freq * blend_ratio) / max(1, max_corpus)
    for low, c in corpus_counts.items():
        if low in excluded or (not pat.fullmatch(low) and low not in extra_single_letters):
            continue
        if len(low) == 2 and c < 5:
            continue
        if c >= 3:
            words[low] = max(words.get(low, 0), int(c * scale))

    # Ensure core everyday words / contractions / 1-letter function words / proper nouns are present with solid rank.
    for w in EXTRA_COMMON[lang]:
        low = lower_for(lang, clean_text(lang, w))
        if low in excluded:
            continue
        if pat.fullmatch(low) or (len(low) == 1 and low.isalpha()):
            words[low] = max(words.get(low, 0), 8_000)

    # Sort by frequency and apply canonical display forms (German nouns, proper nouns).
    canonical_overrides = {}
    if lang == "de":
        canonical_overrides.update(german_case)
    for w in EXTRA_COMMON[lang]:
        if any(c.isupper() for c in w):
            canonical_overrides[lower_for(lang, w)] = w

    ordered = sorted(words.keys(), key=lambda w: (-words[w], w))[:max_words]
    display_lines = [canonical_overrides.get(w, w) for w in ordered]
    output_path.write_text("\n".join(display_lines) + "\n", encoding="utf-8")
    return display_lines


def build_emoji_overlay(lang: str, cldr_path: Path, base_emoji_path: Path, output_path: Path) -> int:
    """Create a compact TSV overlay (glyph \\t localized_name \\t localized_keywords) using CLDR."""
    raw = json.loads(cldr_path.read_text(encoding="utf-8"))
    annotations = raw.get("annotations", {}).get("annotations", {})

    # Collect supported primary glyphs from Keyboard/Emoji.txt so overlay stays exact & compact.
    glyphs = []
    for line in base_emoji_path.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        fields = line.split("\t")
        if len(fields) != 4:
            continue
        first_glyph = fields[3].split(" ")[0]
        if first_glyph.startswith(("16:", "17:")):
            first_glyph = first_glyph[3:]
        glyphs.append(first_glyph)

    lines = [f"# CLDR emoji search overlay for {lang} (Unicode License v3)"]
    count = 0
    for glyph in glyphs:
        key = glyph.replace("\ufe0f", "")
        entry = annotations.get(key) or annotations.get(glyph)
        if not entry:
            continue
        tts = " ".join(entry.get("tts", []))
        tags = entry.get("default", [])
        keywords = " ".join(t for t in tags if t.lower() != tts.lower())
        if tts or keywords:
            lines.append(f"{glyph}\t{tts}\t{keywords}")
            count += 1
    output_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--raw-dir", type=Path, required=True)
    parser.add_argument("--splits-dir", type=Path, required=True)
    parser.add_argument("--langs", nargs="*", default=LANGS)
    args = parser.parse_args()

    repo = Path(__file__).resolve().parents[1]
    base_emoji = repo / "Keyboard" / "Emoji.txt"

    for lang in args.langs:
        print(f"=== Preparing {lang} ===", flush=True)
        tatoeba_sents = extract_tatoeba(args.raw_dir / "tatoeba" / f"{lang}.tsv.bz2", lang)
        # Supplement smaller Tatoeba sets (and German for noun capitalization!) with Wikipedia sentences.
        wiki_target = {
            "ar": 180_000,
            "id": 180_000,
            "pt": 80_000,
            "tr": 80_000,
            "de": 120_000,
            "vi": 65_000,
            "fa": 55_000,
            "el": 70_000,
            "ro": 70_000,
            "sv": 80_000,
            "cs": 100_000,
            "pl": 100_000,
            "uk": 100_000,
            "nl": 100_000,
            "he": 100_000,
        }.get(lang, 0)
        wiki_sents = extract_wiki_sentences(args.raw_dir / "wiki" / f"{lang}_0.parquet", lang, wiki_target)

        # Keep dev/test strictly from conversational Tatoeba (deterministic hash split).
        t_train, t_dev, t_test = split_sentences(
            tatoeba_sents,
            dev_target=min(2500, max(500, len(tatoeba_sents) // 10)),
            test_target=min(2500, max(500, len(tatoeba_sents) // 10)),
        )
        # Filter Wikipedia supplements against held-out dev/test sets so evaluation sentences never leak into train.
        held_out = {lower_for(lang, s.strip()) for s in t_dev + t_test}
        wiki_filtered = [s for s in wiki_sents if lower_for(lang, s.strip()) not in held_out]
        # Upsample conversational Tatoeba when Wikipedia is larger so everyday phrases
        # are not drowned out by encyclopedic prose.
        conv_reps = 3 if lang in ("fa", "vi") else (2 if lang in ("el", "ro", "sv") else 1)
        all_train = (t_train * conv_reps) + wiki_filtered

        lang_split = args.splits_dir / lang
        lang_split.mkdir(parents=True, exist_ok=True)
        (lang_split / "train.txt").write_text("\n".join(all_train) + "\n", encoding="utf-8")
        (lang_split / "dev.txt").write_text("\n".join(t_dev) + "\n", encoding="utf-8")
        (lang_split / "test.txt").write_text("\n".join(t_test) + "\n", encoding="utf-8")

        vocab_path = repo / "Keyboard" / f"Words_{lang}.txt"
        vocab = build_vocabulary(lang, args.raw_dir / "freq" / f"{lang}_50k.txt", all_train, vocab_path)

        emoji_path = repo / "Keyboard" / f"Emoji_{lang}.txt"
        emoji_count = build_emoji_overlay(lang, args.raw_dir / "cldr" / f"{lang}.json", base_emoji, emoji_path)

        print(
            f"  {lang}: tatoeba={len(tatoeba_sents):,} wiki={len(wiki_sents):,} "
            f"train={len(all_train):,} dev={len(t_dev):,} test={len(t_test):,} "
            f"vocab={len(vocab):,} emoji={emoji_count:,}",
            flush=True,
        )


if __name__ == "__main__":
    main()
