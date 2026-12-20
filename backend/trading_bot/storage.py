"""SQLite state for paper trading and settings."""
import json
import sqlite3
from pathlib import Path


class Storage:
    def __init__(self, path: str | Path):
        self.path = str(path)
        Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        with self._connect() as db:
            db.execute('CREATE TABLE IF NOT EXISTS state (key TEXT PRIMARY KEY, value TEXT NOT NULL)')
            db.execute('CREATE TABLE IF NOT EXISTS trades (id INTEGER PRIMARY KEY, payload TEXT NOT NULL)')

    def _connect(self):
        return sqlite3.connect(self.path)

    def get(self, key: str, default=None):
        with self._connect() as db:
            row = db.execute('SELECT value FROM state WHERE key=?', (key,)).fetchone()
        return json.loads(row[0]) if row else default

    def set(self, key: str, value):
        with self._connect() as db:
            db.execute('INSERT INTO state(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
                       (key, json.dumps(value)))

    def save_trade(self, trade: dict):
        with self._connect() as db:
            db.execute('INSERT INTO trades(payload) VALUES(?)', (json.dumps(trade),))

    def trades(self, limit: int = 100) -> list[dict]:
        with self._connect() as db:
            rows = db.execute('SELECT payload FROM trades ORDER BY id DESC LIMIT ?', (limit,)).fetchall()
        return [json.loads(row[0]) for row in rows]
