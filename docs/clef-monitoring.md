# Optional Cloudflare Clef monitoring

The studio can upload a deliberately selected media sample to an authenticated cloud endpoint backed by `@cf/cloudflare/clef-omni`. The user must enable media upload consent for that operation. The app never uploads microphone-gate samples automatically.

Run the base Docker composition together with `deploy/compose.clef.yml`. Set `CF_ACCOUNT_ID`, put a Workers AI Run token in the configured Docker secret file, and set `CF_CLEF_ENABLED=1`. Credentials stay on the server. Without the overlay, the API has no outbound network and the model route returns an unavailable response.

`POST /v1/streams/{id}/monitor/clef` accepts a raw MP4, WebM, WAV or MP3 body up to 4 MiB. It requires a stream-scoped controller credential and `X-Media-Consent: yes`. No remote media URL is accepted. The server retains samples only for the request and imposes one concurrent request, four requests per minute and sixty per hour per server process. Deploy one API worker; the in-memory inference budget is not shared between replicas.

The response returns three validated numeric probabilities: unexpected silence, an apparent audio/video synchronization problem, and audible clipping. These are advisory estimates. No model result changes a scene, grants permission, unmutes audio or executes an arbitrary command. Automatic audio gain changes are governed separately by bounded local signal policies.

Cloudflare samples video at 2 fps according to the model documentation. This is useful for broad visual/audio review, but it cannot establish precise lip-sync delay. Use a synchronized calibration slate and timestamp measurements for delay correction. This implementation provides sample analysis, not unattended continuous monitoring of a live stream.

Primary documentation:

- [Clef-omni model, accepted media and REST schema](https://developers.cloudflare.com/workers-ai/models/clef-omni/)
- [Decision question types and probability limitations](https://developers.cloudflare.com/workers-ai/concepts/decision-models/)
