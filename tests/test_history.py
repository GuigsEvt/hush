from datetime import datetime, timedelta

from hush_backend.history import DISMISSED, EMPTY, OK, History


def ts(d: datetime) -> float:
    return d.timestamp()


def make(tmp_path):
    return History(tmp_path / "h.sqlite", tmp_path / "audio")


def test_list_hides_empty_and_pages(tmp_path):
    h = make(tmp_path)
    base = datetime(2026, 12, 4, 10)
    for i in range(5):
        h.add(f"note {i}", 2.0, "parakeet-v3", "auto", OK, created_at=ts(base + timedelta(minutes=i)))
    h.add("", 1.0, "parakeet-v3", "auto", EMPTY, created_at=ts(base + timedelta(minutes=10)))
    h.add("", 1.0, "parakeet-v3", "auto", DISMISSED, created_at=ts(base + timedelta(minutes=11)))
    first = h.list(limit=3)
    assert [d["status"] for d in first] == [DISMISSED, OK, OK]
    assert first[1]["text"] == "note 4"
    rest = h.list(before=first[-1]["created_at"], limit=10)
    assert [d["text"] for d in rest] == ["note 2", "note 1", "note 0"]


def test_search_is_literal(tmp_path):
    h = make(tmp_path)
    h.add("Bonjour le monde", 1, None, None, OK)
    h.add("100% sûr", 1, None, None, OK)
    h.add("autre chose", 1, None, None, OK)
    assert [d["text"] for d in h.list("monde")] == ["Bonjour le monde"]
    assert [d["text"] for d in h.list("%")] == ["100% sûr"]


def test_update_delete_clear(tmp_path):
    h = make(tmp_path)
    d = h.add("", 2.0, None, None, DISMISSED)
    (tmp_path / "audio").mkdir()
    h.audio_path(d["id"]).write_bytes(b"x")
    assert h.get(d["id"])["audio_path"]
    u = h.update_text(d["id"], "un deux trois", "whisper-turbo", "fr", OK)
    assert (u["status"], u["words"]) == (OK, 3)
    h.delete(d["id"])
    assert h.get(d["id"]) is None and not h.audio_path(d["id"]).exists()
    h.add("x", 1, None, None, OK)
    h.clear()
    assert h.list() == []


def test_stats(tmp_path):
    h = make(tmp_path)
    now = datetime(2026, 12, 4, 18)  # Friday
    # Today, yesterday, two days ago: 3-day streak. Last week: not counted this week.
    h.add("one two three four", 30, None, None, OK, created_at=ts(now - timedelta(hours=1)))
    h.add("five six", 30, None, None, OK, created_at=ts(now - timedelta(days=1)))
    h.add("seven", 15, None, None, OK, created_at=ts(now - timedelta(days=2)))
    h.add("eight nine", 15, None, None, OK, created_at=ts(now - timedelta(days=7)))
    h.add("ignored words here", 99, None, None, DISMISSED, created_at=ts(now))
    s = h.stats(now=ts(now))
    assert s["total_words"] == 9
    assert s["words_per_minute"] == 6  # 9 words / 1.5 minutes of audio
    assert s["streak_days"] == 3
    assert s["words_this_week"] == 7
    assert len(s["weeks"]) == 8
    assert s["weeks"][-1] == {"week_start": "2026-11-30", "words": 7}
    assert s["weeks"][-2]["words"] == 2


def test_streak_counts_from_yesterday(tmp_path):
    h = make(tmp_path)
    now = datetime(2026, 12, 4, 9)
    h.add("a", 1, None, None, OK, created_at=ts(now - timedelta(days=1)))
    assert h.stats(now=ts(now))["streak_days"] == 1
    assert h.stats(now=ts(now + timedelta(days=2)))["streak_days"] == 0


def test_purge_audio(tmp_path):
    import os, time
    h = make(tmp_path)
    (tmp_path / "audio").mkdir()
    old, new = tmp_path / "audio" / "old.flac", tmp_path / "audio" / "new.flac"
    old.write_bytes(b"x"); new.write_bytes(b"x")
    os.utime(old, (time.time() - 10 * 86400,) * 2)
    h.purge_audio(None)
    assert old.exists()
    h.purge_audio(7)
    assert not old.exists() and new.exists()
