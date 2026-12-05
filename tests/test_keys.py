from hush_backend.keys import FLAGS_CHANGED, KEY_DOWN, KEY_UP, hotkey_state, tap_supports

RIGHT_OPTION, LEFT_OPTION = 0x80040, 0x80020  # alternate-key mask + device bit


def test_offered_keys_use_the_tap():
    for key in ("fn", "alt_r", "ctrl_r", "cmd_r", "shift_r", "f5", "f6"):
        assert tap_supports(key)
    assert not tap_supports("space")


def test_right_option_is_told_apart_from_left():
    assert hotkey_state("alt_r", FLAGS_CHANGED, 61, RIGHT_OPTION, False) is True
    assert hotkey_state("alt_r", FLAGS_CHANGED, 58, LEFT_OPTION, False) is False
    assert hotkey_state("alt_r", FLAGS_CHANGED, 61, 0x100, False) is False
    assert hotkey_state("alt_r", KEY_DOWN, 0, RIGHT_OPTION, False) is None  # typing while held


def test_fn_flag():
    assert hotkey_state("fn", FLAGS_CHANGED, 63, 0x800000, False) is True
    assert hotkey_state("fn", FLAGS_CHANGED, 63, 0, False) is False


def test_function_key_ignores_repeats_and_other_keys():
    assert hotkey_state("f5", KEY_DOWN, 96, 0, False) is True
    assert hotkey_state("f5", KEY_DOWN, 96, 0, True) is None
    assert hotkey_state("f5", KEY_UP, 96, 0, False) is False
    assert hotkey_state("f5", KEY_DOWN, 97, 0, False) is None
    assert hotkey_state("f5", FLAGS_CHANGED, 0, 0x800000, False) is None
