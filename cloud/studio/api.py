from __future__ import annotations

import asyncio
import hashlib
import hmac
import json
import re
import time
import uuid
from collections import OrderedDict, deque
from contextlib import asynccontextmanager

import httpx
from fastapi import FastAPI, HTTPException, Request, WebSocket, WebSocketDisconnect
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from websockets.asyncio.client import connect

from .clef import ClefClient, MAX_CLIP_BYTES
from .clef_routes import clef_router
from .config import Settings
from .models import Destination, Destinations, DeviceCreate, Role, Scene, StreamCreate
from .store import Principal, Store


class BodyTooLarge(Exception):
    pass


class LimitsMiddleware:
    """Bound bodies including chunked HTTP; add conservative response headers."""

    def __init__(self, app, maximum: int = 65536, large_body_authorizer=None):
        self.app, self.maximum = app, maximum
        self.large_body_authorizer = large_body_authorizer

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        clip_route = re.fullmatch(r"/v1/streams/([a-zA-Z0-9_-]+)/monitor/clef", scope.get("path", ""))
        maximum = self.maximum
        body = bytearray()

        async def protected_send(message):
            if message["type"] == "http.response.start":
                message["headers"] = list(message.get("headers", [])) + [
                    (b"cache-control", b"no-store"),
                    (b"x-content-type-options", b"nosniff"),
                    (b"referrer-policy", b"no-referrer"),
                    (b"content-security-policy", b"default-src 'none'; frame-ancestors 'none'"),
                ]
            await send(message)

        if clip_route and self.large_body_authorizer:
            try:
                self.large_body_authorizer(scope, clip_route.group(1))
            except HTTPException as error:
                await JSONResponse({"detail": error.detail}, status_code=error.status_code)(scope, receive, protected_send)
                return
            maximum = MAX_CLIP_BYTES

        try:
            async with asyncio.timeout(10):
                while True:
                    message = await receive()
                    if message["type"] == "http.disconnect":
                        return
                    chunk = message.get("body", b"")
                    if len(body) + len(chunk) > maximum:
                        raise BodyTooLarge
                    body.extend(chunk)
                    if not message.get("more_body", False):
                        break
        except (BodyTooLarge, TimeoutError):
            await JSONResponse({"detail": "Request exceeds body or time limit"}, status_code=413)(scope, receive, protected_send)
            return

        delivered = False
        async def replay_receive():
            nonlocal delivered
            if not delivered:
                delivered = True
                return {"type": "http.request", "body": bytes(body), "more_body": False}
            return await receive()
        await self.app(scope, replay_receive, protected_send)


class RateLimiter:
    def __init__(self, maximum: int = 120, window: int = 60):
        self.maximum, self.window = maximum, window
        self.events: OrderedDict[str, deque] = OrderedDict()

    def check(self, identity: str):
        now = time.monotonic()
        events = self.events.setdefault(identity, deque())
        self.events.move_to_end(identity)
        while events and events[0] < now - self.window:
            events.popleft()
        if len(events) >= self.maximum:
            raise HTTPException(429, "Request rate limit reached")
        events.append(now)
        while len(self.events) > 1024:
            self.events.popitem(last=False)


class WorkerClient:
    def __init__(self, settings: Settings):
        self.http = httpx.AsyncClient(
            base_url=settings.worker_origin,
            headers={"Authorization": "Bearer " + settings.worker_token},
            timeout=10, trust_env=False,
            verify=settings.worker_tls() or True,
            limits=httpx.Limits(max_connections=10, max_keepalive_connections=5),
        )

    async def request(self, method: str, path: str, body: dict | None = None) -> dict:
        try:
            result = await self.http.request(method, path, json=body)
            if result.status_code >= 400:
                raise HTTPException(409, "Media worker could not apply this change; check source and output status")
            return result.json()
        except httpx.HTTPError as error:
            raise HTTPException(503, "Media worker is unavailable") from error

    async def close(self):
        await self.http.aclose()


def create_app(settings: Settings, worker=None) -> FastAPI:
    store = Store(settings.database, settings.encryption_key)
    media = worker or WorkerClient(settings)
    limiter = RateLimiter()
    connections: set[tuple[str, str]] = set()
    mutations = asyncio.Lock()

    @asynccontextmanager
    async def lifespan(app):
        store.prune_expired_tokens()
        yield
        await media.close()
        store.close()

    app = FastAPI(title="Twitch Freedom Studio", docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)
    app.state.store = store

    @app.exception_handler(RequestValidationError)
    async def invalid_request(request, exc):
        # Validation details can echo secret-bearing input. Never return those.
        return JSONResponse({"detail": "Invalid request fields"}, status_code=422)

    def authenticate(headers, stream_id=None, roles=()) -> Principal:
        authorization = headers.get("authorization", "")
        if not authorization.startswith("Bearer ") or len(authorization) > 256:
            raise HTTPException(401, "A bearer credential is required")
        token = authorization[7:]
        principal = Principal(Role.owner) if hmac.compare_digest(token.encode(), settings.owner_token.encode()) else store.token_principal(token)
        if principal is None:
            raise HTTPException(401, "Credential is invalid, expired, or revoked")
        if principal.role != Role.owner and (stream_id is None or principal.stream_id != stream_id or principal.role not in roles):
            raise HTTPException(403, "This credential cannot perform this action")
        return principal

    def authorize(request: Request, stream_id=None, roles=()) -> Principal:
        principal = authenticate(request.headers, stream_id, roles)
        limiter.check(hashlib.sha256(request.headers["authorization"].encode()).hexdigest())
        return principal

    def get_stream(stream_id: str) -> dict:
        stream = store.get("stream:" + stream_id)
        if stream is None:
            raise HTTPException(404, "Stream not found")
        return stream

    def authorize_large_body(scope, stream_id):
        # Authenticate before buffering an uploaded clip, then enforce the full
        # route authorization and consent check in the router itself.
        authenticate(Request(scope).headers, stream_id, (Role.controller,))
        get_stream(stream_id)

    app.add_middleware(LimitsMiddleware, large_body_authorizer=authorize_large_body)

    async def snapshot(stream: dict) -> dict:
        result = dict(stream)
        result["destinations"] = [Destination(**entry).redacted() for entry in stream["destinations"]]
        result["live"] = False
        try:
            status = await media.request("GET", f"/internal/streams/{stream['id']}/status")
            result["media"] = status
            result["live"] = bool(status.get("live", False))
        except HTTPException:
            result["media"] = {"state": "unavailable", "live": False}
        return result

    @app.get("/healthz")
    async def health():
        return {"status": "ok"}

    @app.post("/v1/streams", status_code=201)
    async def create_stream(body: StreamCreate, request: Request):
        authorize(request)
        async with mutations:
            if len(store.keys("stream:")) >= settings.maximum_streams:
                raise HTTPException(409, "Deployment stream limit reached")
            stream_id = uuid.uuid4().hex
            stream = {"id": stream_id, "name": body.name, "scene": Scene().model_dump(), "devices": [], "destinations": [], "live_requested": False}
            store.put("stream:" + stream_id, stream)
        return await snapshot(stream)

    @app.get("/v1/streams")
    async def list_streams(request: Request):
        authorize(request)
        return {"streams": [await snapshot(store.get(key)) for key in store.keys("stream:")]}

    @app.get("/v1/streams/{stream_id}")
    async def read_stream(stream_id: str, request: Request):
        authorize(request, stream_id, (Role.controller, Role.viewer, Role.publisher))
        return await snapshot(get_stream(stream_id))

    @app.delete("/v1/streams/{stream_id}")
    async def delete_stream(stream_id: str, request: Request):
        authorize(request, stream_id)
        async with mutations:
            stream = get_stream(stream_id)
            await media.request("DELETE", f"/internal/streams/{stream_id}")
            for device in stream["devices"]:
                store.revoke_device(stream_id, device["id"])
            store.delete("stream:" + stream_id)
        return {"deleted": True}

    @app.post("/v1/streams/{stream_id}/devices", status_code=201)
    async def create_device(stream_id: str, body: DeviceCreate, request: Request):
        authorize(request, stream_id)
        async with mutations:
            stream = get_stream(stream_id)
            if len(stream["devices"]) >= 20 or (body.role == Role.publisher and sum(d["role"] == Role.publisher for d in stream["devices"]) >= 5):
                raise HTTPException(409, "Stream device limit reached")
            device_id = uuid.uuid4().hex
            device = {"id": device_id, "name": body.name, "role": body.role.value}
            token, expires = store.issue_token(stream_id, device_id, body.role.value, body.ttl_seconds)
            device["expires_at"] = expires
            stream["devices"].append(device)
            store.put("stream:" + stream_id, stream)
        url = settings.public_origin.replace("https://", "wss://", 1) + f"/stream/{stream_id}/{device_id}"
        return device | {"token": token, "ingest_url": url if body.role == Role.publisher else None}

    @app.delete("/v1/streams/{stream_id}/devices/{device_id}")
    async def revoke_device(stream_id: str, device_id: str, request: Request):
        authorize(request, stream_id)
        async with mutations:
            stream = get_stream(stream_id)
            if not any(entry["id"] == device_id for entry in stream["devices"]):
                raise HTTPException(404, "Device not found")
            if device_id in stream["scene"]["sources"]:
                await media.request("POST", f"/internal/streams/{stream_id}/stop")
                stream["scene"] = Scene().model_dump()
                stream["live_requested"] = False
            stream["devices"] = [entry for entry in stream["devices"] if entry["id"] != device_id]
            store.revoke_device(stream_id, device_id)
            store.put("stream:" + stream_id, stream)
        return {"revoked": True}

    @app.put("/v1/streams/{stream_id}/scene")
    async def change_scene(stream_id: str, body: Scene, request: Request):
        authorize(request, stream_id, (Role.controller,))
        async with mutations:
            stream = get_stream(stream_id)
            publishers = {entry["id"] for entry in stream["devices"] if entry["role"] == Role.publisher}
            if not set(body.sources).issubset(publishers):
                raise HTTPException(422, "Scene sources must be registered publisher devices")
            if stream["live_requested"]:
                await media.request("PUT", f"/internal/streams/{stream_id}/configure", {"scene": body.model_dump(), "destinations": stream["destinations"]})
            stream["scene"] = body.model_dump()
            store.put("stream:" + stream_id, stream)
        return await snapshot(stream)

    @app.put("/v1/streams/{stream_id}/destinations")
    async def change_destinations(stream_id: str, body: Destinations, request: Request):
        authorize(request, stream_id)
        try:
            for entry in body.destinations:
                entry.validate_endpoint(settings.destination_hosts, settings.allow_plain_rtmp)
        except ValueError:
            raise HTTPException(422, "Use an allowed ingest hostname, transport, and stream-key format") from None
        async with mutations:
            stream = get_stream(stream_id)
            if stream["live_requested"]:
                raise HTTPException(409, "Stop the broadcast before replacing destination credentials")
            stream["destinations"] = [entry.model_dump() for entry in body.destinations]
            store.put("stream:" + stream_id, stream)
        return await snapshot(stream)

    @app.post("/v1/streams/{stream_id}/start")
    async def start_stream(stream_id: str, request: Request):
        authorize(request, stream_id, (Role.controller,))
        async with mutations:
            stream = get_stream(stream_id)
            if not stream["scene"]["sources"] or not any(entry["enabled"] for entry in stream["destinations"]):
                raise HTTPException(409, "Select publishing sources and at least one destination first")
            await media.request("PUT", f"/internal/streams/{stream_id}/configure", {"scene": stream["scene"], "destinations": stream["destinations"]})
            stream["live_requested"] = True
            store.put("stream:" + stream_id, stream)
        return await snapshot(stream)

    @app.post("/v1/streams/{stream_id}/stop")
    async def stop_stream(stream_id: str, request: Request):
        authorize(request, stream_id, (Role.controller,))
        async with mutations:
            stream = get_stream(stream_id)
            await media.request("POST", f"/internal/streams/{stream_id}/stop")
            stream["live_requested"] = False
            store.put("stream:" + stream_id, stream)
        return await snapshot(stream)

    @app.get("/stream/{stream_id}/{device_id}")
    async def ingest_descriptor(stream_id: str, device_id: str, request: Request):
        principal = authorize(request, stream_id, (Role.publisher, Role.controller, Role.viewer))
        stream = get_stream(stream_id)
        if not any(device["id"] == device_id for device in stream["devices"]):
            raise HTTPException(404, "Device not found")
        if principal.role == Role.publisher and principal.device_id != device_id:
            raise HTTPException(403, "Credential belongs to a different device")
        return {"transport": "websocket", "container": "mpegts", "video": "h264", "audio": "aac", "maximum_frame_bytes": 65536, "acknowledgement": "bounded_queue_acceptance"}

    @app.websocket("/stream/{stream_id}/{device_id}")
    async def ingest(websocket: WebSocket, stream_id: str, device_id: str):
        session = (stream_id, device_id)
        try:
            principal = authenticate(websocket.headers, stream_id, (Role.publisher,))
            if principal.role != Role.publisher or principal.device_id != device_id:
                raise HTTPException(403)
            if websocket.query_params or session in connections:
                raise HTTPException(409)
        except HTTPException:
            await websocket.close(code=1008)
            return
        connections.add(session)
        await websocket.accept()
        worker_url = settings.worker_origin.replace("http://", "ws://", 1).replace("https://", "wss://", 1) + f"/internal/ingest/{stream_id}/{device_id}"
        try:
            tls_options = {"ssl": settings.worker_tls()} if worker_url.startswith("wss://") else {}
            async with connect(worker_url, additional_headers={"Authorization": "Bearer " + settings.worker_token}, max_size=4096, max_queue=2, compression=None, proxy=None, open_timeout=5, **tls_options) as upstream:
                while True:
                    data = await asyncio.wait_for(websocket.receive_bytes(), timeout=15)
                    if not data or len(data) > 65536:
                        await websocket.close(code=1009)
                        break
                    authenticate(websocket.headers, stream_id, (Role.publisher,))
                    await asyncio.wait_for(upstream.send(data), timeout=2)
                    ack = await asyncio.wait_for(upstream.recv(), timeout=2)
                    parsed = json.loads(ack)
                    if parsed != {"ack": len(data)}:
                        raise ValueError("Invalid worker acknowledgement")
                    await websocket.send_json(parsed)
        except WebSocketDisconnect:
            pass
        except (HTTPException, TimeoutError):
            await websocket.close(code=1008)
        except Exception:
            # Network errors can contain secret-bearing URLs. Never log them.
            try:
                await websocket.close(code=1013)
            except RuntimeError:
                pass
        finally:
            connections.discard(session)

    async def authorize_monitor(request, stream_id):
        authorize(request, stream_id, (Role.controller,))
        get_stream(stream_id)

    app.include_router(clef_router(authorize_monitor, ClefClient.from_environment()))
    return app


def app_factory():
    return create_app(Settings.from_environment())
