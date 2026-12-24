import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

from studio.api import create_app
from studio.clef import ClefRateLimit, MAX_CLIP_BYTES
from studio.config import Settings


class FakeMedia:
    async def request(self, method, path, body=None):
        return {"state": "idle", "live": False}

    async def close(self):
        pass


class RecordingClef:
    def __init__(self):
        self.requests = []
        self.at_budget = False

    async def analyze(self, body, mime):
        if self.at_budget:
            raise ClefRateLimit("Monitoring budget reached")
        self.requests.append((len(body), mime))
        return {"advisory_only": True, "probabilities": {"unexpected_silence": 0.1}}


class ClefHTTPTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.settings = Settings(Path(self.directory.name) / "state.sqlite3", os.urandom(32), "owner-" + "a" * 48, "worker-" + "b" * 48, "https://studio.example.com")
        self.clef = RecordingClef()
        with patch("studio.api.ClefClient.from_environment", return_value=self.clef):
            app = create_app(self.settings, FakeMedia())
        self.client = TestClient(app).__enter__()
        self.owner = {"Authorization": "Bearer " + self.settings.owner_token}
        stream = self.client.post("/v1/streams", headers=self.owner, json={"name": "Studio"}).json()
        self.base = "/v1/streams/" + stream["id"]
        self.url = self.base + "/monitor/clef"
        self.upload = self.owner | {"X-Media-Consent": "yes", "Content-Type": "video/mp4"}

    def tearDown(self):
        self.client.__exit__(None, None, None)
        self.directory.cleanup()

    def token(self, role):
        device = self.client.post(self.base + "/devices", headers=self.owner, json={"name": "Device", "role": role}).json()
        return {"Authorization": "Bearer " + device["token"], "X-Media-Consent": "yes", "Content-Type": "audio/wav"}

    def test_owner_and_same_stream_controller_authorized(self):
        self.assertEqual(self.client.post(self.url, headers=self.upload, content=b"sample").status_code, 200)
        self.assertEqual(self.client.post(self.url, headers=self.token("controller"), content=b"sample").status_code, 200)
        self.assertEqual(self.clef.requests, [(6, "video/mp4"), (6, "audio/wav")])

    def test_viewer_publisher_and_other_stream_controller_rejected(self):
        for role in ("viewer", "publisher"):
            self.assertEqual(self.client.post(self.url, headers=self.token(role), content=b"sample").status_code, 403)
        controller = self.token("controller")
        other = self.client.post("/v1/streams", headers=self.owner, json={"name": "Other"}).json()
        self.assertEqual(self.client.post(f"/v1/streams/{other['id']}/monitor/clef", headers=controller, content=b"sample").status_code, 403)
        self.assertEqual(self.clef.requests, [])

    def test_explicit_consent_media_type_and_nonempty_body_required(self):
        for consent in (None, "no"):
            headers = self.owner | {"Content-Type": "video/mp4"}
            if consent:
                headers["X-Media-Consent"] = consent
            self.assertEqual(self.client.post(self.url, headers=headers, content=b"sample").status_code, 400)
        self.assertEqual(self.client.post(self.url, headers=self.upload | {"Content-Type": "text/plain"}, content=b"sample").status_code, 415)
        self.assertEqual(self.client.post(self.url, headers=self.upload, content=b"").status_code, 400)
        self.assertEqual(self.clef.requests, [])

    def test_exact_four_mib_boundary_and_authentication_before_body(self):
        accepted = self.client.post(self.url, headers=self.upload, content=b"x" * MAX_CLIP_BYTES)
        self.assertEqual(accepted.status_code, 200)
        rejected = self.client.post(self.url, headers=self.upload, content=b"x" * (MAX_CLIP_BYTES + 1))
        self.assertEqual(rejected.status_code, 413)
        unauthorized = self.client.post(self.url, headers={"Content-Type": "video/mp4"}, content=b"x" * (MAX_CLIP_BYTES + 1))
        self.assertEqual(unauthorized.status_code, 401)
        self.assertEqual(self.clef.requests, [(MAX_CLIP_BYTES, "video/mp4")])

    def test_analysis_budget_is_reported_without_changing_studio(self):
        self.clef.at_budget = True
        self.assertEqual(self.client.post(self.url, headers=self.upload, content=b"sample").status_code, 429)
        state = self.client.get(self.base, headers=self.owner).json()
        self.assertFalse(state["live_requested"])
        self.assertEqual(state["scene"]["audio_gain_db"], 0)


if __name__ == "__main__":
    unittest.main()
