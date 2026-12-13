"""Spoken numbers to digits after transcription: "mille neuf cent cinquante-deux" -> "1952".

Parakeet writes numbers in words; Cohere and Whisper mostly write digits already, which this leaves as they are.
Small numbers (up to three) stay in words, as in normal prose: "deux écrans", "un client".
"""

import re

from text_to_num import alpha2digit

# Frequent words of each language text2num handles, to pick one when the model does not say which.
# French comes first: it wins ties ("de" is also Spanish, Portuguese and Dutch).
COMMON = {
    "fr": "le la les de des du au aux en et est je que un une pour pas on il y vous nous ça dans avec ce qui sur plus mais",
    "en": "the and is to of i you it that in for with we this are not",
    "es": "el los las y es que de un una para por con no se lo",
    "it": "il gli le e è che di un una per con non si lo questo",
    "pt": "o os as e é que de um uma para com não se do da",
    "de": "der die das und ist ich nicht ein eine zu mit es sie wir",
    "nl": "de het een en is ik niet van te dat met op zijn",
    "da": "og det er jeg ikke en at til på med som har",
}
# Number words too, for sentences made of numbers only ("soixante x trente-deux égale deux cent quarante").
NUMBER_WORDS = {
    "fr": "deux trois quatre cinq sept huit neuf dix douze quinze vingt trente quarante cinquante soixante cent mille",
    "en": "two three four five seven eight nine ten twelve fifteen twenty thirty forty fifty sixty hundred thousand",
    "es": "dos tres cuatro cinco siete ocho nueve diez veinte treinta cuarenta cincuenta sesenta cien mil",
    "it": "due tre quattro cinque sette otto nove dieci venti trenta quaranta cinquanta sessanta cento mille",
    "pt": "dois três quatro cinco sete oito nove dez vinte trinta quarenta cinquenta sessenta cem mil",
    "de": "zwei drei vier fünf sieben acht neun zehn zwanzig dreißig vierzig fünfzig sechzig hundert tausend",
    "nl": "twee drie vier vijf zeven acht negen tien twintig dertig veertig vijftig zestig honderd duizend",
    "da": "to tre fire fem syv otte ni ti tyve tredive fyrre halvtreds tres hundrede tusind",
}
COMMON = {lang: set(words.split()) | set(NUMBER_WORDS[lang].split()) for lang, words in COMMON.items()}

# text2num reads "vingt pour cent" as "20 pour 100".
PERCENT = re.compile(r"(\d) pour 100\b")
# Kept in words, only the number before them is converted: "10 millions", not "10000000".
SCALES = re.compile(r"\b(millions?|milliards?|billions?|millón|millones|mil millones|milione|milioni|miliardo|miliardi"
                    r"|milhão|milhões|bilhão|bilhões|millionen|milliarden|miljoen|miljard|millioner|milliarder)\b",
                    re.IGNORECASE)


def guess_language(text: str) -> str | None:
    words = re.findall(r"\w+", text.lower())
    scores = {lang: sum(w in common for w in words) for lang, common in COMMON.items()}
    lang = max(scores, key=scores.get)
    return lang if scores[lang] else None


def to_digits(text: str, language: str | None) -> str:
    """language: the language spoken if known (a code like "fr"), otherwise guessed from the text."""
    lang = language if language in COMMON else guess_language(text)
    if lang is None:
        return text
    # The split keeps the scale words (odd items) and converts the text between them.
    parts = SCALES.split(text)
    text = "".join(p if i % 2 else alpha2digit(p, lang) for i, p in enumerate(parts))
    return PERCENT.sub(r"\1 %", text) if lang == "fr" else text
