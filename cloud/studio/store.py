from __future__ import annotations

import hashlib
import json
import os
import secrets
import sqlite3
import time
from dataclasses import dataclass
from pathlib import Path

from cryptography.hazmat.primitives.ciphers.aead import AESGCM


@dataclass(frozen=True)
class Principal:
    role: str
    stream_id: str | None = None
    device_id: str | None = None
    expires_at: int | None = None


class Store:
    """Record encryption; SQLite metadata and record lengths remain visible."""

    def __init__(self, path: Path, key: bytes):
        if len(key) != 32:
            raise ValueError("A 32-byte encryption key is required")
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.db = sqlite3.connect(path, check_same_thread=False)
        os.chmod(path, 0o600)
        self.db.execute("PRAGMA journal_mode = WAL")
        self.db.execute("PRAGMA busy_timeout = 3000")
        self.db.execute(
            "CREATE TABLE IF NOT EXISTS records (id TEXT PRIMARY KEY, nonce BLOB NOT NULL, data BLOB NOT NULL)"
        )
        self.db.commit()
        self.cipher = AESGCM(key)

    def put(self, key: str, value: dict) -> None:
        nonce = os.urandom(12)
        data = self.cipher.encrypt(nonce, json.dumps(value).encode(), key.encode())
        self.db.execute(
            "INSERT INTO records VALUES (?, ?, ?) ON CONFLICT(id) DO UPDATE SET nonce=excluded.nonce, data=excluded.data",
            (key, nonce, data),
        )
        self.db.commit()

    def get(self, key: str) -> dict | None:
        row = self.db.execute("SELECT nonce, data FROM records WHERE id = ?", (key,)).fetchone()
        if row is None:
            return None
        return json.loads(self.cipher.decrypt(row[0], row[1], key.encode()))

    def keys(self, prefix: str) -> list[str]:
        return [row[0] for row in self.db.execute("SELECT id FROM records WHERE id LIKE ?", (prefix + "%",))]

    def delete(self, key: str) -> None:
        self.db.execute("DELETE FROM records WHERE id = ?", (key,))
        self.db.commit()

    def issue_token(self, stream_id: str, device_id: str, role: str, ttl: int) -> tuple[str, int]:
        token = secrets.token_urlsafe(32)
        expires = int(time.time()) + ttl
        self.put(
            "token:" + hashlib.sha256(token.encode()).hexdigest(),
            {"stream_id": stream_id, "device_id": device_id, "role": role, "expires_at": expires},
        )
        return token, expires

    def token_principal(self, token: str) -> Principal | None:
        data = self.get("token:" + hashlib.sha256(token.encode()).hexdigest())
        if not data:
            return None
        if data["expires_at"] <= time.time():
            return None
        stream = self.get("stream:" + data["stream_id"])
        if not stream or not any(device["id"] == data["device_id"] for device in stream["devices"]):
            return None
        return Principal(**data)

    def revoke_device(self, stream_id: str, device_id: str) -> None:
        for key in self.keys("token:"):
            token = self.get(key)
            if token and token["stream_id"] == stream_id and token["device_id"] == device_id:
                self.delete(key)

    def prune_expired_tokens(self) -> None:
        for key in self.keys("token:"):
            data = self.get(key)
            if data and data["expires_at"] <= time.time():
                self.delete(key)

    def close(self) -> None:
        self.db.close()
