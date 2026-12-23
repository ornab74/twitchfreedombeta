from __future__ import annotations

import asyncio
import hmac
import math
import os
import re
import time
from contextlib import asynccontextmanager, suppress
from dataclasses import dataclass, field

from fastapi import FastAPI, HTTPException, Request, WebSocket, WebSocketDisconnect
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

from .api import LimitsMiddleware
from .config import read_secret
from .models import ID_PATTERN, Destination, Scene, WorkerConfiguration


MAX_CHUNK = 65536
QUEUE_CHUNKS = 32  # At most 2 MiB for each source and output.


def filter_graph(scene: Scene) -> str:
    count = len(scene.sources)
    if not count:
        raise ValueError("At least one source is required")
    if count == 1:
        sizes = [(1280, 720)]
    elif scene.layout == "pip":
        sizes = [(1280, 720), (max(2, int(1280 * scene.inset.width) // 2 * 2), max(2, int(720 * scene.inset.height) // 2 * 2)) if scene.inset else (320, 180)]
    else:
        cols = 1 if scene.layout == "single" else (2 if count <= 4 else 3)
        rows = math.ceil(count / cols)
        sizes = [(2 * (1280 // cols // 2), 2 * (720 // rows // 2))] * count
    graph = []
    for index, (width, height) in enumerate(sizes):
        key_filter = ""
        pad_color = "black"
        if index == 1 and scene.layout == "pip" and scene.inset and scene.inset.background_removal == "chroma_key":
            key_filter = f"format=yuva420p,chromakey=0x{scene.inset.chroma_color[1:]}:{scene.inset.chroma_similarity:.3f}:0.08,"
            pad_color = "black@0"
        graph.append(
            f"[{index}:v:0]fps=30,scale={width}:{height}:force_original_aspect_ratio=decrease,"
            f"{key_filter}pad={width}:{height}:(ow-iw)/2:(oh-ih)/2:color={pad_color},setsar=1[v{index}]"
        )
    if scene.layout == "single" or count == 1:
        graph.append("[v0]null[v]")
    elif scene.layout == "pip":
        position = f"{int(1280 * scene.inset.x)}:{int(720 * scene.inset.y)}" if scene.inset else "W-w-24:H-h-24"
        graph.append(f"[v0][v1]overlay={position}:shortest=1[v]")
    else:
        cols = 2 if count <= 4 else 3
        width, height = sizes[0]
        positions = "|".join(f"{(i % cols) * width}_{(i // cols) * height}" for i in range(count))
        inputs = "".join(f"[v{i}]" for i in range(count))
        graph.append(f"{inputs}xstack=inputs={count}:layout={positions}:fill=black:shortest=1,pad=1280:720:0:0[v]")
    if scene.audio_source is None:
        graph.append("anullsrc=channel_layout=stereo:sample_rate=48000[a]")
    else:
        index = scene.sources.index(scene.audio_source)
        graph.append(f"[{index}:a:0]aresample=48000:async=1:first_pts=0,volume={scene.audio_gain_db:.2f}dB[a]")
    return ";".join(graph)


def mixer_command(scene: Scene, inputs: list[str]) -> list[str]:
    if len(inputs) != len(scene.sources):
        raise ValueError("Every scene source needs an input")
    command = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-filter_complex_threads", "2"]
    for source in inputs:
        command += ["-thread_queue_size", "64", "-protocol_whitelist", "pipe", "-fflags", "+genpts+discardcorrupt", "-probesize", "262144", "-analyzeduration", "1000000", "-f", "mpegts", "-i", source]
    command += [
        "-filter_complex", filter_graph(scene), "-map", "[v]", "-map", "[a]",
        "-c:v", "libx264", "-preset", "ultrafast" if scene.latency == "ultra_live" else "veryfast",
        "-tune", "zerolatency", "-pix_fmt", "yuv420p", "-threads", "2",
        "-b:v", "3500k", "-maxrate", "4000k", "-bufsize", "2000k" if scene.latency == "ultra_live" else "4000k",
        "-g", "60", "-keyint_min", "60", "-sc_threshold", "0", "-bf", "0",
        "-c:a", "aac", "-b:a", "128k", "-ar", "48000", "-ac", "2",
        "-flush_packets", "1", "-muxdelay", "0", "-muxpreload", "0",
        "-mpegts_flags", "+resend_headers", "-f", "mpegts", "pipe:1",
    ]
    return command


def output_command(destination: Destination) -> list[str]:
    command = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-nostats", "-progress", "pipe:1",
        "-protocol_whitelist", "pipe", "-f", "mpegts", "-i", "pipe:0",
        "-map", "0:v:0", "-map", "0:a:0", "-c", "copy", "-rw_timeout", "10000000",
    ]
    if destination.url.startswith("rtmps://"):
        command += ["-tls_verify", "1", "-ca_file", "/etc/ssl/certs/ca-certificates.crt"]
    return command + ["-f", "flv", destination.full_url()]


async def terminate(process):
    if process is None:
        return

    async def discard(reader):
        while await reader.read(MAX_CHUNK):
            pass

    # asyncio subprocess.wait() also waits for pipe EOF. Once normal consumers
    # have been cancelled, drain bounded chunks while stopping the child so a
    # full stdout pipe cannot deadlock shutdown, even after SIGKILL.
    drains = [asyncio.create_task(discard(reader)) for reader in (process.stdout, process.stderr) if reader is not None]
    if process.stdin is not None:
        process.stdin.close()
    try:
        if process.returncode is None:
            with suppress(ProcessLookupError):
                process.terminate()
        try:
            await asyncio.wait_for(process.wait(), timeout=3)
        except TimeoutError:
            with suppress(ProcessLookupError):
                process.kill()
            await asyncio.wait_for(process.wait(), timeout=3)
    finally:
        for task in drains:
            task.cancel()
        await asyncio.gather(*drains, return_exceptions=True)


async def write_fd(fd: int, data: bytes):
    """Nonblocking pipe writes without allocating a thread per capture source."""
    loop = asyncio.get_running_loop()
    remaining = memoryview(data)
    while remaining:
        try:
            count = os.write(fd, remaining)
            remaining = remaining[count:]
        except BlockingIOError:
            ready = loop.create_future()

            def writable():
                if not ready.done():
                    ready.set_result(None)

            loop.add_writer(fd, writable)
            try:
                await ready
            finally:
                loop.remove_writer(fd)


@dataclass
class Feed:
    connected: bool = False
    total_bytes: int = 0
    last_seen: float = 0
    queue: asyncio.Queue | None = None
    rate_started: float = 0
    rate_bytes: int = 0

    def accept(self, data: bytes):
        if not data or len(data) > MAX_CHUNK:
            raise ValueError("Frame size limit")
        now = time.monotonic()
        if now - self.rate_started >= 1:
            self.rate_started, self.rate_bytes = now, 0
        self.rate_bytes += len(data)
        if self.rate_bytes > 4 * 1024 * 1024:
            raise ValueError("Publisher bitrate limit")
        if self.queue is not None:
            self.queue.put_nowait(data)
        self.total_bytes += len(data)
        self.last_seen = now


@dataclass
class Output:
    destination: Destination = field(repr=False)
    queue: asyncio.Queue = field(default_factory=lambda: asyncio.Queue(QUEUE_CHUNKS))
    process: object = None
    task: asyncio.Task | None = None
    state: str = "starting"
    last_progress: float = 0
    disabled: bool = False


class StudioRuntime:
    def __init__(self):
        self.feeds: dict[str, Feed] = {}
        self.outputs: list[Output] = []
        self.scene: Scene | None = None
        self.process = None
        self.tasks: list[asyncio.Task] = []
        self.writers: list[int] = []
        self.lock = asyncio.Lock()
        self.state = "idle"
        self.last_error: str | None = None

    def status(self) -> dict:
        now = time.monotonic()
        outputs = [{"id": out.destination.id, "state": out.state, "live": not out.disabled and out.last_progress > 0 and out.process is not None and out.process.returncode is None and now - out.last_progress < 10} for out in self.outputs]
        return {
            "state": self.state, "live": any(out["live"] for out in outputs), "last_error": self.last_error,
            "feeds": [{"id": key, "connected": feed.connected, "receiving": feed.connected and now - feed.last_seen < 5, "received_bytes": feed.total_bytes, "buffered_chunks": feed.queue.qsize() if feed.queue else 0} for key, feed in self.feeds.items()],
            "outputs": outputs,
        }

    async def start(self, config: WorkerConfiguration):
        async with self.lock:
            if not config.scene.sources or not any(item.enabled for item in config.destinations):
                raise ValueError("Sources and destinations are required")
            for source in config.scene.sources:
                feed = self.feeds.get(source)
                if not feed or not feed.connected or time.monotonic() - feed.last_seen > 10:
                    raise ValueError("Every selected source must be publishing")
            await self._stop()
            self.scene, self.last_error, self.state = config.scene, None, "starting"
            readers: list[int] = []
            try:
                for source in config.scene.sources:
                    read_end, write_end = os.pipe()
                    os.set_blocking(write_end, False)
                    readers.append(read_end)
                    self.writers.append(write_end)
                    self.feeds[source].queue = asyncio.Queue(QUEUE_CHUNKS)
                self.process = await asyncio.create_subprocess_exec(
                    *mixer_command(config.scene, [f"pipe:{fd}" for fd in readers]),
                    stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.DEVNULL, pass_fds=tuple(readers), limit=MAX_CHUNK,
                )
                for source, fd in zip(config.scene.sources, self.writers):
                    self.tasks.append(asyncio.create_task(self._write_source(self.feeds[source].queue, fd)))
                self.outputs = [Output(destination=destination) for destination in config.destinations if destination.enabled]
                for output in self.outputs:
                    output.task = asyncio.create_task(self._run_output(output))
                    self.tasks.append(output.task)
                self.tasks += [asyncio.create_task(self._pump()), asyncio.create_task(self._watch())]
                self.state = "broadcasting"
            except Exception:
                await self._stop()
                self.state, self.last_error = "failed", "Unable to start media encoder"
                raise ValueError(self.last_error) from None
            finally:
                for fd in readers:
                    with suppress(OSError):
                        os.close(fd)

    async def _write_source(self, queue: asyncio.Queue, fd: int):
        try:
            while True:
                chunk = await asyncio.wait_for(queue.get(), timeout=15)
                await asyncio.wait_for(write_fd(fd, chunk), timeout=3)
        except (OSError, TimeoutError):
            self.last_error = "A selected source stalled"
            await self.stop(failed=True)

    async def _progress(self, output: Output):
        while line := await output.process.stdout.readline():
            if line.startswith(b"out_time_us="):
                try:
                    if int(line.split(b"=", 1)[1]) > 0:
                        output.last_progress = time.monotonic()
                        output.state = "broadcasting"
                except ValueError:
                    pass

    async def _write_output(self, output: Output):
        while True:
            chunk = await asyncio.wait_for(output.queue.get(), timeout=15)
            output.process.stdin.write(chunk)
            await asyncio.wait_for(output.process.stdin.drain(), timeout=3)

    async def _run_output(self, output: Output):
        try:
            for attempt in range(4):
                tasks = []
                try:
                    output.state = "starting" if attempt == 0 else "reconnecting"
                    output.process = await asyncio.create_subprocess_exec(
                        *output_command(output.destination), stdin=asyncio.subprocess.PIPE,
                        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL, limit=MAX_CHUNK,
                    )
                    tasks = [asyncio.create_task(self._write_output(output)), asyncio.create_task(self._progress(output)), asyncio.create_task(output.process.wait())]
                    await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
                except (OSError, TimeoutError):
                    pass
                finally:
                    for task in tasks:
                        task.cancel()
                    await asyncio.gather(*tasks, return_exceptions=True)
                    await terminate(output.process)
                if output.disabled:
                    break
                while not output.queue.empty():
                    output.queue.get_nowait()
                if attempt < 3:
                    await asyncio.sleep(2 ** attempt)
            output.state, output.disabled = "failed", True
        finally:
            await terminate(output.process)

    async def _pump(self):
        try:
            while chunk := await asyncio.wait_for(self.process.stdout.read(MAX_CHUNK), timeout=15):
                for output in self.outputs:
                    if not output.disabled:
                        try:
                            output.queue.put_nowait(chunk)
                        except asyncio.QueueFull:
                            output.state, output.disabled = "stalled", True
                            output.task.cancel()
        except (OSError, TimeoutError):
            self.last_error = "Encoder stalled"
        if self.last_error is None:
            self.last_error = "Encoder stopped producing media"
        await self.stop(failed=True)

    async def _watch(self):
        while True:
            await asyncio.sleep(1)
            if all(out.disabled for out in self.outputs):
                self.last_error = "All destinations stopped accepting media"
                await self.stop(failed=True)
                return
            if any(not self.feeds[source].connected or time.monotonic() - self.feeds[source].last_seen > 10 for source in self.scene.sources):
                self.last_error = "A selected source disconnected"
                await self.stop(failed=True)
                return

    async def _stop(self):
        current = asyncio.current_task()
        others = [task for task in self.tasks if task is not current]
        for task in others:
            task.cancel()
        await asyncio.gather(*others, return_exceptions=True)
        self.tasks.clear()
        for fd in self.writers:
            with suppress(OSError):
                os.close(fd)
        self.writers.clear()
        await terminate(self.process)
        for feed in self.feeds.values():
            feed.queue = None
        for output in self.outputs:
            output.disabled = True
            if output.state != "failed":
                output.state = "stopped"
        self.process = None
        self.state = "stopped"

    async def stop(self, failed: bool = False):
        async with self.lock:
            await self._stop()
            if failed:
                self.state = "failed"


def create_media_app(token: str, destination_hosts: frozenset[str], allow_plain: bool = False) -> FastAPI:
    runtimes: dict[str, StudioRuntime] = {}

    @asynccontextmanager
    async def lifespan(app):
        yield
        await asyncio.gather(*(runtime.stop() for runtime in runtimes.values()))

    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)
    app.add_middleware(LimitsMiddleware)

    @app.exception_handler(RequestValidationError)
    async def invalid_request(request, exc):
        return JSONResponse({"detail": "Invalid media configuration"}, status_code=422)

    def authorize(headers):
        if not hmac.compare_digest(headers.get("authorization", "").encode(), ("Bearer " + token).encode()):
            raise HTTPException(401, "Media authorization required")

    def runtime_for(stream_id: str) -> StudioRuntime:
        if not re.fullmatch(ID_PATTERN, stream_id):
            raise HTTPException(422, "Invalid stream identifier")
        if stream_id not in runtimes:
            if len(runtimes) >= 8:
                raise HTTPException(409, "Media capacity limit reached")
            runtimes[stream_id] = StudioRuntime()
        return runtimes[stream_id]

    @app.get("/healthz")
    async def health():
        return {"status": "ok"}

    @app.get("/internal/streams/{stream_id}/status")
    async def status(stream_id: str, request: Request):
        authorize(request.headers)
        return runtime_for(stream_id).status()

    @app.put("/internal/streams/{stream_id}/configure")
    async def configure(stream_id: str, body: WorkerConfiguration, request: Request):
        authorize(request.headers)
        try:
            for destination in body.destinations:
                destination.validate_endpoint(destination_hosts, allow_plain)
            runtime = runtime_for(stream_id)
            await runtime.start(body)
            return runtime.status()
        except ValueError:
            raise HTTPException(409, "Sources or destinations are not ready") from None

    @app.post("/internal/streams/{stream_id}/stop")
    async def stop(stream_id: str, request: Request):
        authorize(request.headers)
        runtime = runtime_for(stream_id)
        await runtime.stop()
        return runtime.status()

    @app.delete("/internal/streams/{stream_id}")
    async def delete(stream_id: str, request: Request):
        authorize(request.headers)
        runtime = runtimes.get(stream_id)
        if runtime:
            await runtime.stop()
            runtimes.pop(stream_id, None)
        return {"deleted": True}

    @app.websocket("/internal/ingest/{stream_id}/{device_id}")
    async def ingest(websocket: WebSocket, stream_id: str, device_id: str):
        try:
            authorize(websocket.headers)
            if not re.fullmatch(ID_PATTERN, device_id):
                raise HTTPException(422)
            runtime = runtime_for(stream_id)
            # Reclaim disconnected, unselected device slots after revocation.
            for old_id, old in list(runtime.feeds.items()):
                if not old.connected and old.queue is None:
                    del runtime.feeds[old_id]
            if device_id in runtime.feeds and runtime.feeds[device_id].connected:
                raise HTTPException(409)
            if len(runtime.feeds) >= 5:
                raise HTTPException(409)
            feed = runtime.feeds.setdefault(device_id, Feed())
        except HTTPException:
            await websocket.close(code=1008)
            return
        feed.connected = True
        await websocket.accept()
        try:
            while True:
                data = await asyncio.wait_for(websocket.receive_bytes(), timeout=15)
                feed.accept(data)
                await websocket.send_json({"ack": len(data)})
        except WebSocketDisconnect:
            pass
        except (asyncio.QueueFull, TimeoutError, ValueError, KeyError):
            await websocket.close(code=1013)
        finally:
            feed.connected = False

    return app


def app_factory():
    hosts = frozenset(os.environ.get("STUDIO_DESTINATION_HOSTS", "live.twitch.tv,a.rtmps.youtube.com,live-api-s.facebook.com").split(","))
    return create_media_app(read_secret("STUDIO_WORKER_TOKEN_FILE"), hosts, os.environ.get("STUDIO_ALLOW_PLAIN_RTMP") == "1")
