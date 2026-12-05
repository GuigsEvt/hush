from hush_backend.hotkey import HotkeyMachine, IDLE, LOCKED


def m():
    return HotkeyMachine(tap_max=0.25, double_tap_window=0.3, double_tap_lock=True)


def test_hold_records_until_release():
    k = m()
    assert k.key_down(0.0) == ["start"]
    assert k.key_down(0.5) == []  # key repeat
    assert k.key_up(1.2) == ["stop"]
    assert k.state == IDLE


def test_isolated_short_tap_is_discarded_after_window():
    k = m()
    assert k.key_down(0.0) == ["start"]
    assert k.key_up(0.1) == []
    assert k.timeout(0.3) == []          # still inside the window
    assert k.timeout(0.45) == ["discard"]
    assert k.state == IDLE


def test_double_tap_locks_then_single_press_stops():
    k = m()
    k.key_down(0.0)
    k.key_up(0.1)
    assert k.key_down(0.3) == ["lock"]
    assert k.key_up(0.4) == []           # release of the locking press
    assert k.state == LOCKED
    assert k.timeout(5.0) == []
    assert k.key_down(8.0) == ["stop"]
    assert k.key_up(8.1) == []
    assert k.state == IDLE


def test_second_tap_too_late_starts_new_recording():
    k = m()
    k.key_down(0.0)
    k.key_up(0.1)
    assert k.key_down(0.6) == ["discard", "start"]
    assert k.key_up(1.5) == ["stop"]


def test_escape_cancels_hold_pending_and_locked():
    for setup in ([("d", 0.0)], [("d", 0.0), ("u", 0.1)], [("d", 0.0), ("u", 0.1), ("d", 0.2)]):
        k = m()
        for kind, t in setup:
            k.key_down(t) if kind == "d" else k.key_up(t)
        assert k.escape() == ["cancel"]
        assert k.state == IDLE
    assert m().escape() == []


def test_short_tap_without_double_tap_lock_discards_immediately():
    k = HotkeyMachine(double_tap_lock=False)
    k.key_down(0.0)
    assert k.key_up(0.1) == ["discard"]
    assert k.deadline is None
