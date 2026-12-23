import asyncio
import os
import shutil
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from studio.api import create_app
from studio.config import Settings
from studio.media import Feed, StudioRuntime, create_media_app, filter_graph, mixer_command, output_command
from studio.models import Destination, Inset, Scene, WorkerConfiguration
from studio.store import Store


class FakeWorker:
    def __init__(self):
        self.calls = []
        self.live = False

    async def request(self, method, path, body=None):
        self.calls.append((method, path, body))
        return {"state": "ready", "live": self.live, "feeds": [], "outputs": []}

    async def close(self):
        pass


class GatewayTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.settings = Settings(Path(self.directory.name) / "vault.sqlite3", os.urandom(32), "owner-" + "a" * 48, "worker-" + "b" * 48, "https://studio.example.com")
        self.worker = FakeWorker()
        self.app = create_app(self.settings, self.worker)
        self.client = TestClient(self.app).__enter__()
        self.owner = {"Authorization": "Bearer " + self.settings.owner_token}
        self.stream = self.client.post("/v1/streams", headers=self.owner, json={"name": "Test studio"}).json()
        self.base = "/v1/streams/" + self.stream["id"]

    def tearDown(self):
        self.client.__exit__(None, None, None)
        self.directory.cleanup()

    def device(self, role="publisher"):
        response = self.client.post(self.base + "/devices", headers=self.owner, json={"name": "Device", "role": role})
        self.assertEqual(response.status_code, 201)
        return response.json()

    @staticmethod
    def credential(device):
        return {"Authorization": "Bearer " + device["token"]}

    def test_credentials_required_and_health_reveals_no_state(self):
        self.assertEqual(self.client.get(self.base).status_code, 401)
        self.assertEqual(self.client.get("/healthz").json(), {"status": "ok"})
        self.assertEqual(self.client.get(self.base, headers={"Authorization": "Bearer bad"}).status_code, 401)

    def test_role_and_stream_boundaries(self):
        viewer, controller, publisher = self.device("viewer"), self.device("controller"), self.device()
        self.assertEqual(self.client.get(self.base, headers=self.credential(viewer)).status_code, 200)
        scene = {"layout": "single", "sources": [publisher["id"]], "audio_source": publisher["id"]}
        self.assertEqual(self.client.put(self.base + "/scene", headers=self.credential(viewer), json=scene).status_code, 403)
        self.assertEqual(self.client.put(self.base + "/scene", headers=self.credential(controller), json=scene).status_code, 200)
        self.assertEqual(self.client.put(self.base + "/destinations", headers=self.credential(controller), json={"destinations": []}).status_code, 403)
        other = self.client.post("/v1/streams", headers=self.owner, json={"name": "Other studio"}).json()
        self.assertEqual(self.client.get("/v1/streams/" + other["id"], headers=self.credential(publisher)).status_code, 403)

    def test_revocation_invalidates_credentials(self):
        device = self.device()
        self.assertEqual(self.client.delete(self.base + "/devices/" + device["id"], headers=self.owner).status_code, 200)
        self.assertEqual(self.client.get(self.base, headers=self.credential(device)).status_code, 401)

    def test_studio_delete_revokes_devices_and_reclaims_capacity(self):
        device = self.device()
        self.assertEqual(self.client.delete(self.base, headers=self.owner).status_code, 200)
        self.assertEqual(self.client.get(self.base, headers=self.owner).status_code, 404)
        self.assertEqual(self.client.get(self.base, headers=self.credential(device)).status_code, 401)
        self.assertEqual(self.client.get("/v1/streams", headers=self.owner).json()["streams"], [])

    def test_token_expiry(self):
        device = self.device()
        store = self.app.state.store
        for key in store.keys("token:"):
            data = store.get(key)
            data["expires_at"] = int(time.time()) - 1
            store.put(key, data)
        self.assertEqual(self.client.get(self.base, headers=self.credential(device)).status_code, 401)

    def test_maximum_five_publishers(self):
        for _ in range(5):
            self.device()
        response = self.client.post(self.base + "/devices", headers=self.owner, json={"name": "Sixth"})
        self.assertEqual(response.status_code, 409)

    def test_destination_secret_is_encrypted_and_never_returned(self):
        sentinel = "private-stream-key-do-not-display"
        destination = {"id": "twitch", "platform": "twitch", "url": "rtmps://live.twitch.tv:443/app", "stream_key": sentinel}
        response = self.client.put(self.base + "/destinations", headers=self.owner, json={"destinations": [destination]})
        self.assertEqual(response.status_code, 200)
        self.assertNotIn(sentinel, response.text)
        self.assertTrue(response.json()["destinations"][0]["has_stream_key"])
        for path in Path(self.directory.name).glob("*"):
            self.assertNotIn(sentinel.encode(), path.read_bytes())
        destination["url"] = "http://127.0.0.1/app"
        response = self.client.put(self.base + "/destinations", headers=self.owner, json={"destinations": [destination]})
        self.assertEqual(response.status_code, 422)
        self.assertNotIn(sentinel, response.text)

    def test_start_requires_sources_and_observed_media_controls_live_indicator(self):
        self.assertEqual(self.client.post(self.base + "/start", headers=self.owner).status_code, 409)
        device = self.device()
        self.client.put(self.base + "/scene", headers=self.owner, json={"sources": [device["id"]], "audio_source": device["id"]})
        self.client.put(self.base + "/destinations", headers=self.owner, json={"destinations": [{"id": "yt", "platform": "youtube", "url": "rtmps://a.rtmps.youtube.com/live2", "stream_key": "private-key"}]})
        state = self.client.post(self.base + "/start", headers=self.owner).json()
        self.assertTrue(state["live_requested"])
        self.assertFalse(state["live"])
        self.worker.live = True
        self.assertTrue(self.client.get(self.base, headers=self.owner).json()["live"])

    def test_oversized_http_body_rejected(self):
        response = self.client.post("/v1/streams", headers=self.owner | {"Content-Type": "application/json"}, content=b" " * 65537)
        self.assertEqual(response.status_code, 413)

    def test_unknown_source_and_extra_command_fields_rejected(self):
        self.assertEqual(self.client.put(self.base + "/scene", headers=self.owner, json={"sources": ["unregistered"]}).status_code, 422)
        self.assertEqual(self.client.put(self.base + "/scene", headers=self.owner, json={"layout": "single", "shell": "unused"}).status_code, 422)


class StoreTests(unittest.TestCase):
    def test_round_trip_persistence_and_random_nonce(self):
        with tempfile.TemporaryDirectory() as directory:
            path, key = Path(directory) / "store.sqlite3", os.urandom(32)
            store = Store(path, key)
            store.put("setting:test", {"secret": "roundtrip"})
            first = store.db.execute("SELECT nonce FROM records").fetchone()[0]
            store.put("setting:test", {"secret": "roundtrip"})
            second = store.db.execute("SELECT nonce FROM records").fetchone()[0]
            self.assertNotEqual(first, second)
            store.close()
            reopened = Store(path, key)
            self.assertEqual(reopened.get("setting:test"), {"secret": "roundtrip"})
            reopened.close()


class MediaTests(unittest.TestCase):
    def test_queue_is_bounded_and_publisher_alone_is_not_live(self):
        feed = Feed(queue=asyncio.Queue(2))
        feed.accept(b"x" * 65536)
        feed.accept(b"x" * 65536)
        with self.assertRaises(asyncio.QueueFull):
            feed.accept(b"x")
        with self.assertRaises(ValueError):
            feed.accept(b"x" * 65537)
        app = create_media_app("worker-secret", frozenset({"live.twitch.tv"}))
        headers = {"Authorization": "Bearer worker-secret"}
        with TestClient(app) as client:
            with self.assertRaises(WebSocketDisconnect):
                with client.websocket_connect("/internal/ingest/stream/phone"):
                    pass
            with client.websocket_connect("/internal/ingest/stream/phone", headers=headers) as socket:
                socket.send_bytes(bytes([0x47]) + bytes(187))
                self.assertEqual(socket.receive_json(), {"ack": 188})
                status = client.get("/internal/streams/stream/status", headers=headers).json()
                self.assertTrue(status["feeds"][0]["receiving"])
                self.assertFalse(status["live"])
                with self.assertRaises(WebSocketDisconnect):
                    with client.websocket_connect("/internal/ingest/stream/phone", headers=headers):
                        pass

    def test_inset_bounds_and_safe_filter_values(self):
        with self.assertRaises(ValueError):
            Inset(x=0.9, width=0.5)
        scene = Scene(layout="pip", sources=["rear", "selfie"], audio_source="rear", inset=Inset(x=0.1, y=0.1, width=0.3, height=0.4, background_removal="chroma_key"))
        graph = filter_graph(scene)
        self.assertIn("chromakey=0x00FF00", graph)
        self.assertIn("overlay=128:72", graph)

    def test_output_uses_verified_tls_and_no_shell(self):
        destination = Destination(id="t", platform="twitch", url="rtmps://live.twitch.tv:443/app", stream_key="secret-key")
        destination.validate_endpoint(frozenset({"live.twitch.tv"}), False)
        command = output_command(destination)
        self.assertEqual(command[0], "ffmpeg")
        self.assertIn("-tls_verify", command)
        self.assertEqual(command[-1], "rtmps://live.twitch.tv:443/app/secret-key")

    @unittest.skipUnless(shutil.which("ffmpeg"), "FFmpeg is unavailable")
    def test_real_ffmpeg_composes_all_layouts(self):
        with tempfile.TemporaryDirectory() as directory:
            sample = Path(directory) / "source.ts"
            subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=size=160x90:rate=10", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000", "-t", "0.6", "-c:v", "libx264", "-threads", "1", "-preset", "ultrafast", "-c:a", "aac", "-f", "mpegts", str(sample)], check=True, capture_output=True, timeout=20)
            for layout, count in (("single", 1), ("split", 2), ("grid", 5), ("pip", 2)):
                with self.subTest(layout=layout):
                    sources = [f"source{i}" for i in range(count)]
                    scene = Scene(layout=layout, sources=sources, audio_source=sources[0], inset=Inset(background_removal="chroma_key") if layout == "pip" else None)
                    files = [sample.open("rb") for _ in sources]
                    try:
                        descriptors = [source.fileno() for source in files]
                        command = mixer_command(scene, [f"pipe:{descriptor}" for descriptor in descriptors])
                        command[-3:-3] = ["-t", "0.5"]
                        result = subprocess.run(command, pass_fds=tuple(descriptors), capture_output=True, timeout=20)
                        self.assertEqual(result.returncode, 0, result.stderr.decode())
                        self.assertGreater(len(result.stdout), 188)
                        self.assertEqual(result.stdout[0], 0x47)
                    finally:
                        for source in files:
                            source.close()


class RuntimeTests(unittest.IsolatedAsyncioTestCase):
    @unittest.skipUnless(shutil.which("ffmpeg"), "FFmpeg is unavailable")
    async def test_real_encoder_pipe_lifecycle_with_local_sink(self):
        class LocalSink(StudioRuntime):
            encoded_bytes = 0

            async def _run_output(self, output):
                # Consume the real compositor output without a network provider.
                while True:
                    self.encoded_bytes += len(await output.queue.get())

        with tempfile.TemporaryDirectory() as directory:
            sample = Path(directory) / "source.ts"
            generate = await asyncio.create_subprocess_exec(
                "ffmpeg", "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=30",
                "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000", "-t", "2", "-c:v", "libx264",
                "-threads", "1", "-preset", "ultrafast", "-g", "30", "-c:a", "aac", "-f", "mpegts", str(sample),
                stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL,
            )
            self.assertEqual(await asyncio.wait_for(generate.wait(), 10), 0)
            runtime = LocalSink()
            runtime.feeds["phone"] = Feed(connected=True, last_seen=time.monotonic())
            config = WorkerConfiguration(scene=Scene(sources=["phone"], audio_source="phone"), destinations=[Destination(id="local-test", platform="custom", url="rtmps://unused.example/app", stream_key="unused-test-key")])
            await runtime.start(config)
            process = runtime.process
            try:
                payload = sample.read_bytes()
                for start in range(0, len(payload), 32768):
                    runtime.feeds["phone"].accept(payload[start:start + 32768])
                    await asyncio.sleep(0.01)
                async with asyncio.timeout(8):
                    while runtime.encoded_bytes == 0:
                        await asyncio.sleep(0.05)
                self.assertGreater(runtime.encoded_bytes, 188)
            finally:
                await asyncio.wait_for(runtime.stop(), 5)
            self.assertIsNotNone(process.returncode)
            self.assertEqual(runtime.tasks, [])
            self.assertEqual(runtime.writers, [])
            self.assertIsNone(runtime.feeds["phone"].queue)


if __name__ == "__main__":
    unittest.main()
