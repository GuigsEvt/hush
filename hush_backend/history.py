"""Dictation history (SQLite) and statistics."""

import sqlite3
import threading
import time
import uuid
from datetime import date, datetime, timedelta
from pathlib import Path

OK, DISMISSED, EMPTY = "ok", "dismissed", "empty"

SCHEMA = """
CREATE TABLE IF NOT EXISTS dictations (
    id TEXT PRIMARY KEY,
    created_at REAL NOT NULL,
    text TEXT NOT NULL DEFAULT '',
    duration REAL NOT NULL,
    words INTEGER NOT NULL DEFAULT 0,
    model TEXT,
    language TEXT,
    status TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS dictations_created ON dictations(created_at);
"""

COLUMNS = ("id", "created_at", "text", "duration", "words", "model", "language", "status")


def count_words(text: str) -> int:
    return len(text.split())


class History:
    def __init__(self, db_path: Path, audio_dir: Path):
        self.audio_dir = audio_dir
        db_path.parent.mkdir(parents=True, exist_ok=True)
        self._db = sqlite3.connect(str(db_path), check_same_thread=False)
        self._db.executescript(SCHEMA)
        self._lock = threading.Lock()

    def audio_path(self, dictation_id: str) -> Path:
        if not (len(dictation_id) == 32 and all(c in "0123456789abcdef" for c in dictation_id)):
            raise ValueError(f"invalid dictation id: {dictation_id!r}")  # uuid4().hex, used as a file name
        return self.audio_dir / f"{dictation_id}.flac"

    def _row(self, row) -> dict:
        d = dict(zip(COLUMNS, row))
        path = self.audio_path(d["id"])
        d["audio_path"] = str(path) if path.exists() else None
        return d

    def add(self, text: str, duration: float, model: str | None, language: str | None,
            status: str, created_at: float | None = None) -> dict:
        d = {"id": uuid.uuid4().hex, "created_at": created_at or time.time(), "text": text,
             "duration": duration, "words": count_words(text), "model": model,
             "language": language, "status": status}
        with self._lock, self._db:
            self._db.execute(f"INSERT INTO dictations ({','.join(COLUMNS)}) VALUES (?,?,?,?,?,?,?,?)",
                             [d[c] for c in COLUMNS])
        return d

    def get(self, dictation_id: str) -> dict | None:
        with self._lock:
            row = self._db.execute(f"SELECT {','.join(COLUMNS)} FROM dictations WHERE id=?",
                                   (dictation_id,)).fetchone()
        return self._row(row) if row else None

    def update_text(self, dictation_id: str, text: str, model: str | None, language: str | None,
                    status: str) -> dict | None:
        with self._lock, self._db:
            self._db.execute("UPDATE dictations SET text=?, words=?, model=?, language=?, status=? WHERE id=?",
                             (text, count_words(text), model, language, status, dictation_id))
        return self.get(dictation_id)

    def list(self, query: str = "", before: float | None = None, limit: int = 50) -> list[dict]:
        """Newest first, `empty` hidden. Page with `before` = created_at of the last item."""
        sql = f"SELECT {','.join(COLUMNS)} FROM dictations WHERE status != ?"
        args: list = [EMPTY]
        if query:
            sql += " AND text LIKE ? ESCAPE '\\'"
            escaped = query.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
            args.append(f"%{escaped}%")
        if before is not None:
            sql += " AND created_at < ?"
            args.append(before)
        sql += " ORDER BY created_at DESC LIMIT ?"
        args.append(limit)
        with self._lock:
            rows = self._db.execute(sql, args).fetchall()
        return [self._row(r) for r in rows]

    def last_ok(self) -> dict | None:
        with self._lock:
            row = self._db.execute(f"SELECT {','.join(COLUMNS)} FROM dictations WHERE status=? "
                                   "ORDER BY created_at DESC LIMIT 1", (OK,)).fetchone()
        return self._row(row) if row else None

    def delete(self, dictation_id: str):
        with self._lock, self._db:
            self._db.execute("DELETE FROM dictations WHERE id=?", (dictation_id,))
        self.audio_path(dictation_id).unlink(missing_ok=True)

    def clear(self):
        with self._lock, self._db:
            self._db.execute("DELETE FROM dictations")
        for f in self.audio_dir.glob("*.flac"):
            f.unlink(missing_ok=True)

    def purge_audio(self, retention_days: int | None, now: float | None = None):
        """Delete audio files older than the retention period (None keeps everything)."""
        if not retention_days:
            return
        cutoff = (now or time.time()) - retention_days * 86400
        for f in self.audio_dir.glob("*.flac"):
            if f.stat().st_mtime < cutoff:
                f.unlink(missing_ok=True)

    def stats(self, now: float | None = None) -> dict:
        with self._lock:
            rows = self._db.execute("SELECT created_at, words, duration FROM dictations WHERE status=?",
                                    (OK,)).fetchall()
        today = datetime.fromtimestamp(now or time.time()).date()
        week_start = today - timedelta(days=today.weekday())  # Monday
        total_words = sum(r[1] for r in rows)
        total_minutes = sum(r[2] for r in rows) / 60
        days = {datetime.fromtimestamp(r[0]).date() for r in rows}
        weeks = [week_start - timedelta(weeks=i) for i in range(7, -1, -1)]
        per_week = {w: 0 for w in weeks}
        for created_at, words, _ in rows:
            d = datetime.fromtimestamp(created_at).date()
            w = d - timedelta(days=d.weekday())
            if w in per_week:
                per_week[w] += words
        return {
            "total_words": total_words,
            "words_per_minute": round(total_words / total_minutes) if total_minutes else 0,
            "streak_days": _streak(days, today),
            "words_this_week": per_week[week_start],
            "weeks": [{"week_start": w.isoformat(), "words": per_week[w]} for w in weeks],
        }


def _streak(days: set[date], today: date) -> int:
    """Consecutive days with a dictation, ending today (or yesterday if nothing yet today)."""
    d = today if today in days else today - timedelta(days=1)
    n = 0
    while d in days:
        n += 1
        d -= timedelta(days=1)
    return n
