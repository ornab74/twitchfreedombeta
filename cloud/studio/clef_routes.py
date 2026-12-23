from fastapi import APIRouter, HTTPException, Request
from .clef import ClefClient, ClefRateLimit, ClefUnavailable, MAX_CLIP_BYTES, MEDIA_TYPES


def clef_router(authorize, client: ClefClient | None) -> APIRouter:
    router = APIRouter()

    @router.post("/v1/streams/{stream_id}/monitor/clef")
    async def analyze(stream_id: str, request: Request):
        await authorize(request, stream_id)
        if client is None:
            raise HTTPException(503, "Cloudflare Clef monitoring is not enabled on this server")
        if request.headers.get("x-media-consent") != "yes":
            raise HTTPException(400, "Explicit consent is required to send a media sample to Cloudflare")
        content_type = request.headers.get("content-type", "").split(";")[0].lower()
        if content_type not in MEDIA_TYPES:
            raise HTTPException(415, "Use MP4, WebM, WAV or MP3")
        body = bytearray()
        async for chunk in request.stream():
            if len(body) + len(chunk) > MAX_CLIP_BYTES:
                raise HTTPException(413, "Sample exceeds 4 MiB")
            body.extend(chunk)
        if not body:
            raise HTTPException(400, "Sample is empty")
        try:
            return await client.analyze(bytes(body), content_type)
        except ClefRateLimit as error:
            raise HTTPException(429, str(error)) from None
        except (ClefUnavailable, ValueError):
            raise HTTPException(502, "Cloudflare could not analyze this sample; local monitoring remains available") from None

    return router
