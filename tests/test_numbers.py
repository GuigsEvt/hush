from hush_backend.numbers import guess_language, to_digits


def test_french_numbers_become_digits_small_ones_stay_words():
    assert to_digits("il me faut soixante-quatre gigas et deux écrans", "fr") == "il me faut 64 gigas et deux écrans"
    assert to_digits("un client à quatorze heures trente", "fr") == "un client à 14 heures 30"


def test_french_percent():
    assert to_digits("quatre-vingt-dix-neuf pour cent du temps", "fr") == "99 % du temps"


def test_digits_already_written_are_kept():
    assert to_digits("60 x 32 égale 240, en 1952", "fr") == "60 x 32 égale 240, en 1952"


def test_language_guessed_when_unknown():
    assert guess_language("je pense que la réunion est demain") == "fr"
    assert guess_language("I think the meeting is tomorrow") == "en"
    assert guess_language("en mille neuf cent vingt-deux, plus de dix millions de morts") == "fr"
    assert to_digits("soixante x trente-deux égale deux cent quarante", None) == "60 x 32 égale 240"
    assert to_digits("I need sixty four gigabytes", None) == "I need 64 gigabytes"


def test_unsupported_language_is_left_alone():
    assert to_digits("東京は二十三区です", None) == "東京は二十三区です"


def test_millions_and_billions_stay_words():
    assert to_digits("en mille neuf cent vingt-deux, plus de dix millions de morts", "fr") \
        == "en 1922, plus de 10 millions de morts"
    assert to_digits("deux milliards et les millimètres", "fr") == "deux milliards et les millimètres"
