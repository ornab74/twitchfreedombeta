# Optional cloud studio

The cloud service receives up to five authenticated MPEG-TS feeds per studio,
composites them into a 1280×720/30 fps program, and forwards it to up to ten RTMP(S)
destinations. This app currently publishes feeds from desktop FFmpeg capture;
native Android/iOS publishing still needs an encoder adapter. Direct desktop
broadcasting works without this service and has its own two-destination limit.

This is a first deployable implementation, not OBS feature parity or a production
security certification. It contains actual ingest, composition, authorization,
storage, and output code. Hardware capture, provider access, deployed throughput,
and real platform interoperability still require acceptance testing.

## Services and transport

```mermaid
flowchart TD
  P["Up to five capture devices"] -->|"WebSocket + device token"| T["Cloudflare edge and Tunnel"]
  C["Owner or controller"] -->|"HTTPS + scoped token"| T
  T --> A["Studio API"]
  A --> V["Encrypted SQLite records"]
  A -->|"Private network or mutual TLS"| M["Media worker"]
  M --> O["RTMPS destinations"]
  A -. "Optional consented clip" .-> Q["Cloudflare Clef"]
```

`cloud/studio/api.py` implements control and authenticated WebSocket ingest.
`cloud/studio/media.py` runs FFmpeg using argument arrays, never a shell. One
compositor encodes the program once, and each destination has its own remuxer.
A failed output cannot hold up another output indefinitely.

Input is MPEG-TS containing H.264 video and AAC audio, sent in binary WebSocket
messages. This HTTP-compatible transport works through a Tunnel hostname. A
normal Cloudflare Tunnel does not expose arbitrary UDP SRT/WebRTC or a native
RTMP server. A generic RTMP encoder cannot publish to this ingest URL; it needs
the application's WebSocket adapter. Check the Cloudflare plan's video usage and
bandwidth terms before a production deployment.

Layouts are single, two-column split, up-to-five-source grid, and PiP. PiP accepts
normalized placement/size and optional chroma key for a controlled-color
background. Chroma key is not automatic person segmentation. A scene change
currently restarts the compositor and may interrupt output while the decoder
acquires a keyframe. Advanced app overlays are not automatically burned into the
cloud video.

## Single EC2 instance

The base Compose deployment publishes **no host ports**. cloudflared opens an
outbound tunnel and forwards the configured HTTPS hostname to `http://api:8090`.
The API and media worker share an internal Docker network. The media worker and
tunnel have separate egress networks. The API gets outbound Internet access only
when the optional Clef overlay is added.

Use a patched Linux host with Docker Engine and Compose, encrypted EBS storage,
SSM access, and no inbound security-group rules for this Tunnel layout. Require
IMDSv2 with hop limit one, or disable instance metadata if unnecessary. Do not
mount a Docker socket or grant instance credentials to the media container.
The default six media vCPUs and 4 GiB allocation is a starting configuration,
not a measured guarantee for five cameras or several studios.

From the repository root:

```bash
python3 deploy/bootstrap_secrets.py
cp deploy/.env.example deploy/.env
```

Edit the environment file with the actual HTTPS origin and reviewed container
image references. Replace example tags with verified immutable digests for
release. Direct Python dependencies are pinned, but a hashed transitive lock and
image SBOM are not included; build, scan and record the release images.

The initializer creates an AES key, owner token, and worker token without printing
them, and refuses to overwrite existing values. The secret directory is mode
`0700`. Individual files are `0444` so UID 65532 in a container can read its
explicitly granted Compose secret mount. The enclosing private host directory
must remain inaccessible to other host users. A production secret delivery
system can replace these files.

Create a remotely managed Cloudflare Tunnel and save its token directly into
`deploy/secrets/cloudflare_tunnel_token`, with the same private-directory and
mount permissions. Configure its public hostname to forward to
`http://api:8090`. Never place the token in Git, chat, an environment variable, or
a command argument.

```bash
docker compose --env-file deploy/.env -f deploy/compose.yml build
docker compose --env-file deploy/.env -f deploy/compose.yml --profile tunnel up -d
```

For loopback diagnostics, also add `-f deploy/compose.local.yml`. It binds the API
only to `127.0.0.1:8090`. No public cleartext port is enabled. The repository does
not create chargeable AWS resources automatically.

Containers run as non-root with read-only roots, all Linux capabilities dropped,
`no-new-privileges`, Docker's default seccomp, bounded memory/CPU/processes, limited
tmpfs, and rotated logs. Only the API mounts the database and encryption key.
These are containment layers, not a guarantee against decoder or host bugs;
maintain FFmpeg, Docker, Python, and the operating system.

## Two EC2 instances

| Node | File | Work |
| --- | --- | --- |
| Control | `deploy/compose.control-node.yml` | API, encrypted data, cloudflared |
| Media | `deploy/compose.media-node.yml` | Composition and RTMP(S) outputs |

Build once and set `STUDIO_API_IMAGE` / `STUDIO_MEDIA_IMAGE` to the resulting
private-registry digests. Set `STUDIO_WORKER_ORIGIN` on the control node to
`https://<private-media-hostname>:8091` and `STUDIO_MEDIA_PRIVATE_IP` on the media
node to its private interface address.

Use your private PKI. The control node needs `deploy/tls/ca.pem`, `client.pem`,
and `client-key.pem`; the media node needs `ca.pem`, `server.pem`, and
`server-key.pem`. The server SAN must include its private hostname. Certificates
need their appropriate client-auth/server-auth usage. Both nodes need the same
worker token. The encryption key and owner token belong only on the control node.
Private keys need the same protected host directory and container-readable mount
permissions as the other secrets.

The media service requires a client certificate and worker token. The control
client verifies the CA and server hostname; there is no skip-verification flag.
Permit media port 8091 only from the control node's security group. Restrict
egress to required destinations and never expose the media port publicly. The
two-node health probe checks the listening socket; also verify an authenticated
TLS request during deployment acceptance.

Run each node's Compose file on its corresponding host. There is no automatic
failover or distributed scheduling. Run one API process and one media process
per deployment; the session registries are in memory.

## Post-quantum scope

The tunnel command explicitly uses QUIC and `--post-quantum`. Cloudflare documents
that this requires post-quantum key agreement without classical fallback.
Support over QUIC and HTTP/2 starts in 2026.5.0; version 2026.12.2 additionally
introduces the documented beta certificate-authentication behavior. Verify the
actual release and negotiated connection when deploying.

This concerns the **cloudflared-to-Cloudflare** connection. It does not establish
post-quantum protection for the device-to-edge hop, internal Docker traffic,
optional worker TLS, provider RTMPS, or stored media. Cloudflare terminates public
TLS and the media worker processes plaintext media. This is not an end-to-end
encrypted camera-to-social-platform system. Permit the documented outbound
Tunnel addresses and ports for the selected cloudflared version.

## Pairing and API

All operations except minimal `/healthz` require an `Authorization: Bearer ...`
header. Native WebSockets use the same header; credentials are never query
parameters. The owner token comes from the mounted secret and belongs only in
the trusted owner's control device, stored in its encrypted vault.

| Operation | Route | Permission |
| --- | --- | --- |
| Create/list studios | `POST/GET /v1/streams` | Owner |
| Read state | `GET /v1/streams/{id}` | Same-stream device or owner |
| Delete studio and revoke devices | `DELETE /v1/streams/{id}` | Owner |
| Pair/revoke device | `POST .../devices`, `DELETE .../devices/{deviceId}` | Owner |
| Replace destinations | `PUT .../destinations` | Owner, while stopped |
| Select scene | `PUT .../scene` | Controller or owner |
| Start/stop output | `POST .../start`, `POST .../stop` | Controller or owner |
| Publish | `WS /stream/{id}/{deviceId}` | That publisher device |

Create a studio with `{"name":"My show"}`. Register a device with
`{"name":"Phone 1","role":"publisher","ttl_seconds":3600}`. Roles are
publisher, controller, or viewer. Owner tokens cannot be minted through the API.
Device tokens expire after 60 seconds to 24 hours; expiry/revocation are checked
for each media message. Limits are five publishers and twenty devices per studio.
The pairing response contains the one-time token and an ingest URL such as
`wss://studio.example.com/stream/<studio>/<phone>`. That URL alone is neither a
credential nor a public player. Save the token securely; later state requests do
not return it.

Example scene body:

```json
{
  "layout": "pip",
  "sources": ["mainDeviceId", "selfieDeviceId"],
  "audio_source": "mainDeviceId",
  "audio_gain_db": 0,
  "latency": "balanced",
  "inset": {
    "x": 0.7, "y": 0.65, "width": 0.25, "height": 0.3,
    "background_removal": "off",
    "chroma_color": "#00FF00", "chroma_similarity": 0.12
  }
}
```

Null audio source intentionally produces silence; the server never automatically
unmutes. Gain is bounded to −60…+12 dB. Sources must be registered publishers in
that studio. Publishers cannot change scenes, and controllers cannot register
other controllers or retrieve keys. A Twitch moderator badge alone does not
grant cloud credentials: the app's separately paired command channel must still
validate identity and authorization.

Replace outputs as `{"destinations":[...]}`. Each entry has `id`, `platform`, base
`url`, `stream_key`, and `enabled`. Hostnames must exactly match
`STUDIO_DESTINATION_HOSTS`. Examples include `rtmps://live.twitch.tv:443/app` and
`rtmps://a.rtmps.youtube.com/live2`. Obtain authorized ingest credentials from the
provider. TikTok, LinkedIn, and some account types require separate live/API
access which this service cannot grant. Custom hosts require an operator update
to the allowlist. Keys currently allow letters, digits, `.`, `_`, `~`, `=`, and
`-`; query-based and specialized authentication need a provider adapter.

RTMPS is required by default. An operator may explicitly set
`STUDIO_ALLOW_PLAIN_RTMP=1` for a provider requiring plaintext, accepting that
output-hop limitation. There is no arbitrary URL-fetch or FFmpeg-argument API.
Destination secrets are encrypted and redacted from API state. The output
subprocess necessarily has its own secret in memory/arguments; host root or a
Docker administrator can inspect it.

## Buffering and live state

A binary message is at most 65,536 bytes and receives
`{"ack":<message-byte-count>}`. The sender waits for the ACK before sending again.
The ACK confirms bounded ingest acceptance, not destination delivery. A source
published before a scene starts is acknowledged and discarded. Send repeating
transport headers and keyframes at least every two seconds.

Each active source/output queue holds at most 32 chunks (2 MiB). Pipe writes
timeout after three seconds. Silent/disconnected selected sources stop the
program. A publisher is limited to 4 MiB per second. Destination reconnects have
three retries with exponential backoff. Saturated outputs are isolated. No
unbounded cache or permanent raw media storage is created.

`ultra_live` chooses faster encoding and a smaller encoder buffer, trading
quality/resilience for less buffering. It does not guarantee end-to-end latency.
`live_requested` means a start command was accepted. `live` requires an output
process to report increasing media timestamps and expires when progress stops.
This is transport progress, not a platform confirmation that viewers can see the
program. Source `receiving` and output `live` remain distinct.

## Optional Cloudflare Clef

Add `-f deploy/compose.clef.yml` only with the owner's consent. Set
`CF_ACCOUNT_ID` and provide `deploy/secrets/cloudflare_ai_token` with only the
necessary Workers AI Run permission. The overlay enables API egress and
`CF_CLEF_ENABLED=1`. Absent this setup, no cloud analysis requests occur.

The app submits a specifically consented short MP4/WebM/WAV/MP3 sample to
`POST /v1/streams/{id}/monitor/clef`, with `X-Media-Consent: yes` and the matching
content type. The maximum body is 4 MiB. The service processes it in memory,
without local retention; Cloudflare's processing/retention terms still apply.
Results are advisory classifications and bounded gain suggestions. They cannot
issue arbitrary commands, change roles, set destinations, or unmute. Continuous
automatic capture for model analysis is not implemented.

## Persistence and validation

Records use the maintained `cryptography` library's AES-256-GCM, a fresh random
nonce, and the record ID as associated data. SQLite pages/metadata are not fully
encrypted: identifiers, lengths and timing remain visible. Tokens have hash
lookups and encrypted metadata. Back up the database and its key through an
encrypted channel. Key loss makes credentials unrecoverable; automated key
rotation/restore is not included.

Third-party chat aggregation, remote emote retrieval and an HTML overlay browser
are not implemented in this server. Future adapters must respect provider
authorization, deletion events, rate limits and display policies.

```bash
python3 -m pip install -r cloud/requirements.txt
PYTHONPATH=cloud python3 -m unittest discover -s cloud/tests -v
```

Tests cover persistence, role/studio boundaries, expiry/revocation, request and
queue limits, redaction, live-state semantics, WebSocket ACKs, and real FFmpeg
composition of all four layouts using generated local video. They send no media
or messages to a live third-party service. Docker builds, EC2 networking,
cloudflared negotiation, cameras, and actual platform broadcasts still require
deployment/device validation.

### Primary references

- [Cloudflare Tunnel run parameters](https://developers.cloudflare.com/tunnel/reference/run-parameters/)
- [Cloudflare connectivity options](https://developers.cloudflare.com/cloudflare-one/networks/connectivity-options/)
- [Docker Compose secret mounts](https://docs.docker.com/compose/how-tos/use-secrets/)
- [FastAPI WebSockets](https://fastapi.tiangolo.com/advanced/websockets/)
- [FFmpeg protocols and TLS options](https://ffmpeg.org/ffmpeg-protocols.html)
- [Cloudflare Clef Omni](https://developers.cloudflare.com/ai/models/%40cf/cloudflare/clef-omni/)
