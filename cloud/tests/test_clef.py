import asyncio
import json
import unittest
import httpx
from studio.clef import ClefClient, ClefRateLimit, ClefUnavailable, MAX_CLIP_BYTES


class ClefTests(unittest.IsolatedAsyncioTestCase):
    def client(self, handler):
        return ClefClient('a' * 32, 'test-placeholder-token-only', transport=httpx.MockTransport(handler))

    async def test_fixed_questions_media_and_validated_probabilities(self):
        def respond(request):
            body = json.loads(request.content)
            self.assertEqual(body['model'], 'clef-omni')
            self.assertEqual(set(body['questions']), {'unexpected_silence', 'av_sync_problem', 'audible_clipping'})
            self.assertTrue(body['audio'][0].startswith('data:audio/wav;base64,'))
            return httpx.Response(200, json={'success': True, 'result': {'answers': {
                'unexpected_silence': 0.2, 'av_sync_problem': 0.5, 'audible_clipping': 0.1}}})
        result = await self.client(respond).analyze(b'bounded sample', 'audio/wav')
        self.assertTrue(result['advisory_only'])
        self.assertEqual(result['probabilities']['av_sync_problem'], 0.5)

    async def test_invalid_outputs_and_large_samples_are_rejected(self):
        client = self.client(lambda _: httpx.Response(200, json={'success': True, 'result': {'answers': {}}}))
        with self.assertRaises(ClefUnavailable):
            await client.analyze(b'sample', 'video/mp4')
        with self.assertRaises(ValueError):
            await client.analyze(b'0' * (MAX_CLIP_BYTES + 1), 'video/mp4')
        with self.assertRaises(ValueError):
            await client.analyze(b'sample', 'text/html')

    async def test_retries_cannot_exceed_server_budget(self):
        client = self.client(lambda _: httpx.Response(503))
        for _ in range(4):
            with self.assertRaises(ClefUnavailable):
                await client.analyze(b'sample', 'audio/mpeg')
        with self.assertRaises(ClefRateLimit):
            await client.analyze(b'sample', 'audio/mpeg')

if __name__ == '__main__':
    unittest.main()
