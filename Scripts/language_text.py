"""Text normalization shared by the vocabulary, context and neural model generators."""

import re
import unicodedata

ARABIC_DIACRITICS = re.compile(r"[\u064B-\u065F\u0670\u0640]")

# The Hebrew marks block also contains four punctuation characters. Only
# combining marks disappear. The others separate words or terminate a verse.
HEBREW_TRANSLATION = {
    code: None for code in range(0x0591, 0x05C8) if unicodedata.category(chr(code)) == "Mn"
}
HEBREW_TRANSLATION.update({
    0x05BE: " ",  # maqaf
    0x05C0: " ",  # paseq
    0x05C3: ".",  # sof pasuq
    0x05C6: " ",  # nun hafukha
})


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
        return text.translate(HEBREW_TRANSLATION)
    if lang == "ro":
        return text.replace("ş", "ș").replace("Ş", "Ș").replace("ţ", "ț").replace("Ţ", "Ț")
    return text


def lower_for(lang: str, s: str) -> str:
    if lang == "tr":
        return s.replace("I", "ı").replace("İ", "i").lower()
    return s.lower()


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
