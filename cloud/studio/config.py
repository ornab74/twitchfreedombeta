from __future__ import annotations

import base64
import os
import ssl
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import urlsplit


def read_secret(name: str, minimum: int = 32) -> str:
    """Secrets are mounted files, never default passwords or command arguments."""
    path = os.environ.get(name)
    if not path:
        raise RuntimeError(f"{name} must name a mounted secret file")
    value = Path(path).read_text(encoding="utf-8").strip()
    if len(value) < minimum:
        raise RuntimeError(f"{name} is too short")
    return value


@dataclass(frozen=True)
class Settings:
    database: Path
    encryption_key: bytes = field(repr=False)
    owner_token: str = field(repr=False)
    worker_token: str = field(repr=False)
    public_origin: str
    worker_origin: str = "http://media:8091"
    destination_hosts: frozenset[str] = frozenset(
        {"live.twitch.tv", "a.rtmps.youtube.com", "live-api-s.facebook.com"}
    )
    allow_plain_rtmp: bool = False
    maximum_streams: int = 8
    worker_ca_file: str | None = None
    worker_client_cert_file: str | None = None
    worker_client_key_file: str | None = None

    def worker_tls(self):
        if self.worker_origin.startswith("https://"):
            context = ssl.create_default_context(cafile=self.worker_ca_file)
            if self.worker_client_cert_file and self.worker_client_key_file:
                context.load_cert_chain(self.worker_client_cert_file, self.worker_client_key_file)
            return context
        return None

    @classmethod
    def from_environment(cls) -> Settings:
        key_text = read_secret("STUDIO_KEY_FILE")
        try:
            key = base64.b64decode(key_text, validate=True)
        except ValueError as error:
            raise RuntimeError("STUDIO_KEY_FILE must contain a base64 key") from error
        if len(key) != 32:
            raise RuntimeError("STUDIO_KEY_FILE must contain exactly 32 random bytes")
        public = os.environ.get("STUDIO_PUBLIC_ORIGIN", "")
        parsed = urlsplit(public)
        if (
            parsed.scheme != "https"
            or not parsed.hostname
            or parsed.username
            or parsed.password
            or parsed.query
            or parsed.fragment
            or parsed.path not in ("", "/")
        ):
            raise RuntimeError("STUDIO_PUBLIC_ORIGIN must be an HTTPS origin")
        hosts = frozenset(
            host.strip().lower()
            for host in os.environ.get(
                "STUDIO_DESTINATION_HOSTS",
                "live.twitch.tv,a.rtmps.youtube.com,live-api-s.facebook.com",
            ).split(",")
            if host.strip()
        )
        if not hosts:
            raise RuntimeError("At least one destination hostname must be allowlisted")
        worker = os.environ.get("STUDIO_WORKER_ORIGIN", "http://media:8091")
        worker_url = urlsplit(worker)
        if (
            worker_url.scheme not in ("http", "https")
            or not worker_url.hostname
            or worker_url.username or worker_url.password
            or worker_url.query or worker_url.fragment
            or worker_url.path not in ("", "/")
            or (worker_url.scheme == "http" and worker_url.hostname not in ("media", "localhost", "127.0.0.1"))
        ):
            raise RuntimeError("Remote media workers require an HTTPS origin")
        client_cert, client_key = os.environ.get("STUDIO_WORKER_CLIENT_CERT_FILE"), os.environ.get("STUDIO_WORKER_CLIENT_KEY_FILE")
        if bool(client_cert) != bool(client_key):
            raise RuntimeError("Both media client certificate and key are required")
        return cls(
            database=Path(os.environ.get("STUDIO_DATABASE", "/data/studio.sqlite3")),
            encryption_key=key,
            owner_token=read_secret("STUDIO_OWNER_TOKEN_FILE"),
            worker_token=read_secret("STUDIO_WORKER_TOKEN_FILE"),
            public_origin=public.rstrip("/"),
            worker_origin=worker.rstrip("/"),
            destination_hosts=hosts,
            allow_plain_rtmp=os.environ.get("STUDIO_ALLOW_PLAIN_RTMP") == "1",
            worker_ca_file=os.environ.get("STUDIO_WORKER_CA_FILE"),
            worker_client_cert_file=os.environ.get("STUDIO_WORKER_CLIENT_CERT_FILE"),
            worker_client_key_file=os.environ.get("STUDIO_WORKER_CLIENT_KEY_FILE"),
        )
