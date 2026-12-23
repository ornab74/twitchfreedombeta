from __future__ import annotations

import ipaddress
import re
from enum import StrEnum
from urllib.parse import urlsplit, urlunsplit

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


ID_PATTERN = r"^[a-zA-Z0-9_-]{1,64}$"


class StrictModel(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)


class StreamCreate(StrictModel):
    name: str = Field(min_length=1, max_length=80)


class Role(StrEnum):
    owner = "owner"
    controller = "controller"
    viewer = "viewer"
    publisher = "publisher"


class DeviceCreate(StrictModel):
    name: str = Field(min_length=1, max_length=80)
    role: Role = Role.publisher
    ttl_seconds: int = Field(default=3600, ge=60, le=86400)

    @field_validator("role")
    @classmethod
    def no_owner_token(cls, role: Role) -> Role:
        if role == Role.owner:
            raise ValueError("Owner credentials are provisioned outside the API")
        return role


class Inset(StrictModel):
    x: float = Field(default=0.70, ge=0, le=1)
    y: float = Field(default=0.65, ge=0, le=1)
    width: float = Field(default=0.25, ge=0.05, le=1)
    height: float = Field(default=0.30, ge=0.05, le=1)
    background_removal: str = Field(default="off", pattern=r"^(off|chroma_key)$")
    chroma_color: str = Field(default="#00FF00", pattern=r"^#[0-9A-Fa-f]{6}$")
    chroma_similarity: float = Field(default=0.12, ge=0.01, le=1)

    @model_validator(mode="after")
    def within_canvas(self) -> Inset:
        if self.x + self.width > 1.000001 or self.y + self.height > 1.000001:
            raise ValueError("Inset must stay within the canvas")
        return self


class Scene(StrictModel):
    layout: str = Field(default="single", pattern=r"^(single|split|grid|pip)$")
    sources: list[str] = Field(default_factory=list, max_length=5)
    audio_source: str | None = None
    audio_gain_db: float = Field(default=0, ge=-60, le=12)
    latency: str = Field(default="balanced", pattern=r"^(balanced|ultra_live)$")
    inset: Inset | None = None

    @model_validator(mode="after")
    def valid_sources(self) -> Scene:
        if len(set(self.sources)) != len(self.sources):
            raise ValueError("Duplicate scene source")
        if any(not re.fullmatch(ID_PATTERN, source) for source in self.sources):
            raise ValueError("Invalid scene source identifier")
        count = len(self.sources)
        if self.layout == "single" and count > 1:
            raise ValueError("A single scene takes at most one source")
        if self.layout in ("split", "pip") and count not in (0, 2):
            raise ValueError("Split and picture-in-picture scenes take two sources")
        if self.audio_source is not None and self.audio_source not in self.sources:
            raise ValueError("Audio source must be selected in the scene")
        return self


class Destination(StrictModel):
    id: str = Field(pattern=ID_PATTERN)
    platform: str = Field(pattern=r"^(twitch|youtube|tiktok|linkedin|facebook|custom)$")
    url: str = Field(min_length=8, max_length=512)
    stream_key: str = Field(min_length=1, max_length=512, repr=False)
    enabled: bool = True

    def validate_endpoint(self, allowed_hosts: frozenset[str], allow_plain: bool) -> None:
        endpoint = urlsplit(self.url)
        schemes = {"rtmps", "rtmp"} if allow_plain else {"rtmps"}
        try:
            port = endpoint.port
        except ValueError as error:
            raise ValueError("Invalid ingest port") from error
        if (
            endpoint.scheme not in schemes
            or not endpoint.hostname
            or endpoint.hostname.lower() not in allowed_hosts
            or endpoint.username
            or endpoint.password
            or endpoint.query
            or endpoint.fragment
            or port not in (None, 443, 1935)
        ):
            raise ValueError("Destination must use an explicitly allowed RTMPS ingest host")
        try:
            ipaddress.ip_address(endpoint.hostname)
        except ValueError:
            pass
        else:
            raise ValueError("Use a trusted provider hostname, not an IP address")
        if not re.fullmatch(r"/[A-Za-z0-9/_-]*", endpoint.path):
            raise ValueError("Unsupported ingest path")
        if not re.fullmatch(r"[A-Za-z0-9._~=-]+", self.stream_key):
            raise ValueError("Unsupported stream-key characters")

    def full_url(self) -> str:
        endpoint = urlsplit(self.url)
        return urlunsplit(
            (endpoint.scheme, endpoint.netloc, endpoint.path.rstrip("/") + "/" + self.stream_key, "", "")
        )

    def redacted(self) -> dict:
        return self.model_dump(exclude={"stream_key"}) | {"has_stream_key": True}


class Destinations(StrictModel):
    destinations: list[Destination] = Field(default_factory=list, max_length=10)

    @model_validator(mode="after")
    def unique_ids(self) -> Destinations:
        if len({entry.id for entry in self.destinations}) != len(self.destinations):
            raise ValueError("Duplicate destination identifier")
        return self


class WorkerConfiguration(StrictModel):
    scene: Scene
    destinations: list[Destination] = Field(max_length=10)
